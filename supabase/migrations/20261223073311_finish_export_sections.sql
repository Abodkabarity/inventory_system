set local lock_timeout='5s';
set local statement_timeout='30s';

-- A confirmation acknowledges an ERP upload, separately from generating Excel.
create table mobile_picking_private.export_section_finishes(
 branch text not null,movement_date date not null,scope text not null check(scope in('General','Medicine','Fridge')),
 source_hash text not null,products bigint not null,finished_at timestamptz not null default clock_timestamp(),finished_by uuid not null,
 primary key(branch,movement_date,scope)
);
create table mobile_picking_private.export_finished_items(
 line_id uuid primary key references mobile_picking_private.lines(id)on delete cascade,
 branch text not null,movement_date date not null,scope text not null,
 line_hash text not null,source_hash text not null,
 foreign key(branch,movement_date,scope)references mobile_picking_private.export_section_finishes(branch,movement_date,scope)on delete cascade
);
alter table mobile_picking_private.export_section_finishes enable row level security;
alter table mobile_picking_private.export_finished_items enable row level security;
revoke all on mobile_picking_private.export_section_finishes,mobile_picking_private.export_finished_items from public,anon,authenticated,service_role;
create index export_finished_items_scope_idx on mobile_picking_private.export_finished_items(branch,movement_date,scope);

create function mobile_picking_private.export_finish_line_hash(l mobile_picking_private.lines)
returns text language sql immutable set search_path='' as $$
 select md5(jsonb_build_array(l.id,l.item_code,l.category,l.expected_qty,l.qty,l.revision,l.status,
  l.result_id,l.not_found,l.barcode_unreadable,extract(epoch from l.updated_at))::text)
$$;
create function mobile_picking_private.export_finish_source_hash(p_branch text,p_date date,p_code text)
returns text language sql stable as $$
 select md5(jsonb_build_array(
  (select jsonb_agg(jsonb_build_array(m.id,m.qty,m.store_item_classifications)order by m.id)
   from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date
    and m.item_code=p_code and m.movement_type='daily_order'),
  (select d.store_item_classifications from public.daily_order d
   where d.branch=p_branch and d.run_date=p_date and d.item_code=p_code))::text)
$$;
create function mobile_picking_private.export_finish_snapshot(p_branch text,p_date date)
returns table(branch text,scope text,products bigint,source_hash text,items jsonb)
language sql stable set search_path='' as $$
 with sources as materialized(
  select m.branch,m.item_code,md5(jsonb_build_array(
   jsonb_agg(jsonb_build_array(m.id,m.qty,m.store_item_classifications)order by m.id),d.store_item_classifications)::text)source_hash
  from public.product_movement_history m
  left join public.daily_order d on d.branch=m.branch and d.run_date=m.movement_date and d.item_code=m.item_code
  where m.movement_date=p_date and m.movement_type='daily_order'and(p_branch is null or m.branch=p_branch)
   and(p_branch is not null or exists(select 1 from mobile_picking_private.export_section_finishes f
    where f.branch=m.branch and f.movement_date=p_date))
  group by m.branch,m.item_code,d.store_item_classifications
 ),entries as materialized(
  select c.branch,case when c.is_fridge then 'Fridge'else c.category end scope,c.item_code,c.category,
   l.id line_id,mobile_picking_private.export_finish_line_hash(l) line_hash,o.source_hash
  from mobile_picking_private.export_scope_catalog(p_branch,p_date)c
  join sources o on o.branch=c.branch and o.item_code=c.item_code
  left join mobile_picking_private.lines l on l.branch=c.branch and l.movement_date=p_date
   and l.item_code=c.item_code and l.category=c.category and l.status<>'released'
 )
 select e.branch,e.scope,count(*),md5(jsonb_agg(jsonb_build_array(e.item_code,e.category,e.line_id,e.line_hash,e.source_hash)order by e.item_code)::text),
  jsonb_agg(jsonb_build_object('line_id',e.line_id,'line_hash',e.line_hash,'source_hash',e.source_hash)order by e.item_code)
 from entries e group by e.branch,e.scope
$$;

