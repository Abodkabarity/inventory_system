-- Allocation never runs in the branch Submit or ledger publication transaction.
set local lock_timeout='5s';
set local statement_timeout='60s';
create index if not exists mobile_pick_ledger_item_lookup on public.stk_ledger_batch(company,report_branch_id,branch_name,item_code,report_date);
create table mobile_picking_private.ledger_publication (
 singleton boolean primary key default true check(singleton), generation bigint not null default 1,
 report_date date not null,source_hash text not null,row_count bigint not null,imported_at timestamptz not null,published_at timestamptz not null default clock_timestamp()
);
create table mobile_picking_private.reservation_signals (
 id bigint generated always as identity primary key,branch text,movement_date date,
 created_at timestamptz not null default clock_timestamp()
);
create table mobile_picking_private.reservation_jobs (
 branch text not null,movement_date date not null,primary key(branch,movement_date),
 generation bigint not null,status text not null default 'queued' check(status in ('queued','waiting','done','review','failed','skipped')),
 cursor_item text,processed integer not null default 0,review_items integer not null default 0,
 failures integer not null default 0,next_attempt_at timestamptz not null default clock_timestamp(),
 last_error text,requested_at timestamptz not null default clock_timestamp(),updated_at timestamptz not null default clock_timestamp()
);
create index mobile_pick_reservation_jobs_due on mobile_picking_private.reservation_jobs(next_attempt_at,requested_at,branch) where status in ('queued','waiting');
alter table mobile_picking_private.ledger_publication enable row level security;
alter table mobile_picking_private.reservation_signals enable row level security;
alter table mobile_picking_private.reservation_jobs enable row level security;
revoke all on mobile_picking_private.ledger_publication,mobile_picking_private.reservation_signals,mobile_picking_private.reservation_jobs from public,anon,authenticated;
revoke all on sequence mobile_picking_private.reservation_signals_id_seq from public,anon,authenticated;

-- Called by the privileged importer AFTER exact source-cell/count verification,
-- in the SAME transaction as publication. A failed import rolls this back too.
create function mobile_picking_private.publish_reservation_ledger(p_date date,p_hash text,p_rows bigint) returns void
language plpgsql security definer set search_path='' as $$
declare n bigint;ordinals bigint;first_row integer;last_row integer;h text;imports timestamptz;g bigint;
begin
 if p_date is null or p_hash is null or p_hash!~'^[0-9a-f]{64}$' or p_rows is null or p_rows<=0 then raise sqlstate '22023' using message='Invalid verified ledger publication.';end if;
 select count(*),count(distinct s.source_row_no),min(s.source_row_no),max(s.source_row_no),min(s.source_file_sha256),min(s.imported_at)
 into n,ordinals,first_row,last_row,h,imports from public.stk_ledger_batch s
 where s.report_date=p_date and s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE';
 if n<>p_rows or ordinals<>n or first_row<>1 or last_row<>n or h is distinct from p_hash
 or exists(select 1 from public.stk_ledger_batch s where s.report_date=p_date and s.company='APG' and s.report_branch_id=68 and s.source_file_sha256<>p_hash)
 then raise sqlstate '22023' using message='Ledger publication is incomplete or mixed.';end if;
 if p_date<(select max(report_date) from public.stk_ledger_batch where company='APG' and report_branch_id=68 and branch_name='STORE') then return;end if;
 insert into mobile_picking_private.ledger_publication as old(singleton,report_date,source_hash,row_count,imported_at)
 values(true,p_date,p_hash,p_rows,imports)
 on conflict(singleton) do update set generation=old.generation+1,report_date=excluded.report_date,source_hash=excluded.source_hash,row_count=excluded.row_count,imported_at=excluded.imported_at,published_at=clock_timestamp()
 where (old.report_date,old.source_hash,old.row_count,old.imported_at) is distinct from (excluded.report_date,excluded.source_hash,excluded.row_count,excluded.imported_at)
 returning generation into g;
 if g is not null then insert into mobile_picking_private.reservation_signals(branch,movement_date) values(null,null);end if;
end $$;

create function mobile_picking_private.queue_submitted_reservation() returns trigger language plpgsql security definer set search_path='' as $$
begin
 -- Append only: no SKU read, ledger lock or conflict with a running job row.
 if new.status='submitted' then insert into mobile_picking_private.reservation_signals(branch,movement_date) values(new.branch_name,new.run_date);end if;
 return new;
end $$;
create trigger zzzz_mobile_pick_enqueue_only after insert or update of status on public.order_submissions for each row execute function mobile_picking_private.queue_submitted_reservation();

