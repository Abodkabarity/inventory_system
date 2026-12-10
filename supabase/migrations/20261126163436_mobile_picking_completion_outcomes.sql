-- Completion order and an explicit, durable zero-Qty/not-found outcome.
alter table mobile_picking_private.lines
  add column not_found boolean not null default false,
  add column handled_at timestamptz;
alter table public.mobile_order_pick_results
  add column not_found boolean not null default false;
update mobile_picking_private.lines set handled_at=updated_at
  where status in ('confirmed','submitted','reconciled');

create function mobile_picking_private.track_completion() returns trigger
language plpgsql set search_path='' as $$
begin
  if new.status in ('reserved','released') then
    new.handled_at := null;
    new.not_found := false;
  elsif new.status='confirmed' then
    if tg_op='INSERT' then new.handled_at:=clock_timestamp();
    elsif old.status<>'confirmed' or old.qty<>new.qty or old.not_found<>new.not_found then
      new.handled_at:=clock_timestamp();
    end if;
  end if;
  return new;
end $$;
create trigger mobile_pick_track_completion before insert or update
  on mobile_picking_private.lines for each row execute function mobile_picking_private.track_completion();

create or replace function mobile_picking_private.line_json(p_id uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('id',l.id,'item_code',l.item_code,'revision',l.revision,
    'status',l.status,'qty',l.qty,'expected_qty',l.expected_qty,
    'not_found',l.not_found,'handled_at',l.handled_at,
    'scanned_barcode',l.scanned_barcode,'picker_name',l.picker_name,
    'allocations',coalesce((select jsonb_agg(jsonb_build_object(
      'batch_no',a.batch_no,'qty',a.qty) order by a.expiry_date nulls last,a.batch_no)
      from mobile_picking_private.allocations a where a.line_id=l.id),'[]'::jsonb))
  from mobile_picking_private.lines l where l.id=p_id
$$;

-- Preserve the reviewed reservation/locking implementation behind a private
-- dispatcher. The upload additions only retain the explicit zero-Qty outcome.
do $migration$
declare v_definition text; v_updated text;
begin
  select pg_get_functiondef('public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)'::regprocedure)
    into v_definition;
  if position('product_movement_id,source_id,item_barcode)' in v_definition)=0
    or position('v_line.scanned_barcode,true,v_movement,' in v_definition)=0
    or position('and d.run_date=p_date and d.item_code=p_item limit 1))' in v_definition)=0
    or position($needle$status='submitted',result_id=v_result$needle$ in v_definition)=0 then
    raise exception 'Unexpected mobile picking definition; outcome patch refused';
  end if;
  v_updated:=replace(v_definition,'product_movement_id,source_id,item_barcode)',
    'product_movement_id,source_id,item_barcode,not_found)');
  v_updated:=replace(v_updated,'v_line.scanned_barcode,true,v_movement,',
    'v_line.scanned_barcode,not v_line.not_found,v_movement,');
  v_updated:=replace(v_updated,'and d.run_date=p_date and d.item_code=p_item limit 1))',
    'and d.run_date=p_date and d.item_code=p_item limit 1),v_line.not_found)');
  v_updated:=replace(v_updated,$needle$status='submitted',result_id=v_result$needle$,
    $replacement$status=case when not_found then 'reconciled' else 'submitted' end,result_id=v_result$replacement$);
  execute v_updated;
end $migration$;
alter function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)
  set schema mobile_picking_private;
alter function mobile_picking_private.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)
  rename to batch_action_base;

create function mobile_picking_private.mark_not_found(
  p_branch text,p_date date,p_category text,p_picker text,p_item text,
  p_revision bigint,p_request_id uuid,p_returned boolean
) returns jsonb language plpgsql set search_path='' as $$
declare
  v_uid uuid:=mobile_picking_private.assert_picker();
  v_line mobile_picking_private.lines; v_before jsonb; v_response jsonb;
  v_payload jsonb; v_op mobile_picking_private.operations;
  v_expected numeric; v_class text; v_movement bigint;
begin
  p_picker:=btrim(p_picker);
  if p_branch is null or p_date is null or p_item is null or nullif(p_picker,'') is null
    or length(p_picker)>120 or p_category is null or p_category not in ('Medicine','General')
    or p_revision is null or p_request_id is null then
    raise sqlstate '22023' using message='Invalid not-found request.';
  end if;
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array('not_found',p_branch,p_date,p_category,p_picker,p_item,p_revision,p_returned);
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
      raise sqlstate 'PT409' using message='Uploaded picks cannot be changed to not found.';
    end if;
    if exists(select 1 from mobile_picking_private.allocations where line_id=v_line.id)
      and p_returned is distinct from true then
      raise sqlstate '22023' using message='Return all reserved units before marking this item not found.';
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
      picker_name,expected_qty,qty,status,not_found)
      values(p_branch,p_date,p_category,p_item,v_uid,p_picker,v_expected,0,'confirmed',true)
      returning * into v_line;
  else
    delete from mobile_picking_private.allocations where line_id=v_line.id;
    update mobile_picking_private.lines set expected_qty=v_expected,qty=0,status='confirmed',not_found=true,
      owner_id=v_uid,picker_name=p_picker,scanned_barcode=null,revision=revision+1,updated_at=now()
      where id=v_line.id;
  end if;
  v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state)
    values(v_line.id,v_uid,'not_found',v_before,mobile_picking_private.line_json(v_line.id));
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $$;

create function public.mobile_pick_batch(
  p_action text,p_branch text,p_date date,p_category text,p_picker text,
  p_item text default null,p_qty numeric default null,p_revision bigint default 0,
  p_request_id uuid default null,p_barcode text default null,p_returned boolean default false
) returns jsonb language plpgsql security definer set search_path=''
set statement_timeout='15s' set lock_timeout='5s' as $$
begin
  perform mobile_picking_private.assert_picker();
  if p_action='not_found' then
    return mobile_picking_private.mark_not_found(p_branch,p_date,p_category,p_picker,p_item,
      p_revision,p_request_id,p_returned);
  end if;
  return mobile_picking_private.batch_action_base(p_action,p_branch,p_date,p_category,p_picker,
    p_item,p_qty,p_revision,p_request_id,p_barcode,p_returned);
end $$;

revoke all on all functions in schema mobile_picking_private from public,anon,authenticated;
revoke all on function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)
  from public,anon;
grant execute on function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)
  to authenticated;
comment on function public.mobile_pick_batch is 'Atomic FEFO picking with explicit not-found results and durable completion ordering.';
