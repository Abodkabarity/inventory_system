-- User permits overlapping preparation plans, including other offline devices.
-- Plans are not physical picks and do not consume/revoke another device's work.
set local lock_timeout='5s';
set local statement_timeout='30s';
create table mobile_picking_private.shared_preparation_capacity(
 line_id uuid not null references mobile_picking_private.lines(id),
 claim_id uuid not null references mobile_picking_private.category_claims(claim_id),
 batch_no text not null, expiry_date date, report_date date not null, source_hash text not null,
 qty numeric not null check(qty>0 and qty not in('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)),
 used_qty numeric not null default 0 check(used_qty>=0 and used_qty<=qty),
 created_at timestamptz not null default clock_timestamp(),
 primary key(line_id,claim_id)
);
alter table mobile_picking_private.shared_preparation_capacity enable row level security;
revoke all on mobile_picking_private.shared_preparation_capacity from public,anon,authenticated;

create function mobile_picking_private.plan_shared_preparation(p_branch text,p_date date,p_category text,p_claim uuid)
returns void language plpgsql set search_path='' as $$
declare pub record;
begin
 select * into pub from mobile_picking_private.require_cycle_ledger();
 -- One grouped ledger read per section, never a request per product scan. A
 -- positive expiry bucket must also have a positive signed whole-batch balance.
 insert into mobile_picking_private.shared_preparation_capacity(line_id,claim_id,batch_no,expiry_date,report_date,source_hash,qty)
 with pools as materialized(
  select s.item_code,coalesce(btrim(s.batch_no),'') batch_no,s.expiry_date,sum(s.actual_qty) qty,
   sum(sum(s.actual_qty))over(partition by s.item_code,coalesce(btrim(s.batch_no),'')) signed_qty
  from public.stk_ledger_batch s
  where s.company='APG'and s.report_branch_id=68 and s.branch_name='STORE'and s.report_date=pub.report_date
   and exists(select 1 from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date
    and l.category=p_category and l.item_code=s.item_code)
  group by s.item_code,coalesce(btrim(s.batch_no),''),s.expiry_date
 ), chosen as(select distinct on(item_code)item_code,batch_no,expiry_date from pools
  where qty>0 and signed_qty>0 and(expiry_date is null or expiry_date>=(now()at time zone 'Asia/Dubai')::date)
  order by item_code,expiry_date nulls last,batch_no)
 select l.id,p_claim,p.batch_no,p.expiry_date,pub.report_date,pub.source_hash,
  l.expected_qty-mobile_picking_private.mobile_line_budget(l.id)
 from mobile_picking_private.lines l join chosen p on p.item_code=l.item_code
 where l.branch=p_branch and l.movement_date=p_date and l.category=p_category
  and l.status in('reserved','confirmed','submitted','reconciled')and not(l.status='reconciled'and l.qty>0)
  and l.expected_qty>mobile_picking_private.mobile_line_budget(l.id)
 on conflict(line_id,claim_id)do nothing;
end $$;

create function mobile_picking_private.shared_preparation_remaining(p_line uuid,p_claim uuid)
returns numeric language sql stable set search_path='' as $$
 select coalesce((select s.qty-s.used_qty from mobile_picking_private.shared_preparation_capacity s
  where s.line_id=p_line and s.claim_id=p_claim),0)
$$;

create function mobile_picking_private.use_shared_preparation(p_line uuid,p_claim uuid,p_amount numeric)
returns void language plpgsql set search_path='' as $$
declare l mobile_picking_private.lines;s mobile_picking_private.shared_preparation_capacity;needed numeric;
begin
 select * into l from mobile_picking_private.lines where id=p_line;
 -- Category ownership and the original revision are checked by the caller.
 lock table public.stk_ledger_batch in share mode;
 perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||l.item_code,0));
 select * into l from mobile_picking_private.lines where id=p_line for update;
 needed:=greatest(0,p_amount-mobile_picking_private.mobile_line_budget(p_line));
 if needed=0 then return;end if;
 select * into s from mobile_picking_private.shared_preparation_capacity
  where line_id=p_line and claim_id=p_claim for update;
 if s.line_id is null or needed>s.qty-s.used_qty or p_amount>l.expected_qty then
  raise sqlstate '22023' using message='Quantity exceeds the downloaded preparation plan.';
 end if;
 -- Preserve the downloaded physical batch reference, even after another device
 -- uploads. Latest real stock is revalidated by the existing final export gate.
 if l.status='reserved' then
  perform mobile_picking_private.reuse_mobile_batches(l.id,l.item_code,greatest(0,p_amount-l.qty));
  insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
   values(l.id,l.item_code,s.batch_no,s.expiry_date,needed)
  on conflict(line_id,batch_no)do update set qty=allocations.qty+excluded.qty;
  update mobile_picking_private.lines set qty=(select sum(a.qty)from mobile_picking_private.allocations a where a.line_id=l.id)where id=l.id;
 else
  perform mobile_picking_private.hold_mobile_batch(l.id,l.item_code,s.batch_no,s.expiry_date,needed);
 end if;
 update mobile_picking_private.shared_preparation_capacity set used_qty=used_qty+needed where line_id=p_line and claim_id=p_claim;
 insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
  values(l.id,auth.uid(),'shared_preparation_used',jsonb_build_object('qty',l.qty),
   jsonb_build_object('additional_qty',needed,'batch_no',s.batch_no,'report_date',s.report_date,'source_hash',s.source_hash),
   'Actual preparation accepted from a nonexclusive downloaded batch plan. Other devices remain unchanged; export requires real stock coverage.');
