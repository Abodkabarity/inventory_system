-- Mobile reductions/issues retain branch budgets; uploaded changes use guarded
-- Store correction mechanics and invalidate blind verification. No stock is freed.
set local lock_timeout='5s';
set local statement_timeout='60s';

alter table mobile_picking_private.store_retained_allocations add column pinned_claim uuid,add column pinned_generation bigint;

create function mobile_picking_private.retained_for_line(p_line uuid,p_cycle date) returns boolean
language sql stable set search_path='' as $$
 select mobile_picking_private.store_retained_cycle_active(p_cycle) or exists(
  select 1 from mobile_picking_private.lines l join mobile_picking_private.category_claims c
   on c.branch=l.branch and c.movement_date=l.movement_date and c.category=l.category
  join mobile_picking_private.store_retained_allocations h on h.line_id=l.id and h.held_cycle=p_cycle
  where l.id=p_line and c.active and c.offline_pinned and h.pinned_claim=c.claim_id and h.pinned_generation=c.offline_generation)
$$;

create function mobile_picking_private.stamp_retained_pin() returns trigger language plpgsql set search_path='' as $$
begin
 select c.claim_id,c.offline_generation into new.pinned_claim,new.pinned_generation
 from mobile_picking_private.lines l join mobile_picking_private.category_claims c
  on c.branch=l.branch and c.movement_date=l.movement_date and c.category=l.category
 where l.id=new.line_id and c.active and c.offline_pinned;
 return new;
end $$;
create trigger stamp_retained_pin before insert or update of qty on mobile_picking_private.store_retained_allocations
 for each row execute function mobile_picking_private.stamp_retained_pin();

create function mobile_picking_private.pin_current_holds(p_branch text,p_date date,p_category text) returns void
language sql set search_path='' as $$
 update mobile_picking_private.store_retained_allocations h set pinned_claim=c.claim_id,pinned_generation=c.offline_generation
 from mobile_picking_private.lines l,mobile_picking_private.category_claims c
 where h.line_id=l.id and l.branch=p_branch and l.movement_date=p_date and l.category=p_category
 and c.branch=l.branch and c.movement_date=l.movement_date and c.category=l.category and c.active and c.offline_pinned
 and mobile_picking_private.store_retained_cycle_active(h.held_cycle)
$$;

create function mobile_picking_private.mobile_line_budget(p_line uuid) returns numeric
language sql stable set search_path='' as $$
 select coalesce((select sum(qty) from mobile_picking_private.allocations where line_id=p_line),0)+
 coalesce((select sum(h.qty) from mobile_picking_private.store_retained_allocations h where h.line_id=p_line
  and mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
  and(h.expiry_date is null or h.expiry_date>=(now() at time zone 'Asia/Dubai')::date)),0)
$$;

create function mobile_picking_private.hold_mobile_batch(p_line uuid,p_item text,p_batch text,p_expiry date,p_qty numeric)
returns void language plpgsql set search_path='' as $$
begin
 if p_qty>0 then
  insert into mobile_picking_private.store_retained_allocations(line_id,item_code,batch_no,expiry_date,held_cycle,qty)
   values(p_line,p_item,p_batch,p_expiry,((now() at time zone 'Asia/Dubai')+interval '3 hours')::date,p_qty)
  on conflict(line_id,batch_no,held_cycle) do update set qty=store_retained_allocations.qty+excluded.qty,updated_at=clock_timestamp();
 end if;
end $$;

create function mobile_picking_private.reuse_mobile_batches(p_line uuid,p_item text,p_qty numeric)
returns numeric language plpgsql set search_path='' as $$
declare h record;remaining numeric:=p_qty;take_qty numeric;
begin
 for h in select * from mobile_picking_private.store_retained_allocations x where x.line_id=p_line and x.item_code=p_item
  and mobile_picking_private.retained_for_line(x.line_id,x.held_cycle)
  and (x.expiry_date is null or x.expiry_date>=(now() at time zone 'Asia/Dubai')::date)
  order by x.expiry_date nulls last,x.batch_no,x.held_cycle for update loop
  exit when remaining<=0;take_qty:=least(h.qty,remaining);
  insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
   values(p_line,p_item,h.batch_no,h.expiry_date,take_qty)
   on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
  if take_qty=h.qty then delete from mobile_picking_private.store_retained_allocations where line_id=p_line and batch_no=h.batch_no and held_cycle=h.held_cycle;
  else update mobile_picking_private.store_retained_allocations set qty=qty-take_qty,updated_at=clock_timestamp()
   where line_id=p_line and batch_no=h.batch_no and held_cycle=h.held_cycle;end if;
  remaining:=remaining-take_qty;
 end loop;
 return remaining;