create function mobile_picking_private.reserve_background_item(p_branch text,p_date date,p_category text,p_item text,p_expected numeric,p_report date,p_hash text) returns boolean
language plpgsql set search_path='' as $$
declare l mobile_picking_private.lines;pool record;remaining numeric;before_qty numeric;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0)) then raise lock_not_available using message='SKU busy';end if;
 -- Fence concurrent source changes without accepting an old expected Qty.
 perform 1 from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order' for share;
 perform 1 from public.daily_order d where d.branch=p_branch and d.run_date=p_date and d.item_code=p_item for share;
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

-- One bounded tick per transaction, including persistent failure/backoff records.
create function mobile_picking_private.work_reservations(p_limit integer default 25) returns jsonb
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
  insert into mobile_picking_private.reservation_jobs as old(branch,movement_date,generation)
  select s.branch_name,s.run_date,pub.generation from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
  where s.status='submitted' and b.is_active and s.run_date=cycle_date and (all_branches or exists(select 1 from mobile_picking_private.reservation_signals q where q.id=any(signal_ids) and q.branch=s.branch_name and q.movement_date=s.run_date))
  order by coalesce(s.submitted_at,s.created_at,s.run_date::timestamptz),s.branch_name
  on conflict(branch,movement_date) do update set generation=excluded.generation,status='queued',cursor_item=null,processed=0,review_items=0,failures=0,next_attempt_at=clock_timestamp(),last_error=null,requested_at=clock_timestamp(),updated_at=clock_timestamp();
  delete from mobile_picking_private.reservation_signals where id=any(signal_ids);
 end if;
 select * into j from mobile_picking_private.reservation_jobs where status in ('queued','waiting') and next_attempt_at<=clock_timestamp()
 order by requested_at,branch limit 1 for update skip locked;
 if not found then return jsonb_build_object('state','idle');end if;
 if j.generation<>pub.generation then
  update mobile_picking_private.reservation_jobs set generation=pub.generation,status='queued',cursor_item=null,processed=0,review_items=0,failures=0,next_attempt_at=clock_timestamp(),last_error=null where branch=j.branch and movement_date=j.movement_date;
  return jsonb_build_object('state','generation_reset');
 end if;
 if j.movement_date<>cycle_date or not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name where s.branch_name=j.branch and s.run_date=j.movement_date and s.status='submitted' and b.is_active) then
  update mobile_picking_private.reservation_jobs set status='skipped',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date;
  return jsonb_build_object('state','skipped');end if;
 begin
  if not pg_try_advisory_xact_lock(hashtextextended('mobile-category:'||j.movement_date||':'||j.branch||':General',0))
  or not pg_try_advisory_xact_lock(hashtextextended('mobile-category:'||j.movement_date||':'||j.branch||':Medicine',0)) then raise lock_not_available using message='Section busy';end if;
  lock table public.stk_ledger_batch in share mode;
  select * into ledger from mobile_picking_private.cycle_ledger();
  if ledger.report_date is null or ledger.report_date<>pub.report_date or ledger.source_hash<>pub.source_hash or ledger.imported_at<>pub.imported_at then
   update mobile_picking_private.reservation_jobs set status='waiting',next_attempt_at=clock_timestamp()+interval '1 minute',last_error='Waiting for a verified ledger publication in this work cycle.',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date;
   return jsonb_build_object('state','waiting_for_ledger');end if;
  if exists(select 1 from mobile_picking_private.category_claims c where c.branch=j.branch and c.movement_date=j.movement_date and c.active and (c.offline_pinned or c.lease_until>clock_timestamp())) then
   update mobile_picking_private.reservation_jobs set status='waiting',next_attempt_at=clock_timestamp()+interval '1 minute',last_error='Device workspace is active; downloaded budgets remain unchanged.',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date;
   return jsonb_build_object('state','waiting_for_device');end if;
  perform set_config('mobile_picking.background_refresh','deferred',true);
  for r in
   select m.item_code,sum(greatest(m.qty,0)) expected,case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),min(m.store_item_classifications),'')) like '%general%' then 'General' else 'Medicine' end category
   from public.product_movement_history m left join public.daily_order d on d.branch=m.branch and d.run_date=m.movement_date and d.item_code=m.item_code
   where m.branch=j.branch and m.movement_date=j.movement_date and m.movement_type='daily_order' and (j.cursor_item is null or m.item_code>j.cursor_item)
   group by m.item_code,d.store_item_classifications having sum(greatest(m.qty,0))>0 order by m.item_code limit p_limit
  loop
   ok:=mobile_picking_private.reserve_background_item(j.branch,j.movement_date,r.category,r.item_code,r.expected,ledger.report_date,ledger.source_hash);
   counted:=counted+1;if not ok then reviews:=reviews+1;end if;last_code:=r.item_code;
   exit when clock_timestamp()-started>interval '6 seconds';
  end loop;
  perform set_config('mobile_picking.background_refresh','',true);
  perform mobile_picking_private.refresh_monitor(j.branch,j.movement_date);
  update mobile_picking_private.reservation_jobs set cursor_item=coalesce(last_code,cursor_item),processed=processed+counted,review_items=review_items+reviews,
   status=case when counted=0 then case when review_items>0 then 'review' else 'done' end else 'queued' end,
   failures=0,next_attempt_at=clock_timestamp(),last_error=null,updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date;
 exception when lock_not_available or deadlock_detected or serialization_failure then
  update mobile_picking_private.reservation_jobs set status='waiting',next_attempt_at=clock_timestamp()+interval '5 seconds',last_error=sqlstate||': busy; retrying',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date;
  return jsonb_build_object('state','retry_busy');
 when query_canceled then
  update mobile_picking_private.reservation_jobs set failures=failures+1,status=case when failures>=4 then 'failed' else 'waiting' end,next_attempt_at=clock_timestamp()+interval '1 minute',last_error='Bounded worker timeout; prior page retained.',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date;
  return jsonb_build_object('state','retry_timeout');
 when others then
  get stacked diagnostics err=message_text;
  update mobile_picking_private.reservation_jobs set failures=failures+1,status=case when failures>=4 then 'failed' else 'waiting' end,next_attempt_at=clock_timestamp()+interval '1 minute',last_error=left(sqlstate||': '||err,700),updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date;
  return jsonb_build_object('state','retry_error');
 end;
 return jsonb_build_object('state',case when counted=0 then 'done' else 'page' end,'processed',counted,'review',reviews);
