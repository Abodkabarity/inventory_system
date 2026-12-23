set local lock_timeout='5s';
set local statement_timeout='30s';

-- Catalog field dependency, also supporting databases upgraded from older releases.
do $catalog$
begin
 if not exists(select 1 from pg_catalog.pg_attribute where attrelid='public.item_report'::regclass
  and attname='storage_condition'and not attisdropped)then
  alter table public.item_report add column storage_condition text;
 end if;
 if not exists(select 1 from pg_catalog.pg_attribute where attrelid='public.item_report_apg'::regclass
  and attname='storage_condition'and not attisdropped)then
  alter table public.item_report_apg add column storage_condition text;
 end if;
end $catalog$;

-- The partition is pinned by branch/order/SKU on the first successful scoped export.
-- Catalog refreshes cannot move an already exported SKU into another file.
create table mobile_picking_private.export_storage_scopes(
 branch text not null,movement_date date not null,item_code text not null,
 is_fridge boolean not null,pinned_at timestamptz not null default clock_timestamp(),
 primary key(branch,movement_date,item_code)
);
alter table mobile_picking_private.export_storage_scopes enable row level security;
revoke all on mobile_picking_private.export_storage_scopes from public,anon,authenticated,service_role;

create function mobile_picking_private.export_scope_catalog(p_branch text,p_date date)
returns table(branch text,item_code text,category text,is_fridge boolean)
language sql stable as $$
 with orders as materialized(
  select m.branch,m.item_code,min(m.store_item_classifications)classification
  from public.product_movement_history m
  where m.movement_date=p_date and m.movement_type='daily_order'
   and(p_branch is null or m.branch=p_branch)
  group by m.branch,m.item_code having sum(greatest(m.qty,0))>0
 ),daily as materialized(
  select d.branch,d.item_code,d.store_item_classifications
  from public.daily_order d
  where d.run_date=p_date and(p_branch is null or d.branch=p_branch)
 ),apg as(
  select a.item_code,bool_or(upper(btrim(a.storage_condition))='FRIDGE')fridge
  from public.item_report_apg a
  where exists(select 1 from orders o where o.item_code=a.item_code)
  group by a.item_code
 )
 select o.branch,o.item_code,
  case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,''))like'%general%'
   then 'General'else 'Medicine'end,
  coalesce(f.is_fridge,upper(nullif(btrim(m.storage_condition),''))='FRIDGE',a.fridge,false)
 from orders o
 left join daily d on d.branch=o.branch and d.item_code=o.item_code
 left join public.item_report m on m.item_code=o.item_code
 left join apg a on a.item_code=o.item_code
 left join mobile_picking_private.export_storage_scopes f
  on f.branch=o.branch and f.movement_date=p_date and f.item_code=o.item_code
$$;
revoke all on function mobile_picking_private.export_scope_catalog(text,date)from public,anon,authenticated,service_role;

create function mobile_picking_private.pin_export_storage_scope(p_branch text,p_date date)
returns void language plpgsql set search_path='' as $$
begin
 perform pg_advisory_xact_lock(hashtextextended('export-storage:'||p_date||':'||p_branch,0));
 insert into mobile_picking_private.export_storage_scopes(branch,movement_date,item_code,is_fridge)
 select c.branch,p_date,c.item_code,c.is_fridge
 from mobile_picking_private.export_scope_catalog(p_branch,p_date)c
 on conflict(branch,movement_date,item_code)do nothing;
end $$;
revoke all on function mobile_picking_private.pin_export_storage_scope(text,date)from public,anon,authenticated,service_role;

create function mobile_picking_private.scoped_export_base(p_branch text,p_date date,p_category text)
returns jsonb language plpgsql stable set search_path='' as $$
declare section text;piece jsonb;rows jsonb:='[]';codes text[];
begin
 perform mobile_picking_private.assert_picker();
 if p_category is null or p_category not in('Medicine','General','Both','Fridge')then
  raise sqlstate '22023'using message='Choose Medicine, General, Fridge or all sections.';
 end if;
 for section in select c.category
  from mobile_picking_private.export_scope_catalog(p_branch,p_date)c
  where p_category='Both'or(p_category='Fridge'and c.is_fridge)
   or(p_category=c.category and not c.is_fridge)
  group by c.category order by case c.category when 'Medicine'then 0 else 1 end loop
  -- Preserve complete-section preparation, scan, review, hash and batch integrity gates.
  piece:=mobile_picking_private.verified_export_before_batch_refresh(p_branch,p_date,section);
  select array_agg(c.item_code)into codes from mobile_picking_private.export_scope_catalog(p_branch,p_date)c
   where c.category=section and(p_category='Both'or(p_category='Fridge'and c.is_fridge)
    or(p_category=c.category and not c.is_fridge));
  rows:=rows||coalesce((select jsonb_agg(r order by n)
   from jsonb_array_elements(piece->'rows')with ordinality x(r,n)
   where r->>'item_code'=any(codes)),'[]'::jsonb);
 end loop;
 return jsonb_build_object('branch',p_branch,'movement_date',p_date,'category',p_category,'rows',rows);
end $$;
revoke all on function mobile_picking_private.scoped_export_base(text,date,text)from public,anon,authenticated,service_role;