end $$;

-- Extend existing stock/Store hold checks to protect a still-downloaded device
-- at a work-cycle boundary; unrelated unpinned holds keep their original policy.
do $protect$ declare d text;begin
 d:=pg_get_functiondef('mobile_picking_private.stock(text)'::regprocedure);
 if position('store_retained_cycle_active(h.held_cycle)' in d)=0 then raise exception 'Unexpected stock hold guard';end if;
 execute replace(d,'mobile_picking_private.store_retained_cycle_active(h.held_cycle)','mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)');
 d:=pg_get_functiondef('public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'::regprocedure);
 if position('store_retained_cycle_active(h.held_cycle)' in d)=0 then raise exception 'Unexpected Store hold guard';end if;
 execute replace(d,'mobile_picking_private.store_retained_cycle_active(h.held_cycle)','mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)');
end $protect$;

do $mobile$ declare d text;old text;begin
 d:=replace(pg_get_functiondef('mobile_picking_private.batch_action_base(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)'::regprocedure),E'\r\n',E'\n');
 old:='v_take := least(v_pool.qty,v_remaining);';
 if position(old in d)=0 then raise exception 'Unexpected resize allocation';end if;
 d:=replace(d,old,old||E'\n        perform mobile_picking_private.hold_mobile_batch(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_pool.qty-v_take);');
 old:='for v_pool in select * from mobile_picking_private.stock(p_item)';
 if position(old in d)=0 then raise exception 'Unexpected base allocator';end if;
 d:=replace(d,old,'v_remaining:=mobile_picking_private.reuse_mobile_batches(v_line.id,p_item,v_remaining);'||E'\n      '||old);
 execute d;
 d:=replace(pg_get_functiondef('mobile_picking_private.amend_pick(text,date,text,text,text,numeric,bigint,uuid,text,boolean)'::regprocedure),E'\r\n',E'\n');
 old:=$guard$if p_returned is distinct from true then
      raise sqlstate '22023' using message='Confirm the removed units are back on the shelf before reducing Qty.';
    end if;$guard$;
 if position(old in d)=0 then raise exception 'Unexpected mobile amendment guard';end if;
 d:=replace(d,old,'-- Reductions remain committed to this branch.');
 old:='v_take:=least(v_pool.qty,v_remaining);';
 if position(old in d)=0 then raise exception 'Unexpected amendment trim';end if;
 d:=replace(d,old,old||E'\n      perform mobile_picking_private.hold_mobile_batch(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_pool.qty-v_take);');
 old:='v_remaining:=v_delta;';
 if position(old in d)=0 then raise exception 'Unexpected amendment increase';end if;
 d:=replace(d,old,'v_remaining:=mobile_picking_private.reuse_mobile_batches(v_line.id,p_item,v_delta);');
 d:=replace(d,'Removed units explicitly returned','Difference retained for the same branch');execute d;
 d:=replace(pg_get_functiondef('mobile_picking_private.mark_scan_issue(text,text,date,text,text,text,bigint,uuid,boolean)'::regprocedure),E'\r\n',E'\n');
 old:=$guard$if exists(select 1 from mobile_picking_private.allocations where line_id=v_line.id)
      and p_returned is distinct from true then
      raise sqlstate '22023' using message='Return all reserved units before recording a scan issue.';
    end if;$guard$;
 if position(old in d)=0 then raise exception 'Unexpected scan issue guard';end if;
 d:=replace(d,old,'-- Keep the unused reservation instead of returning it to the pool.');
 old:='delete from mobile_picking_private.allocations where line_id=v_line.id;';
 if position(old in d)=0 then raise exception 'Unexpected scan issue allocator';end if;
 d:=replace(d,old,E'perform mobile_picking_private.hold_mobile_batch(a.line_id,a.item_code,a.batch_no,a.expiry_date,a.qty)\n      from mobile_picking_private.allocations a where a.line_id=v_line.id;\n    '||old);execute d;
