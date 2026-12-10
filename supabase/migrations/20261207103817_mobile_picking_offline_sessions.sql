-- Durable offline ownership, Submit-time order allocation and explicit administrative fencing.
alter table mobile_picking_private.category_claims add column offline_pinned boolean not null default false, add column offline_generation bigint not null default 0;
alter table mobile_picking_private.lines add column offline_prefetched boolean not null default false;
alter function public.mobile_pick_category(text,text,date,text,text,uuid,uuid) set schema mobile_picking_private;
alter function mobile_picking_private.mobile_pick_category(text,text,date,text,text,uuid,uuid) rename to category_online;
create function public.mobile_pick_category(p_action text,p_branch text,p_date date,p_category text,p_picker text,p_client_id uuid,p_claim_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();c mobile_picking_private.category_claims;
begin
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 select * into c from mobile_picking_private.category_claims where branch=p_branch and movement_date=p_date and category=p_category for update;
 if c.active and c.offline_pinned then
   if c.owner_id<>uid or c.client_id<>p_client_id or c.picker_name<>btrim(p_picker) or (p_action<>'acquire' and c.claim_id is distinct from p_claim_id) then
     raise sqlstate 'PT409' using message='This section is reserved for offline preparation. Store must disconnect the previous device before handoff.';
   end if;
   if p_action='release' then raise sqlstate 'PT409' using message='Synchronize and finish the offline workspace before releasing this section.';end if;
   update mobile_picking_private.category_claims set lease_until=clock_timestamp()+interval '120 seconds' where claim_id=c.claim_id;
 end if;
 return mobile_picking_private.category_online(p_action,p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id);
end $$;
create or replace function mobile_picking_private.assert_category(p_branch text,p_date date,p_category text,p_picker text,p_client uuid,p_claim uuid)
returns void language plpgsql set search_path='' as $$
declare uid uuid:=mobile_picking_private.assert_picker();
begin
 perform 1 from mobile_picking_private.category_claims c where c.branch=p_branch and c.movement_date=p_date and c.category=p_category
 and c.owner_id=uid and c.client_id=p_client and c.claim_id=p_claim and c.picker_name=btrim(p_picker) and c.active
 and (c.offline_pinned or c.lease_until>clock_timestamp()) for share;
 if not found then raise sqlstate 'PT409' using message='This device was disconnected or the section assignment changed. Unsynced work needs Store review.';end if;
end $$;
create function mobile_picking_private.offline_line_guard() returns trigger language plpgsql set search_path='' as $$
begin
 if exists(select 1 from mobile_picking_private.category_claims c where c.branch=new.branch and c.movement_date=new.movement_date and c.category=new.category and c.active and c.offline_pinned)
 and current_setting('mobile_picking.offline_write',true) is distinct from 'allowed' then
 raise sqlstate 'PT409' using message='This section is reserved offline. Synchronize or disconnect its device before modifying results.';end if;
 return new;
end $$;
create trigger aa_offline_line_guard before insert or update on mobile_picking_private.lines for each row execute function mobile_picking_private.offline_line_guard();
create function public.store_pick_disconnect_device(p_branch text,p_date date,p_category text,p_generation bigint,p_note text) returns void
language plpgsql security definer set search_path='' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();c mobile_picking_private.category_claims;
begin
 if length(btrim(coalesce(p_note,'')))<3 or length(p_note)>500 then raise sqlstate '22023' using message='Enter a handoff note describing the physical stock review.';end if;
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 select * into c from mobile_picking_private.category_claims where branch=p_branch and movement_date=p_date and category=p_category for update;
 if not found or not c.active or not c.offline_pinned or c.offline_generation is distinct from p_generation then raise sqlstate 'PT409' using message='Device assignment changed. Refresh before disconnecting.';end if;
 if c.lease_until>clock_timestamp() then raise sqlstate 'PT409' using message='The device is still connected. Ask the picker to synchronize first.';end if;
 update mobile_picking_private.category_claims set active=false,offline_pinned=false,offline_generation=offline_generation+1,claim_id=gen_random_uuid(),lease_until=clock_timestamp() where branch=p_branch and movement_date=p_date and category=p_category;
 insert into mobile_picking_private.category_events(branch,movement_date,category,actor_id,picker_name,action,previous_picker) values(p_branch,p_date,p_category,uid,p_note,'offline_disconnect',c.picker_name);
 perform mobile_picking_private.category_status(p_branch,p_date,p_category,'available','');
 -- Keep every allocation: physically picked units cannot be assumed returned.
end $$;
revoke all on function public.mobile_pick_category(text,text,date,text,text,uuid,uuid),public.store_pick_disconnect_device(text,date,text,bigint,text) from public,anon;
grant execute on function public.mobile_pick_category(text,text,date,text,text,uuid,uuid),public.store_pick_disconnect_device(text,date,text,bigint,text) to authenticated;
revoke all on function mobile_picking_private.category_online(text,text,date,text,text,uuid,uuid),mobile_picking_private.offline_line_guard() from public,anon,authenticated;
create function public.mobile_pick_offline(p_action text,p_branch text,p_date date,p_category text,p_picker text,p_client_id uuid,p_claim_id uuid,p_request_id uuid default null,p_rows jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='60s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();c mobile_picking_private.category_claims;r record;l mobile_picking_private.lines;row jsonb;result jsonb;payload jsonb;op mobile_picking_private.operations;amount numeric;reason text;
begin
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 perform mobile_picking_private.assert_category(p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id);
 select * into c from mobile_picking_private.category_claims where claim_id=p_claim_id for update;
 if p_action not in ('prepare','sync','finish') or p_action is null then raise sqlstate '22023' using message='Invalid offline action.';end if;
 perform set_config('mobile_picking.offline_write','allowed',true);
 perform set_config('mobile_picking.client_id',p_client_id::text,true);perform set_config('mobile_picking.claim_id',p_claim_id::text,true);
 if p_action='prepare' and not c.offline_pinned then
  perform mobile_picking_private.require_cycle_ledger();
  perform mobile_picking_private.reserve_submitted_order(p_branch,p_date,p_category);
  update mobile_picking_private.lines set owner_id=uid,picker_name=p_picker,revision=revision+1 where branch=p_branch and movement_date=p_date and category=p_category and owner_id='00000000-0000-0000-0000-000000000000';
  -- Stable SKU ordering matches competing multi-product offline preparations.
  for r in select x->>'item_code' code,(x->>'expected_qty')::numeric expected from jsonb_array_elements(public.store_pick_items(p_branch,p_date)) x where x->>'category'=p_category order by x->>'item_code' loop
   select * into l from mobile_picking_private.lines where branch=p_branch and movement_date=p_date and category=p_category and item_code=r.code;
   if l.id is null or l.status='released' then
    begin
     perform public.mobile_pick_batch('scan_reserve',p_branch,p_date,p_category,p_picker,r.code,null,coalesce(l.revision,0),gen_random_uuid(),r.code,false);
    exception when sqlstate 'PT409' then
     if sqlerrm<>'No unreserved batch Qty is available. Refresh to check again.' then raise;end if;
     insert into mobile_picking_private.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty,offline_prefetched)
     values(p_branch,p_date,p_category,r.code,uid,p_picker,r.expected,'reserved',0,true)
     on conflict(branch,movement_date,category,item_code) do update set status='reserved',qty=0,owner_id=uid,picker_name=p_picker,revision=lines.revision+1,offline_prefetched=true;
    end;
    update mobile_picking_private.lines set offline_prefetched=true where branch=p_branch and movement_date=p_date and category=p_category and item_code=r.code;
   end if;
  end loop;
  update mobile_picking_private.category_claims set offline_pinned=true,offline_generation=offline_generation+1 where claim_id=p_claim_id;
 elsif p_action in ('sync','finish') then
  if not c.offline_pinned then raise sqlstate 'PT409' using message='Offline workspace was disconnected.';end if;
  if p_request_id is null or p_rows is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)>4000 then raise sqlstate '22023' using message='Invalid offline synchronization.';end if;
  payload:=jsonb_build_array('offline_sync',p_claim_id,p_action,p_rows);
  select * into op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
   if op.owner_id<>uid or op.payload<>payload then raise sqlstate 'PT409' using message='Sync request ID already used.';end if;
   return op.response;
  end if;
  if (select count(distinct x->>'item_code') from jsonb_array_elements(p_rows)x)<>jsonb_array_length(p_rows) then raise sqlstate '22023' using message='Duplicate offline items.';end if;
  for row in select x from jsonb_array_elements(p_rows)x order by x->>'item_code' loop
   select * into l from mobile_picking_private.lines where branch=p_branch and movement_date=p_date and category=p_category and item_code=row->>'item_code' for update;
   if not found or l.revision<>(row->>'revision')::bigint or l.status in ('submitted','reconciled') then raise sqlstate 'PT409' using message='Order changed. Preserve offline work and ask Store to review.';end if;
   amount:=(row->>'qty')::numeric;reason:=row->>'outcome';
   if amount is null or amount<0 or amount>l.qty or amount in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) or reason not in ('prepared','not_found','barcode_unreadable') or (amount>0)<>(reason='prepared') then raise sqlstate '22023' using message='Offline Qty exceeds this device reserved budget.';end if;
   update mobile_picking_private.lines set offline_prefetched=false where id=l.id;
   if amount>0 then
    perform public.mobile_pick_batch(case when l.status='confirmed' then 'amend_pick' else 'confirm_pick' end,p_branch,p_date,p_category,p_picker,l.item_code,amount,l.revision,gen_random_uuid(),row->>'barcode',(row->>'returned')::boolean);
   else
    perform public.mobile_pick_batch(reason,p_branch,p_date,p_category,p_picker,l.item_code,null,l.revision,gen_random_uuid(),null,(row->>'returned')::boolean);
   end if;
   select * into l from mobile_picking_private.lines where id=l.id;
   perform public.mobile_pick_batch('submit',p_branch,p_date,p_category,p_picker,l.item_code,null,l.revision,gen_random_uuid(),null,false);
  end loop;
  if p_action='finish' then
   update mobile_picking_private.category_claims set offline_pinned=false where claim_id=p_claim_id;
  end if;
 end if;
 result:=jsonb_build_object('lines',coalesce((select jsonb_agg(mobile_picking_private.line_json(z.id) order by z.item_code) from mobile_picking_private.lines z where z.branch=p_branch and z.movement_date=p_date and z.category=p_category),'[]'::jsonb));
 if p_action in ('sync','finish') then insert into mobile_picking_private.operations values(p_request_id,uid,payload,result,clock_timestamp());end if;
 perform mobile_picking_private.refresh_monitor(p_branch,p_date);
 return result;