end $$;

-- Avoid O(products squared) monitor aggregation; refresh once per worker page.
create or replace function mobile_picking_private.after_monitor_line() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if current_setting('mobile_picking.background_refresh',true) is distinct from 'deferred' then perform mobile_picking_private.refresh_monitor(new.branch,new.movement_date);end if;
 return new;
end $$;
revoke all on function mobile_picking_private.publish_reservation_ledger(date,text,bigint),mobile_picking_private.queue_submitted_reservation(),mobile_picking_private.reserve_background_item(text,date,text,text,numeric,date,text),mobile_picking_private.work_reservations(integer),mobile_picking_private.after_monitor_line() from public,anon,authenticated;
-- Deliberately private SQL job; no HTTP endpoint and no client/service-role grant.
select cron.schedule('mobile-picking-reservations','5 seconds',
 $job$set statement_timeout='12s'; set lock_timeout='400ms'; select mobile_picking_private.work_reservations(100);$job$);
-- Offline download consumes prepared budgets; it must not allocate a whole branch
-- synchronously while the background queue is still preparing it.
do $offline$ declare d text;needle text:='perform mobile_picking_private.reserve_submitted_order(p_branch,p_date,p_category);';begin
 select pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure) into d;
 if position(needle in d)=0 then raise exception 'Offline preparation changed; review before queue integration';end if;
 execute replace(d,needle,$guard$
 if exists(select 1 from mobile_picking_private.reservation_jobs j where j.branch=p_branch and j.movement_date=p_date and j.status in ('review','failed')) then
  raise sqlstate 'PT409' using message='Order reservations need Store/Inventory review before this section can be downloaded.';
 end if;
 if exists(select 1 from mobile_picking_private.reservation_signals q where q.branch is null or (q.branch=p_branch and q.movement_date=p_date))
 or not exists(select 1 from mobile_picking_private.reservation_jobs j join mobile_picking_private.ledger_publication pub on pub.singleton and pub.generation=j.generation
 where j.branch=p_branch and j.movement_date=p_date and j.status='done') then
  raise sqlstate 'PT409' using message='Batch reservations are being prepared in the background. Please reopen this section shortly.';
 end if;
$guard$);
 select pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure) into d;
 if position('-- Stable SKU ordering matches competing multi-product offline preparations.' in d)=0 then raise exception 'Offline reserve fallback changed';end if;
 d:=substring(d from 1 for position('-- Stable SKU ordering matches competing multi-product offline preparations.' in d)-1)
 ||substring(d from position('update mobile_picking_private.category_claims set offline_pinned=true' in d));
 execute d;
end $offline$;
