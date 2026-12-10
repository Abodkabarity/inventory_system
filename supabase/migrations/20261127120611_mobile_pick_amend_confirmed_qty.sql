-- Amend an unuploaded positive completion without releasing its physical stock.
-- The existing claimed public entry remains the only authenticated access path.
create function mobile_picking_private.amend_pick(
  p_branch text,p_date date,p_category text,p_picker text,p_item text,p_qty numeric,
  p_revision bigint,p_request_id uuid,p_barcode text,p_returned boolean
) returns jsonb language plpgsql set search_path='' as $$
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
  perform mobile_picking_private.assert_barcode(p_branch,p_date,p_item,p_barcode);
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array('amend_pick',p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_barcode,p_returned);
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
  if v_line.status<>'confirmed' or v_line.qty<=0 or v_line.not_found or v_line.barcode_unreadable then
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
    select max(report_date) into v_date from public.stk_ledger_batch;
    if v_date is distinct from (now() at time zone 'Asia/Dubai')::date then
      raise sqlstate 'PT409' using message='Refresh the STORE batch ledger for today before reserving extra Qty.';
    end if;
    select min(source_file_sha256) into v_hash from public.stk_ledger_batch where report_date=v_date;
    v_remaining:=v_delta;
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
    if p_returned is distinct from true then
      raise sqlstate '22023' using message='Confirm the removed units are back on the shelf before reducing Qty.';
    end if;
    v_remaining:=p_qty;
    for v_pool in select * from mobile_picking_private.allocations where line_id=v_line.id
      order by expiry_date nulls last,batch_no loop
      v_take:=least(v_pool.qty,v_remaining);
      if v_take>0 then
        update mobile_picking_private.allocations set qty=v_take where line_id=v_line.id and batch_no=v_pool.batch_no;
      else
        delete from mobile_picking_private.allocations where line_id=v_line.id and batch_no=v_pool.batch_no;
      end if;
      v_remaining:=v_remaining-v_take;
    end loop;
  end if;
  if v_delta<>0 then
    update mobile_picking_private.lines set qty=p_qty,scanned_barcode=p_barcode,revision=revision+1,updated_at=now(),
      report_date=coalesce(v_date,report_date),source_hash=coalesce(v_hash,source_hash) where id=v_line.id;
    insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
      values(v_line.id,v_uid,'amend_pick',v_before,mobile_picking_private.line_json(v_line.id),
        case when v_delta<0 then 'Removed units explicitly returned' else 'Additional Qty reserved atomically' end);
  end if;
  v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $$;

-- Preserve the current category/owner guard and all original action dispatch.
do $dispatch$
declare d text;needle text:='  return mobile_picking_private.batch_action_base(p_action,';
begin
  select pg_get_functiondef('mobile_picking_private.batch_before_category(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)'::regprocedure) into d;
  if position(needle in d)=0 then raise exception 'Unexpected picking dispatcher';end if;
  execute replace(d,needle,
    E'  if p_action=''amend_pick'' then\n    return mobile_picking_private.amend_pick(p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_request_id,p_barcode,p_returned);\n  end if;\n'||needle);
end $dispatch$;
revoke all on function mobile_picking_private.amend_pick(text,date,text,text,text,numeric,bigint,uuid,text,boolean)
  from public,anon,authenticated;