end $$;
revoke all on function public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb) from public,anon;
grant execute on function public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb) to authenticated;
-- Retain cache semantics: merely prefetching is not a successful physical scan.
do $patch$ declare d text;begin
 select pg_get_functiondef('mobile_picking_private.refresh_monitor(text,date)'::regprocedure) into d;
 if position('case when l.expected_qty=o.expected_qty then l.id end touched_id' in d)=0 then raise exception 'Unexpected monitor implementation';end if;
 execute replace(d,'case when l.expected_qty=o.expected_qty then l.id end touched_id','case when l.expected_qty=o.expected_qty and not l.offline_prefetched then l.id end touched_id');
end $patch$;
-- Submit-time allocation belongs to the order, before any picker/device.
create function mobile_picking_private.reserve_submitted_order(p_branch text,p_date date,p_only_category text default null) returns void
language plpgsql security definer set search_path='' set lock_timeout='5s' as $$
declare r record;l mobile_picking_private.lines;pool record;remaining numeric;ledger record;
begin
 if not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name where s.branch_name=p_branch and s.run_date=p_date and s.status='submitted' and b.is_active) then return;end if;
 -- Same category -> ledger -> sorted SKU lock order as preparation.
 if p_only_category is null or p_only_category='General' then perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':General',0));end if;
 if p_only_category is null or p_only_category='Medicine' then perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':Medicine',0));end if;
 lock table public.stk_ledger_batch in share mode;
 select * into ledger from mobile_picking_private.cycle_ledger();
 for r in
  select m.item_code,sum(greatest(m.qty,0)) expected,case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),min(m.store_item_classifications),'')) like '%general%' then 'General' else 'Medicine' end category
  from public.product_movement_history m left join public.daily_order d on d.branch=m.branch and d.run_date=m.movement_date and d.item_code=m.item_code
  where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order' group by m.item_code,d.store_item_classifications having sum(greatest(m.qty,0))>0 order by m.item_code
 loop
  if p_only_category is not null and r.category<>p_only_category then continue;end if;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||r.item_code,0));
  select * into l from mobile_picking_private.lines where branch=p_branch and movement_date=p_date and category=r.category and item_code=r.item_code for update;
  -- Never rewrite existing allocations or assume a physical return.
  if l.id is not null and not (l.offline_prefetched and l.report_date is null and l.qty=0 and l.status='reserved' and l.expected_qty=r.expected) then continue;end if;
  if l.id is null then
  insert into mobile_picking_private.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty,offline_prefetched,report_date,source_hash)
  values(p_branch,p_date,r.category,r.item_code,'00000000-0000-0000-0000-000000000000','Order reservation',r.expected,'reserved',0,true,ledger.report_date,ledger.source_hash) returning * into l;
  end if;
  if ledger.report_date is null then continue;end if;
  remaining:=r.expected;
  for pool in select * from mobile_picking_private.stock(r.item_code) where available_qty>0 order by expiry_date nulls last,batch_no loop
   exit when remaining<=0;
   insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty) values(l.id,r.item_code,pool.batch_no,pool.expiry_date,least(pool.available_qty,remaining));
   remaining:=remaining-least(pool.available_qty,remaining);
  end loop;
  update mobile_picking_private.lines set qty=r.expected-remaining,report_date=ledger.report_date,source_hash=ledger.source_hash where id=l.id;
  insert into mobile_picking_private.events(line_id,actor_id,action,after_state,note) values(l.id,'00000000-0000-0000-0000-000000000000','submit_reservation',mobile_picking_private.line_json(l.id),'Order reservation; no physical scan recorded');
 end loop;
