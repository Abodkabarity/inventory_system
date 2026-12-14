-- Final ERP export: preserve covered batches and automatically fill deficits
-- from the latest verified STORE ledger. Original preparation evidence stays
-- immutable. Additional stock holds prevent another export/allocator taking it.
set local lock_timeout='5s';
set local statement_timeout='30s';

create table mobile_picking_private.export_batch_holds (
 line_id uuid not null references mobile_picking_private.lines(id),
 item_code text not null,batch_no text not null,expiry_date date,held_cycle date not null,
 qty numeric not null check(qty>0 and qty not in('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
 updated_at timestamptz not null default clock_timestamp(),primary key(line_id,batch_no,held_cycle)
);
create index export_batch_holds_stock on mobile_picking_private.export_batch_holds(item_code,batch_no);
create table mobile_picking_private.export_batch_plans (
 line_id uuid primary key references mobile_picking_private.lines(id),
 original_qty jsonb not null,planned_qty jsonb not null,
 ledger_generation bigint not null,rows jsonb not null check(jsonb_typeof(rows)='array'),
 updated_at timestamptz not null default clock_timestamp()
);
create table mobile_picking_private.export_batch_receipts (
 branch text not null,movement_date date not null,category text not null,
 ledger_generation bigint not null,ledger_source_hash text not null,ledger_report_date date not null,
 ledger_imported_at timestamptz not null,source_hash text not null,plan_hash text not null,
 actor uuid not null,response jsonb not null,created_at timestamptz not null default clock_timestamp(),
 primary key(branch,movement_date,category,ledger_generation,source_hash,plan_hash)
);
alter table mobile_picking_private.export_batch_holds enable row level security;
alter table mobile_picking_private.export_batch_plans enable row level security;
alter table mobile_picking_private.export_batch_receipts enable row level security;
revoke all on mobile_picking_private.export_batch_holds,mobile_picking_private.export_batch_plans,
 mobile_picking_private.export_batch_receipts from public,anon,authenticated;

-- A moved batch budget is replaced, not charged twice. Later preparation
-- increases still count their delta; reductions retain their existing budgets.
create function mobile_picking_private.export_original_commitment(p_qty numeric,p_batch text,p_original jsonb,p_planned jsonb)
returns numeric language sql immutable set search_path='' as $$
 select case when p_original is null then p_qty else
  least(p_qty,least(coalesce((p_original->>p_batch)::numeric,0),coalesce((p_planned->>p_batch)::numeric,0)))
  +greatest(p_qty-coalesce((p_original->>p_batch)::numeric,0),0) end
$$;
revoke all on function mobile_picking_private.export_original_commitment(numeric,text,jsonb,jsonb) from public,anon,authenticated;

-- Use the original stock lock domain and cycle retirement rules. Replace only
-- the effective moved budget; preserve physical rows and retained branch holds.
do $patch$ declare d text;old text;begin
 d:=pg_get_functiondef('mobile_picking_private.stock(text)'::regprocedure);
 old:='select a.batch_no,a.qty from mobile_picking_private.allocations a';
 if position(old in d)=0 then raise exception 'Unexpected stock allocation layout';end if;
 d:=replace(d,old,'select a.batch_no,mobile_picking_private.export_original_commitment(a.qty,a.batch_no,ep.original_qty,ep.planned_qty) qty from mobile_picking_private.allocations a');
 old:='join mobile_picking_private.lines l on l.id=a.line_id';
 if position(old in d)=0 then raise exception 'Unexpected stock line join';end if;
 d:=replace(d,old,old||' left join mobile_picking_private.export_batch_plans ep on ep.line_id=a.line_id');
 old:='), held as (';
 if position(old in d)=0 then raise exception 'Unexpected stock commitment layout';end if;
 execute replace(d,old,$holds$
    union all
    select h.batch_no,h.qty from mobile_picking_private.export_batch_holds h
    join mobile_picking_private.lines l on l.id=h.line_id
    where h.item_code=p_item and l.status in ('reserved','confirmed','submitted')
     and mobile_picking_private.reservation_cycle_active(h.held_cycle)
     and mobile_picking_private.reservation_cycle_active(l.movement_date)
  ), held as ($holds$);
 -- Keep the existing complete preparation/verification/Store approval gates
 -- and historical read-only export verbatim behind a revoked private function.
 d:=pg_get_functiondef('public.mobile_pick_transfer_export(text,date,text)'::regprocedure);
 execute replace(d,'public.mobile_pick_transfer_export(','mobile_picking_private.verified_export_before_batch_refresh(');
 d:=pg_get_functiondef('public.store_pick_transfer_export(text,date,text)'::regprocedure);
 d:=replace(d,'public.mobile_pick_transfer_export(','mobile_picking_private.verified_export_before_batch_refresh(');
 execute replace(d,'public.store_pick_transfer_export(','mobile_picking_private.export_before_batch_refresh(');
end $patch$;
revoke all on function mobile_picking_private.export_before_batch_refresh(text,date,text),
 mobile_picking_private.verified_export_before_batch_refresh(text,date,text) from public,anon,authenticated;

create function mobile_picking_private.export_stock(p_line uuid,p_item text,p_report date)
returns table(batch_no text,expiry_date date,available_qty numeric)
language sql stable set search_path='' as $$
 with pools as (
  select coalesce(btrim(s.batch_no),'') batch_no,min(s.expiry_date) expiry_date,sum(s.actual_qty) qty
  from public.stk_ledger_batch s where s.report_date=p_report and s.company='APG'
   and s.report_branch_id=68 and s.branch_name='STORE' and s.item_code=p_item
  group by coalesce(btrim(s.batch_no),'')
 ), commitments as (
  select a.batch_no,mobile_picking_private.export_original_commitment(a.qty,a.batch_no,ep.original_qty,ep.planned_qty) qty from mobile_picking_private.allocations a
   join mobile_picking_private.lines l on l.id=a.line_id left join mobile_picking_private.export_batch_plans ep on ep.line_id=a.line_id
   where a.item_code=p_item and a.line_id<>p_line and l.status in('reserved','confirmed','submitted')
    and mobile_picking_private.reservation_cycle_active(l.movement_date)
  union all
  select h.batch_no,h.qty from mobile_picking_private.store_retained_allocations h
   where h.item_code=p_item and mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
  union all
  select h.batch_no,h.qty from mobile_picking_private.export_batch_holds h
   join mobile_picking_private.lines l on l.id=h.line_id
   where h.item_code=p_item and h.line_id<>p_line and l.status in('reserved','confirmed','submitted')
    and mobile_picking_private.reservation_cycle_active(h.held_cycle)
    and mobile_picking_private.reservation_cycle_active(l.movement_date)
 ), held as(select c.batch_no,sum(c.qty) qty from commitments c group by c.batch_no)
 select p.batch_no,p.expiry_date,greatest(0,p.qty-coalesce(h.qty,0))
 from pools p left join held h using(batch_no)
 where p.expiry_date is null or p.expiry_date>=(now()at time zone 'Asia/Dubai')::date
$$;
revoke all on function mobile_picking_private.export_stock(uuid,text,date) from public,anon,authenticated;

create or replace function public.store_pick_transfer_export(p_branch text,p_date date,p_category text)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();base jsonb;result jsonb;ledger record;
 pub mobile_picking_private.ledger_publication;l mobile_picking_private.lines;item record;pool record;
 preferred jsonb;chosen jsonb;free jsonb;expiries jsonb;original_map jsonb;planned_map jsonb;row jsonb;
 remaining numeric;take numeric;needed numeric;original numeric;all_rows jsonb:='[]';
 categories text[];cycle date:=((now()at time zone 'Asia/Dubai')+interval '3 hours')::date;
begin
 if p_branch is null or p_date is null or p_category is null or p_category not in('Medicine','General','Both') then
  raise sqlstate '22023' using message='Choose a branch, date and section.';end if;
 -- Past-cycle files remain historical; they must not reserve current stock.
 if p_date<cycle then return mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);end if;
 if p_date<>cycle then raise sqlstate 'PT409' using message='Only current-cycle exports can refresh batches.';end if;
 categories:=case when p_category='Both' then array['General','Medicine'] else array[p_category] end;
 -- Category -> ledger SHARE -> sorted SKU locks: same order as existing writes.
 if 'General'=any(categories) then perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':General',0));end if;
 if 'Medicine'=any(categories) then perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':Medicine',0));end if;
 lock table public.stk_ledger_batch in share mode;
 select * into ledger from mobile_picking_private.require_cycle_ledger();
 select * into pub from mobile_picking_private.ledger_publication where singleton for share;
 if pub.generation is null or pub.report_date is distinct from ledger.report_date
  or pub.source_hash is distinct from ledger.source_hash or pub.imported_at is distinct from ledger.imported_at
  or pub.published_at<pub.imported_at or pub.row_count<=0
  or pub.row_count<>(select count(*) from public.stk_ledger_batch where report_date=pub.report_date and company='APG' and report_branch_id=68 and branch_name='STORE') then
  raise sqlstate 'PT409' using message='Publish a complete verified STORE batch report before exporting.';end if;
 -- This invokes the original approval and source/hash/allocation integrity gates.
 base:=mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);
 for item in select distinct x->>'item_code' code from jsonb_array_elements(base->'rows') x order by code loop
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||item.code,0));
 end loop;
 -- Re-read after lock waits; never validate or export a stale source snapshot.
 base:=mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);
 for item in select x->>'item_code' code,min(x->>'description') description,min((x->>'quantity')::numeric) qty,
  jsonb_agg(x order by (x->>'expiry_date')::date nulls last,x->>'batch_no') original_rows
  from jsonb_array_elements(base->'rows') x group by x->>'item_code' order by x->>'item_code' loop
  select * into strict l from mobile_picking_private.lines where branch=p_branch and movement_date=p_date
   and category=any(categories) and item_code=item.code and status in('submitted','reconciled') for update;
  if l.status='reconciled' then raise sqlstate 'PT409' using message='This section already contains transferred items. Use its historical transfer record.';end if;
  if l.qty is distinct from item.qty then raise sqlstate 'PT409' using message='Prepared quantities changed. Refresh before exporting.';end if;
  select rows into preferred from mobile_picking_private.export_batch_plans where line_id=l.id;
  preferred:=coalesce(preferred,item.original_rows);
  select coalesce(jsonb_object_agg(s.batch_no,s.available_qty),'{}'),coalesce(jsonb_object_agg(s.batch_no,s.expiry_date),'{}')
   into free,expiries from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date) s;
  remaining:=l.qty;chosen:='[]';
  -- First preserve each covered batch; no FEFO reshuffle of valid rows.
  for row in select x from jsonb_array_elements(preferred) x loop
   exit when remaining<=0;
   take:=least(remaining,(row->>'batch_qty')::numeric,coalesce((free->>(row->>'batch_no'))::numeric,0));
   if take>0 then
    chosen:=chosen||jsonb_build_array(jsonb_build_object('batch_no',row->>'batch_no','expiry_date',expiries->(row->>'batch_no'),'batch_qty',take));
    free:=jsonb_set(free,array[row->>'batch_no'],to_jsonb((free->>(row->>'batch_no'))::numeric-take));remaining:=remaining-take;
   end if;
  end loop;
  -- Only the uncovered remainder is filled in FEFO order, with blank batches
  -- and unknown expiries kept compatible with the original approved template.
  for pool in select e.key batch_no,e.value::numeric available_qty,(expiries->>e.key)::date expiry_date
    from jsonb_each_text(free) e where e.value::numeric>0 order by (expiries->>e.key)::date nulls last,e.key loop
   exit when remaining<=0;take:=least(remaining,pool.available_qty);
   chosen:=chosen||jsonb_build_array(jsonb_build_object('batch_no',pool.batch_no,'expiry_date',pool.expiry_date,'batch_qty',take));
   remaining:=remaining-take;
  end loop;
  if remaining>0 then raise sqlstate 'PT409' using message=format('Export stopped: %s (%s) is short by %s BOX in the latest available batch stock. Refresh stock before exporting.',item.description,item.code,remaining);end if;
  select jsonb_agg(jsonb_build_object('item_code',l.item_code,'description',item.description,'quantity',l.qty,
    'batch_no',q.batch_no,'expiry_date',q.expiry_date,'batch_qty',q.qty) order by q.expiry_date nulls last,q.batch_no)
   into chosen from(select x->>'batch_no' batch_no,min((x->>'expiry_date')::date) expiry_date,sum((x->>'batch_qty')::numeric) qty
    from jsonb_array_elements(chosen)x group by x->>'batch_no')q;
  for row in select x from jsonb_array_elements(chosen)x loop
   select coalesce(sum(a.qty),0) into original from mobile_picking_private.allocations a where a.line_id=l.id and a.batch_no=row->>'batch_no';
   needed:=greatest(0,(row->>'batch_qty')::numeric-original);
   if needed>0 then
    insert into mobile_picking_private.export_batch_holds(line_id,item_code,batch_no,expiry_date,held_cycle,qty)
     values(l.id,l.item_code,row->>'batch_no',(row->>'expiry_date')::date,p_date,needed)
    on conflict(line_id,batch_no,held_cycle) do update set qty=greatest(export_batch_holds.qty,excluded.qty),expiry_date=excluded.expiry_date,
     updated_at=clock_timestamp() where export_batch_holds.qty<excluded.qty or export_batch_holds.expiry_date is distinct from excluded.expiry_date;
   end if;
  end loop;
  select coalesce(jsonb_object_agg(a.batch_no,a.qty),'{}') into original_map from mobile_picking_private.allocations a where a.line_id=l.id;
  select jsonb_object_agg(x->>'batch_no',x->'batch_qty') into planned_map from jsonb_array_elements(chosen)x;
  insert into mobile_picking_private.export_batch_plans(line_id,original_qty,planned_qty,ledger_generation,rows)values(l.id,original_map,planned_map,pub.generation,chosen)
   on conflict(line_id) do update set original_qty=excluded.original_qty,planned_qty=excluded.planned_qty,ledger_generation=excluded.ledger_generation,rows=excluded.rows,updated_at=clock_timestamp()
   where export_batch_plans.rows is distinct from excluded.rows or export_batch_plans.ledger_generation<>excluded.ledger_generation
    or export_batch_plans.original_qty is distinct from excluded.original_qty;
  all_rows:=all_rows||chosen;
 end loop;
 -- Preserve the existing product order, including Both; sort batches within SKU.
 select coalesce(jsonb_agg(x order by o.position,(x->>'expiry_date')::date nulls last,x->>'batch_no'),'[]') into all_rows
  from jsonb_array_elements(all_rows)x join (
    select value->>'item_code' code,min(ordinality) position from jsonb_array_elements(base->'rows')with ordinality group by value->>'item_code'
  )o on o.code=x->>'item_code';
 result:=base||jsonb_build_object('rows',all_rows);
 insert into mobile_picking_private.export_batch_receipts(branch,movement_date,category,ledger_generation,ledger_source_hash,ledger_report_date,ledger_imported_at,source_hash,plan_hash,actor,response)
 values(p_branch,p_date,p_category,pub.generation,pub.source_hash,pub.report_date,pub.imported_at,md5(base::text),md5(result::text),uid,result) on conflict do nothing;
 return result;
end $$;

-- Legacy callers receive the same safe final rows; no public read-only bypass.
create or replace function public.mobile_pick_transfer_export(p_branch text,p_date date,p_category text)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
begin
 perform mobile_picking_private.assert_picker();
 if p_category is null or p_category not in('Medicine','General') then
  raise sqlstate '22023' using message='Select Medicine or General.';end if;
 return public.store_pick_transfer_export(p_branch,p_date,p_category);
end $$;