end $$;
revoke all on function mobile_picking_private.plan_shared_preparation(text,date,text,uuid),
 mobile_picking_private.shared_preparation_remaining(uuid,uuid),mobile_picking_private.use_shared_preparation(uuid,uuid,numeric)
 from public,anon,authenticated;

do $patch$declare d text;old text;sig text;begin
 d:=pg_get_functiondef('mobile_picking_private.offline_update_payload(text,date,text)'::regprocedure);
 old:='),batches as(select line_id,batch_no,min(expiry_date) expiry_date,sum(qty) qty from commitments group by line_id,batch_no)';
 if position(old in d)=0 then raise exception 'Unexpected offline payload commitments';end if;
 d:=replace(d,old,$new$
  union all select s.line_id,s.batch_no,s.expiry_date,s.qty-s.used_qty
   from mobile_picking_private.shared_preparation_capacity s join lines l on l.id=s.line_id
   join mobile_picking_private.category_claims c on c.claim_id=s.claim_id
   where c.active and c.offline_pinned and s.qty>s.used_qty
 ),batches as(select line_id,batch_no,min(expiry_date) expiry_date,sum(qty) qty from commitments group by line_id,batch_no)$new$);
 old:='jsonb_agg(mobile_picking_private.line_json(l.id) order by l.item_code)';
 if position(old in d)=0 then raise exception 'Unexpected offline planned line view';end if;
 d:=replace(d,old,$planned$jsonb_agg(case when l.status='reserved' then
  mobile_picking_private.line_json(l.id)||jsonb_build_object('qty',(select b.qty from budgets b where b.item_code=l.item_code),
   'allocations',(select b.allocations from budgets b where b.item_code=l.item_code))
  else mobile_picking_private.line_json(l.id)end order by l.item_code)$planned$);
 execute d;
 d:=pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure);
 old:='amount>greatest(l.qty,mobile_picking_private.mobile_line_budget(l.id))';
 if position(old in d)=0 then raise exception 'Unexpected offline quantity limit';end if;
 d:=replace(d,old,'amount>least(l.expected_qty,greatest(l.qty,mobile_picking_private.mobile_line_budget(l.id))+mobile_picking_private.shared_preparation_remaining(l.id,p_claim_id))');
 old:='   if l.status in (''submitted'',''reconciled'') then';
 if position(old in d)=0 then raise exception 'Unexpected offline materialization boundary';end if;
 d:=replace(d,old,$new$
   if amount>0 then perform mobile_picking_private.use_shared_preparation(l.id,p_claim_id,amount);end if;
$new$||old);
 old:=' perform mobile_picking_private.pin_current_holds(p_branch,p_date,p_category);';
 if position(old in d)=0 then raise exception 'Unexpected prepare payload boundary';end if;
 d:=replace(d,old,$new$
 if p_action='prepare' then perform mobile_picking_private.plan_shared_preparation(p_branch,p_date,p_category,p_claim_id);end if;
$new$||old);
 execute d;
 d:=pg_get_functiondef('mobile_picking_private.reopen_mobile_updates(text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure);
 old:=' result:=mobile_picking_private.offline_update_payload(p_branch,p_date,p_category)';
 if position(old in d)=0 then raise exception 'Unexpected reopened update payload';end if;
 execute replace(d,old,' perform mobile_picking_private.plan_shared_preparation(p_branch,p_date,p_category,p_claim);'||E'\n'||old);
 -- Final export counts physical prepared work and final export commitments, not
 -- unhandled planning budgets, even when the other device is offline. No donor
 -- row/revision/claim is changed, so its original offline upload remains valid.
 foreach sig in array array['mobile_picking_private.export_stock(uuid,text,date)',
  'mobile_picking_private.export_stock_unclamped(uuid,text,date)']loop
  d:=pg_get_functiondef(sig::regprocedure);
  old:='where a.item_code=p_item and a.line_id<>p_line and l.status in(''reserved'',''confirmed'',''submitted'')';
  if position(old in d)=0 then raise exception 'Unexpected export planning commitment';end if;
  d:=replace(d,old,'where a.item_code=p_item and a.line_id<>p_line and l.status in(''confirmed'',''submitted'')');
  execute d;
 end loop;
end $patch$;
notify pgrst,'reload schema';
