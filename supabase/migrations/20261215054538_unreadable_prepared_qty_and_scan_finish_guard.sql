-- Positive unreadable preparation remains physical stock and needs Store review.
-- Final scan completeness is checked atomically, without exposing prepared Qty.
set local lock_timeout='5s';
set local statement_timeout='30s';
CREATE OR REPLACE FUNCTION mobile_picking_private.prepare_unreadable(p_branch text, p_date date, p_category text, p_picker text, p_item text, p_qty numeric, p_revision bigint, p_request_id uuid, p_barcode text, p_returned boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=mobile_picking_private.assert_picker();v_line mobile_picking_private.lines;
  v_op mobile_picking_private.operations;v_payload jsonb;v_before jsonb;v_response jsonb;
  v_expected numeric;v_class text;v_delta numeric;v_remaining numeric;v_take numeric;
  v_date date;v_hash text;v_pool record;
begin
  p_picker:=btrim(p_picker);
  if p_branch is null or p_date is null or p_category is null or p_category not in ('Medicine','General')
    or p_item is null or nullif(p_picker,'') is null or length(p_picker)>120
    or p_revision is null or p_request_id is null or p_qty is null or p_qty<=0
    or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) then
    raise sqlstate '22023' using message='Enter a valid positive total picked Qty.';
  end if;
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array('barcode_unreadable_qty',p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_barcode,p_returned);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then raise sqlstate 'PT409' using message='Request ID already used.';end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines where branch=p_branch and movement_date=p_date
    and category=p_category and item_code=p_item for update;
  if v_line.id is null or v_line.revision<>p_revision or v_line.owner_id<>v_uid or v_line.picker_name<>p_picker then
    raise sqlstate 'PT409' using message='Picking changed. Scan the item again before editing.';
  end if;
  if v_line.status in ('submitted','reconciled') then
    perform public.store_pick_correct(v_line.id,v_line.revision,p_qty,'barcode_unreadable',false,gen_random_uuid(),
      'Prepared quantity recorded with unreadable barcode by '||p_picker);
    v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
    insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
    return v_response;
  end if;
  if v_line.status not in ('reserved','confirmed') then
    raise sqlstate 'PT409' using message='Only a prepared item that has not been uploaded can be edited.';
  end if;
  -- Keep order authority and barcode checks identical to the allocator.
  perform 1 from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date
    and m.item_code=p_item and m.movement_type='daily_order' for share;
  select sum(greatest(m.qty,0)) into v_expected from public.product_movement_history m
    where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order';
  select d.store_item_classifications into v_class from public.daily_order d
    where d.branch=p_branch and d.run_date=p_date and d.item_code=p_item limit 1;
  if v_class is null then
    select m.store_item_classifications into v_class from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order' limit 1;
  end if;
  if v_expected is distinct from v_line.expected_qty or p_qty>v_expected or
    (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>p_category then
    raise sqlstate 'PT409' using message='Order Qty or category changed. Reload before editing.';
  end if;
  if (select coalesce(sum(qty),0) from mobile_picking_private.allocations where line_id=v_line.id)<>v_line.qty then
    raise sqlstate 'PT409' using message='Reserved batches need Inventory review.';
  end if;
  v_before:=mobile_picking_private.line_json(v_line.id);
  v_delta:=p_qty-v_line.qty;
  if v_delta>0 then
    select s.report_date,s.source_hash into v_date,v_hash from mobile_picking_private.require_cycle_ledger() s;
    v_remaining:=mobile_picking_private.reuse_mobile_batches(v_line.id,p_item,v_delta);
    for v_pool in select * from mobile_picking_private.stock(p_item)
      where available_qty>0 order by expiry_date nulls last,batch_no loop
      exit when v_remaining<=0;
      v_take:=least(v_pool.available_qty,v_remaining);
      insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
        values(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_take)
      on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then
      -- Raise after tentative inserts: the whole request rolls back on shortage.
      raise sqlstate 'PT409' using message='Not enough unreserved batch Qty for this total. The previous Qty is unchanged.';
    end if;
  elsif v_delta<0 then
    -- Reductions remain committed to this branch.
    v_remaining:=p_qty;
    for v_pool in select * from mobile_picking_private.allocations where line_id=v_line.id
      order by expiry_date nulls last,batch_no loop
      v_take:=least(v_pool.qty,v_remaining);
      perform mobile_picking_private.hold_mobile_batch(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_pool.qty-v_take);
      if v_take>0 then
        update mobile_picking_private.allocations set qty=v_take where line_id=v_line.id and batch_no=v_pool.batch_no;
      else
        delete from mobile_picking_private.allocations where line_id=v_line.id and batch_no=v_pool.batch_no;
      end if;
      v_remaining:=v_remaining-v_take;
    end loop;
  end if;
  if v_delta<>0 or not v_line.barcode_unreadable or v_line.status<>'confirmed' then
    update mobile_picking_private.lines set qty=p_qty,scanned_barcode='',status='confirmed',not_found=false,barcode_unreadable=true,revision=revision+1,updated_at=now(),
      report_date=coalesce(v_date,report_date),source_hash=coalesce(v_hash,source_hash) where id=v_line.id;
    insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
      values(v_line.id,v_uid,'barcode_unreadable_qty',v_before,mobile_picking_private.line_json(v_line.id),
        'Prepared with unreadable barcode; quantity retained for Store review. '||case when v_delta<0 then 'Difference retained for the same branch' else 'Batch quantity reserved atomically' end);
  end if;
  v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $function$;

revoke all on function mobile_picking_private.prepare_unreadable(text,date,text,text,text,numeric,bigint,uuid,text,boolean) from public,anon,authenticated;

do $patch$ declare sig text;old text;replacement text;d text;begin
 for sig,old,replacement in select * from (values
('mobile_picking_private.batch_before_category(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)',$old$  if p_action in ('not_found','barcode_unreadable') then$old$,$new$  if p_action='barcode_unreadable' and p_qty is not null then
    return mobile_picking_private.prepare_unreadable(p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_request_id,p_barcode,p_returned);
  end if;
  if p_action in ('not_found','barcode_unreadable') then$new$),
('mobile_picking_private.amend_pick(text,date,text,text,text,numeric,bigint,uuid,text,boolean)',$old$  if v_line.status<>'confirmed' or v_line.qty<=0 or v_line.not_found or v_line.barcode_unreadable then$old$,$new$  if v_line.status<>'confirmed' or v_line.qty<=0 or v_line.not_found then$new$),
('mobile_picking_private.amend_pick(text,date,text,text,text,numeric,bigint,uuid,text,boolean)',$old$  if v_delta<>0 then
    update mobile_picking_private.lines set qty=p_qty,scanned_barcode=p_barcode,revision=revision+1,updated_at=now(),$old$,$new$  if v_delta<>0 or v_line.barcode_unreadable then
    update mobile_picking_private.lines set qty=p_qty,scanned_barcode=p_barcode,not_found=false,barcode_unreadable=false,revision=revision+1,updated_at=now(),$new$),
('mobile_picking_private.scan_action(text,text,date,text,text,text,numeric,bigint,uuid,text)',$old$    if v_line.status='confirmed' and (v_line.not_found or v_line.barcode_unreadable) then$old$,$new$    if v_line.status='confirmed' and v_line.qty=0 and (v_line.not_found or v_line.barcode_unreadable) then$new$),
('mobile_picking_private.batch_action_base(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)',$old$status=case when not_found or barcode_unreadable then 'reconciled' else 'submitted' end$old$,$new$status=case when qty=0 and (not_found or barcode_unreadable) then 'reconciled' else 'submitted' end$new$),
('public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)',$old$(p_qty>0)<>(p_outcome='prepared')$old$,$new$(p_qty=0 and p_outcome='prepared') or (p_qty>0 and p_outcome='not_found')$new$),
('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)',$old$reason not in ('prepared','not_found','barcode_unreadable') or (amount>0)<>(reason='prepared')$old$,$new$reason is null or reason not in ('prepared','not_found','barcode_unreadable') or (amount=0 and reason='prepared') or (amount>0 and reason='not_found')$new$),
('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)',$old$if amount>0 then perform mobile_picking_private.assert_barcode$old$,$new$if amount>0 and reason='prepared' then perform mobile_picking_private.assert_barcode$new$),
('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)',$old$case when l.status='confirmed' then 'amend_pick' else 'confirm_pick' end$old$,$new$case when reason='barcode_unreadable' then 'barcode_unreadable' when l.status='confirmed' then 'amend_pick' else 'confirm_pick' end$new$),
('mobile_picking_private.verify_before_scanner_role(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)',$old$has_diff boolean;count_limits jsonb;$old$,$new$has_diff boolean;count_limits jsonb;unscanned jsonb;$new$),
('mobile_picking_private.verify_before_scanner_role(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)',$old$  snap:=mobile_picking_private.verification_snapshot(p_branch,p_date,p_category);
  has_diff:=$old$,$new$  snap:=mobile_picking_private.verification_snapshot(p_branch,p_date,p_category);
  select coalesce(jsonb_agg(jsonb_build_object('item_code',x->>'item_code','name',x->>'description') order by x->>'description',x->>'item_code'),'[]'::jsonb)
    into unscanned from jsonb_array_elements(snap->'items') x
    where (x->>'qty')::numeric>0 and not coalesce((x->>'not_found')::boolean,false)
      and not coalesce((x->>'barcode_unreadable')::boolean,false)
      and not exists(select 1 from jsonb_array_elements(p_counts) c where c->>'item_code'=x->>'item_code');
  if jsonb_array_length(unscanned)>0 then
    raise sqlstate 'PT425' using message='Prepared products have not been scanned. Please check and scan them before finishing.',
      detail=jsonb_build_object('reason','unscanned_prepared','items',unscanned)::text;
  end if;
  has_diff:=$new$)
 ) changes(sig,old,replacement) loop
  d:=regexp_replace(replace(pg_get_functiondef(sig::regprocedure),E'\r\n',E'\n'),E'\n[ \t]*\n+',E'\n','g');
  if length(d)-length(replace(d,old,''))<>length(old) then raise exception 'Unexpected preparation/scan layout: % / %',sig,old;end if;
  execute replace(d,old,replacement);
 end loop;
end $patch$;
notify pgrst,'reload schema';