create function mobile_picking_private.export_finish_state(p_branch text,p_date date,p_branch_data jsonb)
returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('scope',s.scope,'products',s.products,'signature',s.source_hash,
  'ready',coalesce((p_branch_data->'export_scopes'->>s.scope)::boolean,false),
  'finished',coalesce((p_branch_data->'export_scopes'->>s.scope)::boolean,false)
   and(s.source_hash=f.source_hash or(f.scope is null and p_branch_data->>'finished_at'is not null)),
  'finished_at',case when s.source_hash=f.source_hash then f.finished_at
   when f.scope is null and p_branch_data->>'finished_at'is not null then(p_branch_data->>'finished_at')::timestamptz end)
  order by case s.scope when 'General'then 0 when 'Medicine'then 1 else 2 end),'[]'::jsonb)
 from mobile_picking_private.export_finish_snapshot(p_branch,p_date)s
 left join mobile_picking_private.export_section_finishes f on f.branch=p_branch and f.movement_date=p_date and f.scope=s.scope
$$;

create function mobile_picking_private.assert_export_finisher()
returns uuid language plpgsql stable set search_path='' as $$
declare actor uuid:=mobile_picking_private.assert_picker();
begin
 if not exists(select 1 from public.app_users u where u.user_id=actor and u.is_active and lower(btrim(u.role))in('store','inventory'))then
  raise sqlstate '42501'using message='Active Store or Inventory access is required.';
 end if;
 return actor;
end $$;

-- Preserve the existing fast readiness wrapper; enrich only branches with scope confirmations.
do $$
declare body text;
begin
 body:=pg_get_functiondef('public.store_pick_monitor_export_scopes(date)'::regprocedure);
 execute replace(body,'FUNCTION public.store_pick_monitor_export_scopes(',
  'FUNCTION mobile_picking_private.monitor_before_section_finishes(');
