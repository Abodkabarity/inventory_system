-- Scan first; single-call allocation/confirmation and a distinct unreadable outcome.
alter table mobile_picking_private.lines add column barcode_unreadable boolean not null default false,
  add constraint mobile_pick_issue_exclusive check (not (not_found and barcode_unreadable));
alter table public.mobile_order_pick_results add column barcode_unreadable boolean not null default false,
  add constraint mobile_pick_result_issue_exclusive check (not (not_found and barcode_unreadable));

create or replace function mobile_picking_private.track_completion() returns trigger
language plpgsql set search_path='' as $$
begin
  if new.status in ('reserved','released') then
    new.handled_at:=null; new.not_found:=false; new.barcode_unreadable:=false;
  elsif new.status='confirmed' then
    if tg_op='INSERT' then new.handled_at:=clock_timestamp();
    elsif old.status<>'confirmed' or old.qty<>new.qty or old.not_found<>new.not_found
      or old.barcode_unreadable<>new.barcode_unreadable then new.handled_at:=clock_timestamp(); end if;
  end if;
  return new;
end $$;

create or replace function mobile_picking_private.line_json(p_id uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('id',l.id,'item_code',l.item_code,'revision',l.revision,
    'status',l.status,'qty',l.qty,'expected_qty',l.expected_qty,'not_found',l.not_found,
    'barcode_unreadable',l.barcode_unreadable,'handled_at',l.handled_at,
    'scanned_barcode',l.scanned_barcode,'picker_name',l.picker_name,
    'allocations',coalesce((select jsonb_agg(jsonb_build_object('batch_no',a.batch_no,'qty',a.qty)
      order by a.expiry_date nulls last,a.batch_no) from mobile_picking_private.allocations a
      where a.line_id=l.id),'[]'::jsonb)) from mobile_picking_private.lines l where l.id=p_id
$$;

-- Keep FEFO, source locks, ownership and result metadata unchanged.
do $migration$
declare d text;
begin
  select pg_get_functiondef('mobile_picking_private.batch_action_base(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)'::regprocedure) into d;
  if position('item_barcode,not_found)' in d)=0 or position('not v_line.not_found,v_movement,' in d)=0
    or position('limit 1),v_line.not_found)' in d)=0 then raise exception 'Unexpected allocator; patch refused'; end if;
  d:=replace(d,'item_barcode,not_found)','item_barcode,not_found,barcode_unreadable)');
  d:=replace(d,'not v_line.not_found,v_movement,','not (v_line.not_found or v_line.barcode_unreadable),v_movement,');
  d:=replace(d,'limit 1),v_line.not_found)','limit 1),v_line.not_found,v_line.barcode_unreadable)');
  d:=replace(d,'case when not_found then','case when not_found or barcode_unreadable then');
  execute d;
end $migration$;

create function mobile_picking_private.assert_barcode(p_branch text,p_date date,p_item text,p_barcode text)
returns void language plpgsql stable set search_path='' as $$
begin
  if nullif(btrim(p_barcode),'') is null or (
    mobile_picking_private.scan_key(p_barcode)<>mobile_picking_private.scan_key(p_item)
    and not exists(select 1 from public.item_report i
      cross join lateral jsonb_array_elements_text(case when jsonb_typeof(i.all_barcode)='array'
        then i.all_barcode else jsonb_build_array(i.all_barcode) end) b(barcode)
      where i.item_code=p_item and mobile_picking_private.scan_key(p_barcode)=mobile_picking_private.scan_key(b.barcode))
    and not exists(select 1 from public.daily_order d where d.branch=p_branch and d.run_date=p_date
      and d.item_code=p_item and mobile_picking_private.scan_key(d.barcode::text)=mobile_picking_private.scan_key(p_barcode))
  ) then raise sqlstate '22023' using message='Scanned barcode does not match the product.'; end if;
end $$;

create function mobile_picking_private.mark_scan_issue(
  p_reason text,p_branch text,p_date date,p_category text,p_picker text,p_item text,
  p_revision bigint,p_request_id uuid,p_returned boolean
) returns jsonb language plpgsql set search_path='' as $$
declare
  v_uid uuid:=mobile_picking_private.assert_picker();
  v_line mobile_picking_private.lines; v_before jsonb; v_response jsonb;
  v_payload jsonb; v_op mobile_picking_private.operations;
  v_expected numeric; v_class text; v_movement bigint;
begin
  p_picker:=btrim(p_picker);
  if p_reason is null or p_reason not in ('not_found','barcode_unreadable') or p_branch is null or p_date is null or p_item is null or nullif(p_picker,'') is null
    or length(p_picker)>120 or p_category is null or p_category not in ('Medicine','General')
    or p_revision is null or p_request_id is null then
    raise sqlstate '22023' using message='Invalid scan-issue request.';
  end if;
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array(p_reason,p_branch,p_date,p_category,p_picker,p_item,p_revision,p_returned);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then
      raise sqlstate 'PT409' using message='Request ID already used for a different action.';
    end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines where branch=p_branch
    and movement_date=p_date and category=p_category and item_code=p_item for update;
  if found then
    if v_line.revision<>p_revision then
      raise sqlstate 'PT409' using message='Picking changed. Refresh before continuing.';
    end if;
    if v_line.status<>'released' and (v_line.owner_id<>v_uid or v_line.picker_name<>p_picker) then
      raise sqlstate 'PT409' using message='This order item is already held by another picker.';
    end if;
    if v_line.status in ('submitted','reconciled') then
      raise sqlstate 'PT409' using message='Uploaded picks cannot be changed to a scan issue.';
    end if;
    if exists(select 1 from mobile_picking_private.allocations where line_id=v_line.id)
      and p_returned is distinct from true then
      raise sqlstate '22023' using message='Return all reserved units before recording a scan issue.';
    end if;
    v_before:=mobile_picking_private.line_json(v_line.id);
  elsif p_revision<>0 then
    raise sqlstate 'PT409' using message='Picking changed. Refresh before continuing.';
  end if;
  perform 1 from public.product_movement_history m where m.branch=p_branch
    and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order' for share;
  select sum(greatest(m.qty,0)),min(m.id) into v_expected,v_movement
    from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date
    and m.item_code=p_item and m.movement_type='daily_order';
  select store_item_classifications into v_class from public.daily_order
    where branch=p_branch and run_date=p_date and item_code=p_item limit 1;
  if v_class is null then select store_item_classifications into v_class
    from public.product_movement_history where id=v_movement; end if;
  if coalesce(v_expected,0)<=0 or
    (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>p_category then
    raise sqlstate 'PT409' using message='Order Qty or category changed. Reload the order.';
  end if;
  if exists(select 1 from public.mobile_order_pick_results r where r.branch=p_branch
    and r.movement_date=p_date and r.item_code=p_item
    and not exists(select 1 from mobile_picking_private.lines l where l.result_id=r.id)) then
    raise sqlstate 'PT409' using message='An older app already uploaded this item. Inventory review is required.';
  end if;
  if v_line.id is null then
    insert into mobile_picking_private.lines(branch,movement_date,category,item_code,owner_id,
      picker_name,expected_qty,qty,status,not_found,barcode_unreadable)
      values(p_branch,p_date,p_category,p_item,v_uid,p_picker,v_expected,0,'confirmed',p_reason='not_found',p_reason='barcode_unreadable')
      returning * into v_line;
  else
    delete from mobile_picking_private.allocations where line_id=v_line.id;
    update mobile_picking_private.lines set expected_qty=v_expected,qty=0,status='confirmed',not_found=(p_reason='not_found'),barcode_unreadable=(p_reason='barcode_unreadable'),
      owner_id=v_uid,picker_name=p_picker,scanned_barcode=null,revision=revision+1,updated_at=now()
      where id=v_line.id;
  end if;
  v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state)
    values(v_line.id,v_uid,p_reason,v_before,mobile_picking_private.line_json(v_line.id));
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $$;


-- One network round trip per successful scan or confirmation. Nested calls use
-- the same transaction/item lock; a confirmation failure rolls back any resize.
create function mobile_picking_private.scan_action(
  p_action text,p_branch text,p_date date,p_category text,p_picker text,p_item text,
  p_qty numeric,p_revision bigint,p_request_id uuid,p_barcode text
) returns jsonb language plpgsql set search_path='' as $$
declare
  v_uid uuid:=mobile_picking_private.assert_picker(); v_line mobile_picking_private.lines;
  v_op mobile_picking_private.operations; v_payload jsonb; v_response jsonb; v_qty numeric;
begin
  p_picker:=btrim(p_picker);
  if p_action not in ('scan_reserve','confirm_pick') or p_branch is null or p_date is null
    or p_category is null or p_category not in ('Medicine','General') or p_item is null
    or nullif(p_picker,'') is null or length(p_picker)>120 or p_request_id is null or p_revision is null then
    raise sqlstate '22023' using message='Invalid scan request.';
  end if;
  perform mobile_picking_private.assert_barcode(p_branch,p_date,p_item,p_barcode);
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array(p_action,p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_barcode);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then raise sqlstate 'PT409' using message='Request ID already used.'; end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines where branch=p_branch and movement_date=p_date
    and category=p_category and item_code=p_item for update;
  if found and v_line.status<>'released' and (v_line.owner_id<>v_uid or v_line.picker_name<>p_picker) then
    raise sqlstate 'PT409' using message='This order item is already held by another picker.';
  end if;
  if p_action='scan_reserve' then
    if v_line.status='confirmed' and (v_line.not_found or v_line.barcode_unreadable) then
      perform mobile_picking_private.batch_action_base('release',p_branch,p_date,p_category,p_picker,
        p_item,null,v_line.revision,gen_random_uuid(),null,true);
      select * into v_line from mobile_picking_private.lines where id=v_line.id;
    end if;
    if v_line.id is null or v_line.status='released' then
      select sum(greatest(qty,0)) into v_qty from public.product_movement_history
        where branch=p_branch and movement_date=p_date and item_code=p_item and movement_type='daily_order';
      v_response:=mobile_picking_private.batch_action_base('reserve',p_branch,p_date,p_category,p_picker,
        p_item,v_qty,coalesce(v_line.revision,0),gen_random_uuid(),null,false);
    else
      v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
    end if;
  else
    if v_line.id is null or v_line.revision<>p_revision or v_line.status<>'reserved' then
      raise sqlstate 'PT409' using message='Reservation changed. Scan the item again to refresh.';
    end if;
    if p_qty is null or p_qty<=0 or p_qty>v_line.qty or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) then
      raise sqlstate '22023' using message='Enter a positive Qty up to the reserved Qty.';
    end if;
    if p_qty<v_line.qty then
      v_response:=mobile_picking_private.batch_action_base('resize',p_branch,p_date,p_category,p_picker,
        p_item,p_qty,v_line.revision,gen_random_uuid(),null,false);
      select * into v_line from mobile_picking_private.lines where id=v_line.id;
    end if;
    v_response:=mobile_picking_private.batch_action_base('confirm',p_branch,p_date,p_category,p_picker,
      p_item,null,v_line.revision,gen_random_uuid(),p_barcode,false);
  end if;
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $$;

create or replace function public.mobile_pick_batch(
  p_action text,p_branch text,p_date date,p_category text,p_picker text,
  p_item text default null,p_qty numeric default null,p_revision bigint default 0,
  p_request_id uuid default null,p_barcode text default null,p_returned boolean default false
) returns jsonb language plpgsql security definer set search_path=''
set statement_timeout='15s' set lock_timeout='5s' as $$
begin
  perform mobile_picking_private.assert_picker();
  if p_action in ('not_found','barcode_unreadable') then
    return mobile_picking_private.mark_scan_issue(p_action,p_branch,p_date,p_category,p_picker,p_item,p_revision,p_request_id,p_returned);
  elsif p_action in ('scan_reserve','confirm_pick') then
    return mobile_picking_private.scan_action(p_action,p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_request_id,p_barcode);
  end if;
  return mobile_picking_private.batch_action_base(p_action,p_branch,p_date,p_category,p_picker,p_item,
    p_qty,p_revision,p_request_id,p_barcode,p_returned);
end $$;

revoke all on all functions in schema mobile_picking_private from public,anon,authenticated;
revoke all on function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) from public,anon;
grant execute on function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) to authenticated;
