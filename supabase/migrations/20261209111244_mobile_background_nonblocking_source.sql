-- Queue scopes match independent Medicine/General device ownership.
alter table mobile_picking_private.reservation_jobs add column category text not null default 'Medicine' check(category in ('Medicine','General'));
alter table mobile_picking_private.reservation_jobs drop constraint reservation_jobs_pkey;
alter table mobile_picking_private.reservation_jobs add primary key(branch,movement_date,category);
-- Restart metadata cursors safely; existing stock allocations are idempotent.
update mobile_picking_private.reservation_jobs set status='queued',cursor_item=null,processed=0,review_items=0,failures=0,next_attempt_at=clock_timestamp();
insert into mobile_picking_private.reservation_jobs(branch,movement_date,category,generation)
select branch,movement_date,'General',generation from mobile_picking_private.reservation_jobs where category='Medicine';
-- Source synchronization must not wait behind a background reservation page.
create or replace function mobile_picking_private.reserve_background_item(p_branch text,p_date date,p_category text,p_item text,p_expected numeric,p_report date,p_hash text) returns boolean
language plpgsql set search_path='' as $$
declare l mobile_picking_private.lines;pool record;remaining numeric;before_qty numeric;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0)) then raise lock_not_available using message='SKU busy';end if;
 -- Optimistic source reads: never hold branch source-row locks during allocation.
 if (select sum(greatest(m.qty,0)) from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order') is distinct from p_expected then return false;end if;
 if (select case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),(select min(m.store_item_classifications) from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order'),'')) like '%general%' then 'General' else 'Medicine' end from (select 1) seed left join public.daily_order d on d.branch=p_branch and d.run_date=p_date and d.item_code=p_item) is distinct from p_category then return false;end if;
 -- Caller already holds category -> ledger SHARE. Match the allocator's SKU lock.

 if exists(select 1 from mobile_picking_private.lines x where x.branch=p_branch and x.movement_date=p_date and x.item_code=p_item and x.category<>p_category and x.status<>'released') then return false;end if;
 select * into l from mobile_picking_private.lines where branch=p_branch and movement_date=p_date and category=p_category and item_code=p_item for update;
 if l.id is not null then
  if l.expected_qty<>p_expected or l.status='released' then return false;end if;
  -- Physical/claimed/confirmed/uploaded reservations are immutable to this worker.
  if l.status<>'reserved' or not l.offline_prefetched or l.owner_id<>'00000000-0000-0000-0000-000000000000' then return true;end if;
  if l.expected_qty<>p_expected or l.qty<>(select coalesce(sum(a.qty),0) from mobile_picking_private.allocations a where a.line_id=l.id) then return false;end if;
 else
  -- Respect existing legacy uploads rather than manufacturing another reservation.
  if exists(select 1 from public.mobile_order_pick_results r where r.branch=p_branch and r.movement_date=p_date and r.item_code=p_item and r.picked_qty>0) then return false;end if;
  insert into mobile_picking_private.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty,offline_prefetched,report_date,source_hash)
  values(p_branch,p_date,p_category,p_item,'00000000-0000-0000-0000-000000000000','Order reservation',p_expected,'reserved',0,true,p_report,p_hash) returning * into l;
 end if;
 before_qty:=l.qty;remaining:=p_expected-l.qty;
 for pool in select * from mobile_picking_private.stock(p_item) where available_qty>0 order by expiry_date nulls last,batch_no loop
  exit when remaining<=0;
  insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty) values(l.id,p_item,pool.batch_no,pool.expiry_date,least(pool.available_qty,remaining))
  on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
  remaining:=remaining-least(pool.available_qty,remaining);
 end loop;
 update mobile_picking_private.lines set qty=p_expected-remaining,report_date=p_report,source_hash=p_hash,
 revision=revision+case when before_qty<>p_expected-remaining then 1 else 0 end,updated_at=case when before_qty<>p_expected-remaining then clock_timestamp() else updated_at end where id=l.id;
 if before_qty<>p_expected-remaining then
  insert into mobile_picking_private.events(line_id,actor_id,action,after_state,note) values(l.id,'00000000-0000-0000-0000-000000000000','background_reservation',mobile_picking_private.line_json(l.id),'Verified ledger: background FEFO allocation; no physical scan');
 end if;
 return true;