end $$;
create or replace function public.store_pick_monitor_export_scopes(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' set statement_timeout='20s' as $$
declare base jsonb;branches jsonb;
begin
 base:=mobile_picking_private.monitor_before_section_finishes(p_date);
 if not exists(select 1 from mobile_picking_private.export_section_finishes f where f.movement_date=p_date)then return base;end if;
 -- Reuse the original monitor's authoritative source/review readiness. Only
 -- compare small current line summaries here; never scan all daily-order rows
 -- or run a branch-by-branch catalog query during live monitor refresh.
 with apg as materialized(
  select a.item_code,bool_or(upper(btrim(a.storage_condition))='FRIDGE')fridge from public.item_report_apg a group by a.item_code
 ),entries as materialized(
  select l.branch,case when coalesce(pin.is_fridge,upper(nullif(btrim(m.storage_condition),''))='FRIDGE',a.fridge,false)
   then 'Fridge'else l.category end scope,
   i.line_id is not null and i.line_hash=mobile_picking_private.export_finish_line_hash(l)unchanged
  from mobile_picking_private.lines l
  left join mobile_picking_private.export_storage_scopes pin on pin.branch=l.branch and pin.movement_date=l.movement_date and pin.item_code=l.item_code
  left join public.item_report m on m.item_code=l.item_code left join apg a on a.item_code=l.item_code
  left join mobile_picking_private.export_finished_items i on i.line_id=l.id
  where l.movement_date=p_date and l.status<>'released'and exists(
   select 1 from mobile_picking_private.export_section_finishes f where f.branch=l.branch and f.movement_date=p_date)
 ),counts as(
  select e.branch,e.scope,count(*)products,bool_and(e.unchanged)unchanged from entries e group by e.branch,e.scope
 ),valid as materialized(
  select c.*,f.source_hash,f.finished_at,coalesce((b->'export_scopes'->>c.scope)::boolean,false)ready,
   coalesce((b->'export_scopes'->>c.scope)::boolean,false)and
    coalesce((f.products=c.products and c.unchanged)or(f.scope is null and b->>'finished_at'is not null),false)finished
  from counts c join jsonb_array_elements(base->'branches')b on b->>'branch'=c.branch
  left join mobile_picking_private.export_section_finishes f on f.branch=c.branch and f.movement_date=p_date and f.scope=c.scope
 ),states as materialized(
  select v.branch,jsonb_agg(jsonb_build_object('scope',v.scope,'products',v.products,'signature',coalesce(v.source_hash,''),
   'ready',v.ready,'finished',v.finished,'finished_at',case when v.finished then v.finished_at end)
   order by case v.scope when 'General'then 0 when 'Medicine'then 1 else 2 end)sections from valid v group by v.branch
 )
 select coalesce(jsonb_agg(case when states.sections is null then b else
  b||jsonb_build_object('finish_sections',states.sections,'finished_at',case when
   not exists(select 1 from jsonb_array_elements(states.sections)x where not coalesce((x->>'finished')::boolean,false))
   then b->'finished_at'else 'null'::jsonb end)end order by n),'[]')into branches
 from jsonb_array_elements(base->'branches')with ordinality x(b,n)left join states on states.branch=b->>'branch';
 return jsonb_set(base,'{branches}',branches);
end $$;

create function public.store_pick_finish_sections_state(p_branch text,p_date date)
returns jsonb language plpgsql stable security definer set search_path='' set statement_timeout='20s' as $$
declare b jsonb;
begin
 perform mobile_picking_private.assert_export_finisher();
 select x into b from jsonb_array_elements(mobile_picking_private.monitor_before_section_finishes(p_date)->'branches')x where x->>'branch'=p_branch;
 if b is null then raise sqlstate 'PT409'using message='Branch orders changed. Refresh and try again.';end if;
 return jsonb_build_object('branch',p_branch,'movement_date',p_date,
  'sections',mobile_picking_private.export_finish_state(p_branch,p_date,b));
end $$;

create function public.store_pick_finish_sections(p_branch text,p_date date,p_sections text[],p_expected jsonb)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
declare actor uuid:=mobile_picking_private.assert_export_finisher();b jsonb;s jsonb;states jsonb;snap record;counted int:=0;result jsonb;
begin
 if p_date is null or p_branch is null or p_date>((now()at time zone 'Asia/Dubai')+interval '3 hours')::date then
  raise sqlstate 'PT409'using message='Choose the current or an earlier work cycle.';end if;
 if coalesce(cardinality(p_sections),0)=0 or cardinality(p_sections)>3
  or exists(select 1 from unnest(p_sections)x where x is null or x not in('General','Medicine','Fridge'))
  or cardinality(p_sections)<>(select count(distinct x)from unnest(p_sections)x)then
  raise sqlstate '22023'using message='Choose the sections to finish.';end if;
 -- Same storage -> category lock order as scoped exports; no ledger/SKU lock is acquired.
 perform mobile_picking_private.pin_export_storage_scope(p_branch,p_date);
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':General',0));
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':Medicine',0));
 select x into b from jsonb_array_elements(mobile_picking_private.monitor_before_section_finishes(p_date)->'branches')x where x->>'branch'=p_branch;
 if b is null then raise sqlstate 'PT409'using message='Branch orders changed. Refresh and try again.';end if;
 states:=mobile_picking_private.export_finish_state(p_branch,p_date,b);
 for s in select x from jsonb_array_elements(states)x where x->>'scope'=any(p_sections)loop
  counted:=counted+1;
  if not coalesce((s->>'ready')::boolean,false)then
   raise sqlstate 'PT409'using message='Complete preparation, scanning and Store review for the selected sections first.';end if;
  if s->>'signature'is distinct from p_expected->>(s->>'scope')then
   raise sqlstate 'PT409'using message='Section quantities changed. Review the sections and try again.';end if;
 end loop;
 if counted<>cardinality(p_sections)then raise sqlstate 'PT409'using message='The selected section is not in this order.';end if;
 for snap in select *from mobile_picking_private.export_finish_snapshot(p_branch,p_date)where scope=any(p_sections)loop
  insert into mobile_picking_private.export_section_finishes(branch,movement_date,scope,source_hash,products,finished_by)
   values(p_branch,p_date,snap.scope,snap.source_hash,snap.products,actor)
  on conflict(branch,movement_date,scope)do update set source_hash=excluded.source_hash,products=excluded.products,
   finished_at=clock_timestamp(),finished_by=excluded.finished_by
   where export_section_finishes.source_hash is distinct from excluded.source_hash;
  delete from mobile_picking_private.export_finished_items i where i.branch=p_branch and i.movement_date=p_date and i.scope=snap.scope;
  insert into mobile_picking_private.export_finished_items(line_id,branch,movement_date,scope,line_hash,source_hash)
   select (x->>'line_id')::uuid,p_branch,p_date,snap.scope,x->>'line_hash',x->>'source_hash'
   from jsonb_array_elements(snap.items)x;
 end loop;
 states:=mobile_picking_private.export_finish_state(p_branch,p_date,b);
 if jsonb_array_length(states)>0 and not exists(select 1 from jsonb_array_elements(states)x where not coalesce((x->>'finished')::boolean,false))then
  perform public.store_pick_finish_branch(p_branch,p_date);
 end if;
 update public.mobile_pick_monitor_status set revision=revision where branch=p_branch and movement_date=p_date;
 result:=public.store_pick_finish_sections_state(p_branch,p_date);
 return result;
end $$;