end $mobile$;

create function mobile_picking_private.offline_update_payload(p_branch text,p_date date,p_category text) returns jsonb
language sql stable set search_path='' as $$
 with lines as(select * from mobile_picking_private.lines where branch=p_branch and movement_date=p_date and category=p_category),
 commitments as(
  select a.line_id,a.batch_no,a.expiry_date,a.qty from mobile_picking_private.allocations a join lines l on l.id=a.line_id
  union all select h.line_id,h.batch_no,h.expiry_date,h.qty from mobile_picking_private.store_retained_allocations h join lines l on l.id=h.line_id
   where mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
    and(h.expiry_date is null or h.expiry_date>=(now() at time zone 'Asia/Dubai')::date)
 ),batches as(select line_id,batch_no,min(expiry_date) expiry_date,sum(qty) qty from commitments group by line_id,batch_no),
 budgets as(select l.item_code,coalesce(sum(a.qty),0) qty,
  coalesce(jsonb_agg(jsonb_build_object('batch_no',a.batch_no,'qty',a.qty) order by a.expiry_date nulls last,a.batch_no) filter(where a.batch_no is not null),'[]') allocations
  from lines l left join batches a on a.line_id=l.id group by l.item_code)
 select jsonb_build_object('lines',coalesce((select jsonb_agg(mobile_picking_private.line_json(l.id) order by l.item_code) from lines l),'[]'),
  'budgets',coalesce((select jsonb_object_agg(item_code,jsonb_build_object('qty',qty,'allocations',allocations)) from budgets),'{}'))
$$;

create function mobile_picking_private.reopen_mobile_updates(p_branch text,p_date date,p_category text,p_picker text,
 p_client uuid,p_claim uuid,p_request uuid,p_rows jsonb) returns jsonb language plpgsql set search_path='' as $$
declare uid uuid:=mobile_picking_private.assert_picker();c mobile_picking_private.category_claims;op mobile_picking_private.operations;
 payload jsonb;result jsonb;r jsonb;
begin
 if p_request is null or p_rows is null or jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)<>1 then raise sqlstate '22023' using message='Invalid update opening request.';end if;
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 select * into c from mobile_picking_private.category_claims where branch=p_branch and movement_date=p_date and category=p_category for update;
 if c.claim_id is distinct from p_claim or c.owner_id is distinct from uid or c.client_id is distinct from p_client or c.picker_name is distinct from btrim(p_picker) then
  raise sqlstate 'PT409' using message='Section ownership changed. Preserve this device work for Store review.';end if;
 payload:=jsonb_build_array('mobile_reopen_updates',p_branch,p_date,p_category,p_picker,p_client,p_claim,p_rows);
 select * into op from mobile_picking_private.operations where request_id=p_request;
 if found then
  if op.owner_id<>uid or op.payload<>payload then raise sqlstate 'PT409' using message='Update opening request ID already used.';end if;
  return op.response;
 end if;
 if exists(select 1 from mobile_picking_private.verifications v where v.branch=p_branch and v.movement_date=p_date and v.category=p_category and v.phase='working') then
  raise sqlstate 'PT409' using message='Verification scanning is in progress. Ask Store to arrange the update.';end if;
 r:=p_rows->0;
 if not exists(select 1 from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date and l.category=p_category
  and l.item_code=r->>'item_code' and l.revision=(r->>'revision')::bigint and l.owner_id=uid and l.picker_name=btrim(p_picker)
  and(l.status='submitted' or(l.status='reconciled' and l.qty=0))) then
  raise sqlstate 'PT409' using message='Uploaded item changed or its Transfer was settled. Refresh before editing.';end if;
 if not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name where s.branch_name=p_branch and s.run_date=p_date and s.status='submitted' and b.is_active) then
  raise sqlstate '42501' using message='Submitted order is unavailable.';end if;
 update mobile_picking_private.category_claims set active=true,offline_pinned=true,
  offline_generation=offline_generation+case when offline_pinned then 0 else 1 end,lease_until=clock_timestamp()+interval '120 seconds' where claim_id=p_claim;
 perform mobile_picking_private.pin_current_holds(p_branch,p_date,p_category);
 update mobile_picking_private.verifications set phase='stale',review='pending',approved_hash=null,claim_id=null,revision=revision+1
  where branch=p_branch and movement_date=p_date and category=p_category and phase<>'stale';
 perform mobile_picking_private.category_status(p_branch,p_date,p_category,'in_process',p_picker);
 result:=mobile_picking_private.offline_update_payload(p_branch,p_date,p_category)||jsonb_build_object('completed',false);
 insert into mobile_picking_private.operations values(p_request,uid,payload,result,clock_timestamp());return result;