end $$;

create or replace function mobile_picking_private.work_reservations(p_limit integer default 25) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='400ms' as $$
declare pub mobile_picking_private.ledger_publication;ledger record;j mobile_picking_private.reservation_jobs;r record;
 cycle_date date:=(mobile_picking_private.work_cycle_start() at time zone 'Asia/Dubai')::date+1;
 signal_ids bigint[];all_branches boolean;counted integer:=0;reviews integer:=0;started timestamptz:=clock_timestamp();last_code text;ok boolean;err text;
begin
 if p_limit is null or p_limit<1 or p_limit>100 then raise sqlstate '22023' using message='Invalid background reservation page size.';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('mobile-picking-background-worker',0)) then return jsonb_build_object('state','busy');end if;
 select * into pub from mobile_picking_private.ledger_publication where singleton;
 if not found then return jsonb_build_object('state','waiting_for_publication');end if;
 -- No full-table stock scans when the queue is empty.
 if not exists(select 1 from mobile_picking_private.reservation_signals) and not exists(select 1 from mobile_picking_private.reservation_jobs where status in ('queued','waiting') and next_attempt_at<=clock_timestamp()) then return jsonb_build_object('state','idle');end if;
 select array_agg(id),coalesce(bool_or(branch is null),false) into signal_ids,all_branches from (select * from mobile_picking_private.reservation_signals order by id limit 4000)s;
 if signal_ids is not null then
  insert into mobile_picking_private.reservation_jobs as old(branch,movement_date,category,generation,status)
  select s.branch_name,s.run_date,cat.category,pub.generation,case when m.required_items=0 then 'done' else 'queued' end from public.order_submissions s join public.branches b on b.branch_name=s.branch_name cross join (values('Medicine'),('General'))cat(category) left join public.mobile_pick_monitor_status m on m.branch=s.branch_name and m.movement_date=s.run_date and m.category=cat.category
  where s.status='submitted' and b.is_active and s.run_date=cycle_date and (all_branches or exists(select 1 from mobile_picking_private.reservation_signals q where q.id=any(signal_ids) and q.branch=s.branch_name and q.movement_date=s.run_date))
  order by coalesce(s.submitted_at,s.created_at,s.run_date::timestamptz),s.branch_name,cat.category
  on conflict(branch,movement_date,category) do update set generation=excluded.generation,status=excluded.status,cursor_item=null,processed=0,review_items=0,failures=0,next_attempt_at=clock_timestamp(),last_error=null,requested_at=clock_timestamp(),updated_at=clock_timestamp();
  delete from mobile_picking_private.reservation_signals where id=any(signal_ids);
 end if;
 select * into j from mobile_picking_private.reservation_jobs where status in ('queued','waiting') and next_attempt_at<=clock_timestamp()
 order by requested_at,branch,category limit 1 for update skip locked;
 if not found then return jsonb_build_object('state','idle');end if;
 if j.generation<>pub.generation then
  update mobile_picking_private.reservation_jobs set generation=pub.generation,status='queued',cursor_item=null,processed=0,review_items=0,failures=0,next_attempt_at=clock_timestamp(),last_error=null where branch=j.branch and movement_date=j.movement_date and category=j.category;
  return jsonb_build_object('state','generation_reset');
 end if;
 if j.movement_date<>cycle_date or not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name where s.branch_name=j.branch and s.run_date=j.movement_date and s.status='submitted' and b.is_active) then
  update mobile_picking_private.reservation_jobs set status='skipped',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
  return jsonb_build_object('state','skipped');end if;
 begin
  if not pg_try_advisory_xact_lock(hashtextextended('mobile-category:'||j.movement_date||':'||j.branch||':'||j.category,0)) then raise lock_not_available using message='Section busy';end if;
  lock table public.stk_ledger_batch in share mode;
  select * into ledger from mobile_picking_private.cycle_ledger();
  if ledger.report_date is null or ledger.report_date<>pub.report_date or ledger.source_hash<>pub.source_hash or ledger.imported_at<>pub.imported_at then
   update mobile_picking_private.reservation_jobs set status='waiting',next_attempt_at=clock_timestamp()+interval '1 minute',last_error='Waiting for a verified ledger publication in this work cycle.',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
   return jsonb_build_object('state','waiting_for_ledger');end if;
  if exists(select 1 from mobile_picking_private.category_claims c where c.branch=j.branch and c.movement_date=j.movement_date and c.category=j.category and c.active and (c.offline_pinned or c.lease_until>clock_timestamp())) then
   update mobile_picking_private.reservation_jobs set status='waiting',next_attempt_at=clock_timestamp()+interval '1 minute',last_error='Device workspace is active; downloaded budgets remain unchanged.',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
   return jsonb_build_object('state','waiting_for_device');end if;
  perform set_config('mobile_picking.background_refresh','deferred',true);
  for r in
   select m.item_code,sum(greatest(m.qty,0)) expected,case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),min(m.store_item_classifications),'')) like '%general%' then 'General' else 'Medicine' end category
   from public.product_movement_history m left join public.daily_order d on d.branch=m.branch and d.run_date=m.movement_date and d.item_code=m.item_code
   where m.branch=j.branch and m.movement_date=j.movement_date and m.movement_type='daily_order' and (j.cursor_item is null or m.item_code>j.cursor_item)
   group by m.item_code,d.store_item_classifications having sum(greatest(m.qty,0))>0 and (case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),min(m.store_item_classifications),'')) like '%general%' then 'General' else 'Medicine' end)=j.category order by m.item_code limit p_limit
  loop
   ok:=mobile_picking_private.reserve_background_item(j.branch,j.movement_date,r.category,r.item_code,r.expected,ledger.report_date,ledger.source_hash);
   counted:=counted+1;if not ok then reviews:=reviews+1;end if;last_code:=r.item_code;
   exit when clock_timestamp()-started>interval '6 seconds';
  end loop;
  if exists(select 1 from mobile_picking_private.reservation_signals q where q.branch=j.branch and q.movement_date=j.movement_date) then
   raise sqlstate 'PT409' using message='Submission changed during background page; retry with current source.';
  end if;
  perform set_config('mobile_picking.background_refresh','',true);
  perform mobile_picking_private.refresh_monitor(j.branch,j.movement_date);
  update mobile_picking_private.reservation_jobs set cursor_item=coalesce(last_code,cursor_item),processed=processed+counted,review_items=review_items+reviews,
   status=case when counted=0 then case when review_items>0 then 'review' else 'done' end else 'queued' end,
   failures=0,next_attempt_at=clock_timestamp(),last_error=null,updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
 exception when lock_not_available or deadlock_detected or serialization_failure or sqlstate 'PT409' then
  update mobile_picking_private.reservation_jobs set status='waiting',next_attempt_at=clock_timestamp()+interval '5 seconds',last_error=sqlstate||': busy; retrying',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
  return jsonb_build_object('state','retry_busy');
 when query_canceled then
  update mobile_picking_private.reservation_jobs set failures=failures+1,status=case when failures>=4 then 'failed' else 'waiting' end,next_attempt_at=clock_timestamp()+interval '1 minute',last_error='Bounded worker timeout; prior page retained.',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
  return jsonb_build_object('state','retry_timeout');
 when others then
  get stacked diagnostics err=message_text;
  update mobile_picking_private.reservation_jobs set failures=failures+1,status=case when failures>=4 then 'failed' else 'waiting' end,next_attempt_at=clock_timestamp()+interval '1 minute',last_error=left(sqlstate||': '||err,700),updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
  return jsonb_build_object('state','retry_error');
 end;
 return jsonb_build_object('state',case when counted=0 then 'done' else 'page' end,'processed',counted,'review',reviews);
end $$;


do $scope$ declare d text;needle text:='j.branch=p_branch and j.movement_date=p_date';begin
 select pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure) into d;
 if position(needle in d)=0 then raise exception 'Offline queue readiness guard changed';end if;
 execute replace(d,needle,needle||' and j.category=p_category');
end $scope$;