create function mobile_picking_private.export_line_finished_at(l mobile_picking_private.lines)
returns timestamptz language sql stable set search_path='' as $$
 select f.finished_at from mobile_picking_private.export_finished_items i
 join mobile_picking_private.export_section_finishes f using(branch,movement_date,scope)
 where i.line_id=l.id and i.line_hash=mobile_picking_private.export_finish_line_hash(l)
  and i.source_hash=mobile_picking_private.export_finish_source_hash(l.branch,l.movement_date,l.item_code)
$$;

-- Keep legacy full-branch acknowledgements intact. Modern confirmations retire only
-- their own unchanged items, and only after a verified report downloaded afterwards.
do $$
declare body text;
begin
 body:=pg_get_functiondef('mobile_picking_private.erp_finished_line(uuid)'::regprocedure);
 execute replace(body,'FUNCTION mobile_picking_private.erp_finished_line(',
  'FUNCTION mobile_picking_private.erp_finished_line_before_sections(');
end $$;
create or replace function mobile_picking_private.erp_finished_line(p_line uuid)
returns boolean language plpgsql stable set search_path='' as $$
declare l mobile_picking_private.lines;finished timestamptz;
begin
 -- Keep the hot unconfirmed path to one indexed lookup plus the original reader.
 if not exists(select 1 from mobile_picking_private.export_finished_items i where i.line_id=p_line)then
  return mobile_picking_private.erp_finished_line_before_sections(p_line);
 end if;
 select *into l from mobile_picking_private.lines where id=p_line;
 finished:=mobile_picking_private.export_line_finished_at(l);
 if finished is null then return false;end if;
 return exists(select 1 from mobile_picking_private.ledger_publication p
  where p.singleton and p.row_count>0 and p.published_at>=p.imported_at and p.imported_at<=now()
   and coalesce((select(r.response->>'file_time')::timestamptz
    from mobile_picking_private.ledger_api_receipts r where r.response->>'source_sha256'=p.source_hash
     and r.response->>'committed'='true'and r.response?'file_time'order by r.created_at limit 1),p.imported_at)>finished);
end $$;

-- Re-downloading a confirmed section must reproduce its file, not reserve the
-- already-uploaded quantity again against a subsequent, deducted ERP report.
do $$
declare body text;name text;needle text;
begin
 foreach name in array array['store_pick_transfer_export_scoped','store_pick_transfer_export_excluding_scoped']loop
  body:=pg_get_functiondef(case when name='store_pick_transfer_export_scoped'
   then 'public.store_pick_transfer_export_scoped(text,date,text)'::regprocedure
   else 'public.store_pick_transfer_export_excluding_scoped(text,date,text,text[])'::regprocedure end);
  needle:='  if l.status=''reconciled'' then raise';
  if position(needle in body)=0 then raise exception 'Unexpected scoped export line entry';end if;
  -- Modern scopes use the per-item path below; the old shortcut remains only
  -- for legacy whole-branch confirmations.
  body:=replace(body,' if exists(select 1 from mobile_picking_private.branch_finishes f',
   ' if not exists(select 1 from mobile_picking_private.export_section_finishes sf where sf.branch=p_branch and sf.movement_date=p_date)and exists(select 1 from mobile_picking_private.branch_finishes f');
  body:=replace(body,needle,
   '  if mobile_picking_private.export_line_finished_at(l)is not null then
    select rows into chosen from mobile_picking_private.export_batch_plans where line_id=l.id;
    all_rows:=all_rows||coalesce(chosen,item.original_rows);continue;
   end if;'||chr(10)||needle);
  execute body;
 end loop;
end $$;

revoke all on function mobile_picking_private.export_finish_line_hash(mobile_picking_private.lines),
 mobile_picking_private.export_finish_source_hash(text,date,text),mobile_picking_private.export_finish_snapshot(text,date),
 mobile_picking_private.export_finish_state(text,date,jsonb),mobile_picking_private.assert_export_finisher(),
 mobile_picking_private.monitor_before_section_finishes(date),mobile_picking_private.export_line_finished_at(mobile_picking_private.lines),
 mobile_picking_private.erp_finished_line_before_sections(uuid)from public,anon,authenticated,service_role;
revoke all on function public.store_pick_finish_sections_state(text,date),
 public.store_pick_finish_sections(text,date,text[],jsonb)from public,anon,authenticated,service_role;
grant execute on function public.store_pick_finish_sections_state(text,date),
 public.store_pick_finish_sections(text,date,text[],jsonb)to authenticated;
notify pgrst,'reload schema';