-- Clone the installed current planner so both full and shortage-excluding exports
-- select the partition BEFORE stock checks, SKU locks, repair, holds and receipts.
-- Legacy API signatures remain available for older installed clients.
do $migration$
declare body text;old text;name text;
begin
 foreach name in array array['store_pick_transfer_export','store_pick_transfer_export_excluding']loop
  body:=pg_get_functiondef(case when name='store_pick_transfer_export'
   then 'public.store_pick_transfer_export(text,date,text)'::regprocedure
   else 'public.store_pick_transfer_export_excluding(text,date,text,text[])'::regprocedure end);
  if position('exact_erp_export_batches'in body)=0 or position('export_before_batch_refresh'in body)=0 then
   raise exception 'Unexpected installed export planner';
  end if;
  body:=replace(body,'FUNCTION public.'||name||'(','FUNCTION public.'||name||'_scoped(');
  old:='p_category not in(''Medicine'',''General'',''Both'')';
  if position(old in body)=0 then raise exception 'Unexpected export validation';end if;
  body:=replace(body,old,'p_category not in(''Medicine'',''General'',''Both'',''Fridge'')');
  old:='-- Past-cycle files remain historical; they must not reserve current stock.';
  if position(old in body)=0 then raise exception 'Unexpected historical export entry';end if;
  body:=replace(body,old,'perform mobile_picking_private.pin_export_storage_scope(p_branch,p_date);'||chr(10)||old);
  body:=replace(body,'mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category)',
   'mobile_picking_private.scoped_export_base(p_branch,p_date,p_category)');
  old:='categories:=case when p_category=''Both'' then array[''General'',''Medicine''] else array[p_category] end;';
  if position(old in body)=0 then raise exception 'Unexpected export locking categories';end if;
  body:=replace(body,old,'categories:=case when p_category in(''Both'',''Fridge'') then array[''General'',''Medicine''] else array[p_category] end;');
  old:=' if exists(select 1 from mobile_picking_private.branch_finishes f';
  if position(old in body)=0 then raise exception 'Unexpected export base placement';end if;
  body:=replace(body,old,' if jsonb_array_length(base->''rows'')=0 then return base;end if;'||chr(10)||old);
  execute body;
 end loop;
end $migration$;
revoke all on function public.store_pick_transfer_export_scoped(text,date,text),
 public.store_pick_transfer_export_excluding_scoped(text,date,text,text[])from public,anon,authenticated,service_role;
grant execute on function public.store_pick_transfer_export_scoped(text,date,text),
 public.store_pick_transfer_export_excluding_scoped(text,date,text,text[])to authenticated;

create function public.store_pick_monitor_export_scopes(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' set statement_timeout='20s' as $$
declare base jsonb;branches jsonb;
begin
 base:=public.store_pick_monitor(p_date);
 with apg as materialized(
  select a.item_code,bool_or(upper(btrim(a.storage_condition))='FRIDGE')fridge
  from public.item_report_apg a group by a.item_code
 ),classified as materialized(
  -- The monitor already derives preparation/source readiness. Enrich its existing
  -- line summaries rather than re-reading every daily order during live refresh.
  select l.branch,l.category,
   coalesce(f.is_fridge,upper(nullif(btrim(m.storage_condition),''))='FRIDGE',a.fridge,false)fridge
  from mobile_picking_private.lines l
  left join public.item_report m on m.item_code=l.item_code
  left join apg a on a.item_code=l.item_code
  left join mobile_picking_private.export_storage_scopes f
   on f.branch=l.branch and f.movement_date=l.movement_date and f.item_code=l.item_code
  where l.movement_date=p_date and l.status<>'released'
 ),counts as materialized(
  select c.branch,c.category,count(*)filter(where c.fridge)fridge,
   count(*)filter(where not c.fridge)ambient
  from classified c group by c.branch,c.category
 ),enriched as(
  select b||jsonb_build_object('export_scopes',jsonb_build_object(
   'Medicine',exists(select 1 from counts c,jsonb_array_elements(b->'sections')s
    where c.branch=b->>'branch'and c.category='Medicine'and s->>'category'=c.category and c.ambient>0
     and(s->>'required')::int>0 and(s->>'uploaded')::int=(s->>'required')::int
     and s->'verification'->>'phase'='completed'and(s->'verification'->>'export_allowed')::boolean),
   'General',exists(select 1 from counts c,jsonb_array_elements(b->'sections')s
    where c.branch=b->>'branch'and c.category='General'and s->>'category'=c.category and c.ambient>0
     and(s->>'required')::int>0 and(s->>'uploaded')::int=(s->>'required')::int
     and s->'verification'->>'phase'='completed'and(s->'verification'->>'export_allowed')::boolean),
   'Fridge',exists(select 1 from counts c where c.branch=b->>'branch'and c.fridge>0)
    and not exists(select 1 from counts c where c.branch=b->>'branch'and c.fridge>0
     and not exists(select 1 from jsonb_array_elements(b->'sections')s where s->>'category'=c.category
      and(s->>'required')::int>0 and(s->>'uploaded')::int=(s->>'required')::int
      and s->'verification'->>'phase'='completed'and(s->'verification'->>'export_allowed')::boolean)),
   'Both',exists(select 1 from jsonb_array_elements(b->'sections')s where(s->>'required')::int>0)
    and not exists(select 1 from jsonb_array_elements(b->'sections')s where(s->>'required')::int>0
     and not coalesce((s->>'uploaded')::int=(s->>'required')::int
      and s->'verification'->>'phase'='completed'and(s->'verification'->>'export_allowed')::boolean,false))
  ))value,n
  from jsonb_array_elements(base->'branches')with ordinality x(b,n)
 )
 select coalesce(jsonb_agg(value order by n),'[]')into branches from enriched;
 return jsonb_set(base,'{branches}',branches);
end $$;
revoke all on function public.store_pick_monitor_export_scopes(date)from public,anon,authenticated,service_role;
grant execute on function public.store_pick_monitor_export_scopes(date)to authenticated;
notify pgrst,'reload schema';
