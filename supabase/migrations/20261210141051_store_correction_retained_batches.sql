-- Store reductions keep their unused batches for the same branch through this
-- work cycle. Only a verified later-cycle publication ends these extra holds.
-- Existing picked allocations, Transfer fences and immutable receipts stay intact.
set local lock_timeout='5s';
set local statement_timeout='60s';

create table mobile_picking_private.store_retained_allocations (
  line_id uuid not null references mobile_picking_private.lines(id),
  item_code text not null,
  batch_no text not null,
  expiry_date date,
  held_cycle date not null,
  qty numeric not null check(qty>0 and qty not in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
  updated_at timestamptz not null default clock_timestamp(),
  primary key(line_id,batch_no,held_cycle)
);
create index store_retained_allocations_item_batch on mobile_picking_private.store_retained_allocations(item_code,batch_no);
alter table mobile_picking_private.store_retained_allocations enable row level security;
revoke all on mobile_picking_private.store_retained_allocations from public,anon,authenticated;

create function mobile_picking_private.store_retained_cycle_active(p_cycle date)
returns boolean language sql stable set search_path='' as $$
  select not exists(
    select 1 from mobile_picking_private.ledger_publication p
    where p.singleton and p.row_count>0 and nullif(btrim(p.source_hash),'') is not null
      and ((p.imported_at at time zone 'Asia/Dubai')+interval '3 hours')::date>p_cycle
      and p.imported_at<=now() and p.published_at>=p.imported_at
  )
$$;
revoke all on function mobile_picking_private.store_retained_cycle_active(date) from public,anon,authenticated;

create or replace function mobile_picking_private.stock(p_item text)
returns table(batch_no text,expiry_date date,available_qty numeric)
language sql stable set search_path='' as $$
  with latest as (
    select max(s.report_date) d from public.stk_ledger_batch s
    where s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE'
  ), pools as (
    select coalesce(btrim(s.batch_no),'') batch_no,min(s.expiry_date) expiry_date,sum(s.actual_qty) actual_qty
    from public.stk_ledger_batch s,latest
    where s.report_date=latest.d and s.company='APG' and s.report_branch_id=68
      and s.branch_name='STORE' and s.item_code=p_item
    group by coalesce(btrim(s.batch_no),'')
  ), commitments as (
    select a.batch_no,a.qty from mobile_picking_private.allocations a
    join mobile_picking_private.lines l on l.id=a.line_id
    where a.item_code=p_item and l.status in ('reserved','confirmed','submitted')
    union all
    select h.batch_no,h.qty from mobile_picking_private.store_retained_allocations h
    where h.item_code=p_item and mobile_picking_private.store_retained_cycle_active(h.held_cycle)
  ), held as (
    select c.batch_no,sum(c.qty) qty from commitments c group by c.batch_no
  )
  select p.batch_no,p.expiry_date,greatest(0,p.actual_qty-coalesce(h.qty,0))
  from pools p left join held h using(batch_no)
  where p.expiry_date is null or p.expiry_date>=(now() at time zone 'Asia/Dubai')::date
$$;
revoke all on function mobile_picking_private.stock(text) from public,anon,authenticated;

-- Patch only the installed Store correction's allocation branches. Its original
-- source/revision/role/Transfer/receipt checks and lock order remain unchanged.
do $patch$
declare d text;old text;replacement text;
begin
  d:=replace(pg_get_functiondef('public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'::regprocedure),E'\r\n',E'\n');
  old:=$old$v_remaining:=v_delta;
    for pool in select * from mobile_picking_private.stock(v.item_code)$old$;
  replacement:=$new$v_remaining:=v_delta;
    -- Reuse only this line's active retained budgets, under the original SKU lock.
    for pool in select * from mobile_picking_private.store_retained_allocations h
      where h.line_id=v.id and h.item_code=v.item_code
        and mobile_picking_private.store_retained_cycle_active(h.held_cycle)
        and (h.expiry_date is null or h.expiry_date>=(now() at time zone 'Asia/Dubai')::date)
      order by h.expiry_date nulls last,h.batch_no,h.held_cycle for update loop
      exit when v_remaining<=0;
      v_take:=least(pool.qty,v_remaining);
      insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
        values(v.id,v.item_code,pool.batch_no,pool.expiry_date,v_take)
        on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
      if pool.qty=v_take then
        delete from mobile_picking_private.store_retained_allocations
          where line_id=v.id and batch_no=pool.batch_no and held_cycle=pool.held_cycle;
      else
        update mobile_picking_private.store_retained_allocations set qty=qty-v_take,updated_at=clock_timestamp()
          where line_id=v.id and batch_no=pool.batch_no and held_cycle=pool.held_cycle;
      end if;
      v_remaining:=v_remaining-v_take;
    end loop;
    for pool in select * from mobile_picking_private.stock(v.item_code)$new$;
  if position(old in d)=0 then raise exception 'Unexpected Store increase allocator';end if;
  d:=replace(d,old,replacement);
  old:=$old$if p_returned is distinct from true then raise sqlstate '22023' using message='Confirm the removed units are back on the shelf before reducing Qty.';end if;$old$;
  if position(old in d)=0 then raise exception 'Unexpected Store reduction guard';end if;
  d:=replace(d,old,'-- Keep p_returned in frozen receipts, but all new Store reductions retain their difference.');
  old:=$old$v_take:=least(pool.qty,v_remaining);
      if v_take>0 then update mobile_picking_private.allocations$old$;
  replacement:=$new$v_take:=least(pool.qty,v_remaining);
      if pool.qty>v_take then
        insert into mobile_picking_private.store_retained_allocations(line_id,item_code,batch_no,expiry_date,held_cycle,qty)
          values(v.id,v.item_code,pool.batch_no,pool.expiry_date,
            ((now() at time zone 'Asia/Dubai')+interval '3 hours')::date,pool.qty-v_take)
          on conflict(line_id,batch_no,held_cycle) do update
            set qty=store_retained_allocations.qty+excluded.qty,updated_at=clock_timestamp();
      end if;
      if v_take>0 then update mobile_picking_private.allocations$new$;
  if position(old in d)=0 then raise exception 'Unexpected Store reduction allocator';end if;
  d:=replace(d,old,replacement);
  old:=$old$jsonb_build_object('batches',(select jsonb_agg(to_jsonb(a)) from mobile_picking_private.allocations a where line_id=v.id))$old$;
  replacement:=$new$jsonb_build_object('batches',(select jsonb_agg(to_jsonb(a)) from mobile_picking_private.allocations a where line_id=v.id),
      'retained_batches',(select jsonb_agg(to_jsonb(h)) from mobile_picking_private.store_retained_allocations h where h.line_id=v.id))$new$;
  if position(old in d)=0 then raise exception 'Unexpected Store audit payload';end if;
  d:=replace(d,old,replacement);
  old:=$old$case when v_delta<0 then ' [Removed units explicitly returned]' else '' end$old$;
  replacement:=$new$case when v_delta<0 then
      ' [Difference retained for this branch until a verified later work cycle]' else '' end$new$;
  if position(old in d)=0 then raise exception 'Unexpected Store audit note';end if;
  d:=replace(d,old,replacement);
  old:=$old$insert into mobile_picking_private.operations values(p_request_id,uid,v_payload,v_response,now());$old$;
  replacement:=$new$v_response:=v_response||jsonb_build_object('retained_qty',
    (select coalesce(sum(h.qty),0) from mobile_picking_private.store_retained_allocations h
      where h.line_id=v.id and mobile_picking_private.store_retained_cycle_active(h.held_cycle)));
  insert into mobile_picking_private.operations values(p_request_id,uid,v_payload,v_response,now());$new$;
  if position(old in d)=0 then raise exception 'Unexpected Store operation receipt';end if;
  d:=replace(d,old,replacement);
  execute d;
end $patch$;