end $$;

do $offline$ declare d text;old text;begin
 d:=pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure);
 old:='if p_action=''finish'' then';
 if position(old in d)=0 then raise exception 'Unexpected offline dispatcher';end if;
 d:=replace(d,old,'if p_action=''edit_prepare'' then return mobile_picking_private.reopen_mobile_updates(p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id,p_request_id,p_rows);end if;'||E'\n '||old);
 old:='or l.status in (''submitted'',''reconciled'') then';
 if position(old in d)=0 then raise exception 'Unexpected uploaded synchronization guard';end if;
 d:=replace(d,old,'or l.owner_id<>uid or l.picker_name<>btrim(p_picker) or (l.status=''reconciled'' and l.qty>0) then');
 old:='amount>l.qty';
 if position(old in d)=0 then raise exception 'Unexpected offline budget';end if;
 d:=replace(d,old,'amount>greatest(l.qty,mobile_picking_private.mobile_line_budget(l.id))');
 old:='update mobile_picking_private.lines set offline_prefetched=false where id=l.id;';
 if position(old in d)=0 then raise exception 'Unexpected offline write path';end if;
 d:=replace(d,old,$update$
   if l.status in ('submitted','reconciled') then
    if amount>0 then perform mobile_picking_private.assert_barcode(p_branch,p_date,l.item_code,row->>'barcode');end if;
    perform public.store_pick_correct(l.id,l.revision,amount,reason,false,gen_random_uuid(),'Mobile preparation update by '||p_picker);
    continue;
   end if;
   update mobile_picking_private.lines set offline_prefetched=false where id=l.id;
 $update$);
 old:=$result$jsonb_build_object('lines',coalesce((select jsonb_agg(mobile_picking_private.line_json(z.id) order by z.item_code) from mobile_picking_private.lines z where z.branch=p_branch and z.movement_date=p_date and z.category=p_category),'[]'::jsonb))$result$;
 if position(old in d)=0 then raise exception 'Unexpected offline payload';end if;
 d:=replace(d,old,'mobile_picking_private.offline_update_payload(p_branch,p_date,p_category)');
 old:='result:=mobile_picking_private.offline_update_payload(p_branch,p_date,p_category);';
 if position(old in d)=0 then raise exception 'Unexpected offline result assignment';end if;
 d:=replace(d,old,'perform mobile_picking_private.pin_current_holds(p_branch,p_date,p_category);'||E'\n '||old);execute d;
 -- A reopened preparer and a verifier may never work the same section at once.
 d:=pg_get_functiondef('public.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)'::regprocedure);
 old:='if p_action=''claim'' then';
 if position(old in d)=0 then raise exception 'Unexpected verification claim dispatcher';end if;
 d:=replace(d,old,old||$guard$
  if exists(select 1 from mobile_picking_private.category_claims c where c.branch=p_branch and c.movement_date=p_date and c.category=p_category and c.active and c.offline_pinned) then
   raise sqlstate 'PT409' using message='Preparation updates are in progress. Wait for the upload.';end if;
 $guard$);execute d;
end $offline$;
revoke all on function mobile_picking_private.retained_for_line(uuid,date),mobile_picking_private.hold_mobile_batch(uuid,text,text,date,numeric),
 mobile_picking_private.reuse_mobile_batches(uuid,text,numeric),mobile_picking_private.offline_update_payload(text,date,text),
 mobile_picking_private.reopen_mobile_updates(text,date,text,text,uuid,uuid,uuid,jsonb),
 mobile_picking_private.stamp_retained_pin(),mobile_picking_private.pin_current_holds(text,date,text),mobile_picking_private.mobile_line_budget(uuid)
 from public,anon,authenticated;
