-- Finish only complete uploaded sections; preserve read-only replay after claim closure.
create or replace function public.mobile_pick_offline(p_action text,p_branch text,p_date date,p_category text,p_picker text,p_client_id uuid,p_claim_id uuid,p_request_id uuid default null,p_rows jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='60s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();c mobile_picking_private.category_claims;r record;l mobile_picking_private.lines;row jsonb;result jsonb;payload jsonb;op mobile_picking_private.operations;amount numeric;reason text;
begin
 if p_action='finish' then raise sqlstate '22023' using message='Use synchronization to finish a complete section, or Store device handoff for unfinished work.';end if;
 -- A completed upload may have ended the claim before its reply reached the device.
 -- Receipts are read-only, actor-scoped and match the exact original payload.
 payload:=jsonb_build_array('offline_sync',p_claim_id,p_action,p_rows);
 if p_action='sync' and p_request_id is not null then
  select * into op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
   if op.owner_id<>uid or op.payload<>payload then raise sqlstate 'PT409' using message='Sync request ID already used.';end if;
   return op.response;
  end if;
 end if;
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
 if p_action in ('sync','prepare') and exists(select 1 from jsonb_array_elements(public.store_pick_items(p_branch,p_date))x where x->>'category'=p_category)
 and not exists(select 1 from jsonb_array_elements(public.store_pick_items(p_branch,p_date))x where x->>'category'=p_category and not (x->>'uploaded')::boolean) then
  update mobile_picking_private.category_claims set active=false,offline_pinned=false,lease_until=clock_timestamp() where claim_id=p_claim_id;
  perform mobile_picking_private.category_status(p_branch,p_date,p_category,'completed','');
  result:=result||jsonb_build_object('completed',true);
 else result:=result||jsonb_build_object('completed',false);end if;
 if p_action in ('sync','finish') then insert into mobile_picking_private.operations values(p_request_id,uid,payload,result,clock_timestamp());end if;
 perform mobile_picking_private.refresh_monitor(p_branch,p_date);
 return result;
end $$;