end $$;
create function mobile_picking_private.after_submit_reserve() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.status='submitted' then perform mobile_picking_private.reserve_submitted_order(new.branch_name,new.run_date);end if;return new;
end $$;
create trigger zzzz_mobile_pick_submit_reserve after insert or update of status on public.order_submissions for each row execute function mobile_picking_private.after_submit_reserve();
revoke all on function mobile_picking_private.reserve_submitted_order(text,date,text),mobile_picking_private.after_submit_reserve() from public,anon,authenticated;
-- Preserve existing read metadata while exposing a safe monotonic handoff version.
alter function public.store_pick_monitor(date) set schema mobile_picking_private;
alter function mobile_picking_private.store_pick_monitor(date) rename to monitor_before_offline;
create function public.store_pick_monitor(p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 result:=mobile_picking_private.monitor_before_offline(p_date);
 return jsonb_set(result,'{branches}',coalesce((select jsonb_agg(jsonb_set(b,'{sections}',(select jsonb_agg(s||jsonb_build_object('offline_enabled',coalesce(c.active and c.offline_pinned,false),'offline_generation',coalesce(c.offline_generation,0))) from jsonb_array_elements(b->'sections')s left join mobile_picking_private.category_claims c on c.branch=b->>'branch' and c.movement_date=p_date and c.category=s->>'category'))) from jsonb_array_elements(result->'branches')b),'[]'::jsonb));
end $$;
revoke all on function mobile_picking_private.monitor_before_offline(date) from public,anon,authenticated;
revoke all on function public.store_pick_monitor(date) from public,anon;
grant execute on function public.store_pick_monitor(date) to authenticated;
do $directory$ declare d text;begin
 select pg_get_functiondef('public.mobile_pick_directory(date)'::regprocedure) into d;
 if position('cl.active and cl.lease_until>now()' in d)=0 then raise exception 'Unexpected directory function';end if;
 execute replace(d,'cl.active and cl.lease_until>now()','cl.active and (cl.offline_pinned or cl.lease_until>now())');
end $directory$;
