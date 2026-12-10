-- Durable APG/STORE FEFO reservations. Never update the imported ledger.
-- No time-based expiry: a picker may already have removed the physical stock.
create schema mobile_picking_private;
revoke all on schema mobile_picking_private from public, anon, authenticated;

create table mobile_picking_private.lines (
  id uuid primary key default gen_random_uuid(),
  branch text not null, movement_date date not null,
  category text not null check (category in ('Medicine','General')),
  item_code text not null, owner_id uuid not null,
  picker_name text not null check (btrim(picker_name) <> ''),
  expected_qty numeric not null check (expected_qty > 0),
  qty numeric not null default 0 check (qty >= 0 and qty <= expected_qty),
  status text not null check (status in ('reserved','confirmed','submitted','released','reconciled')),
  revision bigint not null default 1,
  scanned_barcode text, report_date date, source_hash text,
  result_id uuid references public.mobile_order_pick_results(id),
  updated_at timestamptz not null default now(),
  unique(branch,movement_date,category,item_code)
);
create table mobile_picking_private.allocations (
  line_id uuid not null references mobile_picking_private.lines(id),
  item_code text not null, batch_no text not null,
  expiry_date date, qty numeric not null check (qty > 0),
  primary key(line_id,batch_no)
);
create index mobile_pick_allocations_item_batch on mobile_picking_private.allocations(item_code,batch_no);
create table mobile_picking_private.operations (
  request_id uuid primary key, owner_id uuid not null,
  payload jsonb not null, response jsonb not null,
  created_at timestamptz not null default now()
);
create table mobile_picking_private.events (
  id bigint generated always as identity primary key,
  line_id uuid not null references mobile_picking_private.lines(id),
  actor_id uuid not null, action text not null,
  before_state jsonb, after_state jsonb, note text,
  created_at timestamptz not null default now()
);
alter table mobile_picking_private.lines enable row level security;
alter table mobile_picking_private.allocations enable row level security;
alter table mobile_picking_private.operations enable row level security;
alter table mobile_picking_private.events enable row level security;
revoke all on all tables in schema mobile_picking_private from public, anon, authenticated;
revoke all on all sequences in schema mobile_picking_private from public, anon, authenticated;

create function mobile_picking_private.assert_picker() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null or not exists (
    select 1 from public.app_users u where u.user_id=v_uid
    and u.is_active is true and lower(btrim(u.role)) in ('inventory','store')
  ) then raise sqlstate '42501' using message='Active Inventory or Store access required.'; end if;
  return v_uid;
end $$;

create function mobile_picking_private.line_json(p_id uuid) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('id',l.id,'item_code',l.item_code,'revision',l.revision,
    'status',l.status,'qty',l.qty,'expected_qty',l.expected_qty,
    'scanned_barcode',l.scanned_barcode,'picker_name',l.picker_name,
    'allocations',coalesce((select jsonb_agg(jsonb_build_object(
      'batch_no',a.batch_no,'qty',a.qty) order by a.expiry_date nulls last,a.batch_no)
      from mobile_picking_private.allocations a where a.line_id=l.id),'[]'::jsonb))
  from mobile_picking_private.lines l where l.id=p_id
$$;

create function mobile_picking_private.scan_key(p_value text) returns text
language sql immutable set search_path = '' as $$
  select lower(regexp_replace(regexp_replace(btrim(p_value),'\.0$',''),'\s','','g'))
$$;

-- Aggregate every source row (including negative quantities), never sum only
-- the positive rows. Blank batch numbers form a reservable, blank-labelled pool.
-- Existing commitments survive report refreshes/dates until explicitly settled.
create function mobile_picking_private.stock(p_item text)
returns table(batch_no text, expiry_date date, available_qty numeric)
language sql stable set search_path = '' as $$
  with latest as (
    select max(s.report_date) d from public.stk_ledger_batch s
    where s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE'
  ), pools as (
    select coalesce(btrim(s.batch_no),'') batch_no, min(s.expiry_date) expiry_date,
      sum(s.actual_qty) actual_qty
    from public.stk_ledger_batch s,latest
    where s.report_date=latest.d and s.company='APG' and s.report_branch_id=68
      and s.branch_name='STORE' and s.item_code=p_item
    group by coalesce(btrim(s.batch_no),'')
  ), held as (
    select a.batch_no,sum(a.qty) qty from mobile_picking_private.allocations a
    join mobile_picking_private.lines l on l.id=a.line_id
    where a.item_code=p_item and l.status in ('reserved','confirmed','submitted')
    group by a.batch_no
  )
  select p.batch_no,p.expiry_date,greatest(0,p.actual_qty-coalesce(h.qty,0))
  from pools p left join held h using(batch_no)
  where p.expiry_date is null or p.expiry_date >= (now() at time zone 'Asia/Dubai')::date
$$;

create function mobile_picking_private.item_view(
  p_branch text,p_date date,p_category text,p_picker text,p_item text,p_uid uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_line mobile_picking_private.lines; v_date date;
begin
  select * into v_line from mobile_picking_private.lines l where
    l.branch=p_branch and l.movement_date=p_date and l.category=p_category and l.item_code=p_item;
  select max(report_date) into v_date from public.stk_ledger_batch;
  return jsonb_build_object('report_date',v_date,
    'ledger_hash',(select min(source_file_sha256) from public.stk_ledger_batch where report_date=v_date),
    'can_reconcile',exists(select 1 from public.app_users where user_id=p_uid and is_active is true and lower(btrim(role))='inventory'),
    'revision',coalesce(v_line.revision,0),
    'line',case when v_line.owner_id=p_uid and v_line.picker_name=p_picker
      then mobile_picking_private.line_json(v_line.id) else null end,
    'busy',coalesce(v_line.status in ('reserved','confirmed','submitted','reconciled')
      and (v_line.owner_id<>p_uid or v_line.picker_name<>p_picker),false),
    'held_by',case when v_line.status in ('reserved','confirmed','submitted','reconciled')
      then v_line.picker_name else null end,
    'stock',coalesce((select jsonb_agg(jsonb_build_object('batch_no',s.batch_no,
      'available_qty',s.available_qty) order by s.expiry_date nulls last,s.batch_no)
      from mobile_picking_private.stock(p_item) s),'[]'::jsonb));
end $$;

-- One request = one transaction. All branches contend on the same item lock.
-- Revision checks stop a delayed phone from changing a newer physical pick.
create function public.mobile_pick_batch(
  p_action text,p_branch text,p_date date,p_category text,p_picker text,
  p_item text default null,p_qty numeric default null,p_revision bigint default 0,
  p_request_id uuid default null,p_barcode text default null,p_returned boolean default false
) returns jsonb language plpgsql security definer set search_path = ''
set statement_timeout = '15s' set lock_timeout = '5s' as $$
declare
  v_uid uuid := mobile_picking_private.assert_picker();
  v_line mobile_picking_private.lines; v_before jsonb; v_response jsonb;
  v_payload jsonb; v_op mobile_picking_private.operations;
  v_expected numeric; v_class text; v_date date; v_hash text;
  v_remaining numeric; v_take numeric; v_total numeric; v_pool record;
  v_sid uuid; v_result uuid; v_item_name text; v_movement bigint;
begin
  p_picker := btrim(p_picker);
  if p_picker is null or p_picker='' or length(p_picker)>120
     or p_branch is null or p_date is null or p_category is null or p_category not in ('Medicine','General') then
    raise sqlstate '22023' using message='Invalid picking workspace.';
  end if;
  if p_action='restore' then
    return jsonb_build_object('lines',coalesce((select jsonb_agg(mobile_picking_private.line_json(l.id))
      from mobile_picking_private.lines l where l.owner_id=v_uid and l.picker_name=p_picker
      and l.branch=p_branch and l.movement_date=p_date and l.category=p_category
      and l.status in ('reserved','confirmed','submitted','reconciled')),'[]'::jsonb));
  end if;
  if p_action is null or p_action not in ('view','reserve','resize','confirm','release','submit') or p_item is null then
    raise sqlstate '22023' using message='Invalid picking action.';
  end if;
  if p_action='view' then
    return mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  end if;
  if p_request_id is null or p_revision is null then raise sqlstate '22023' using message='Request ID and revision required.'; end if;
  -- SHARE permits concurrent pickers, but excludes the importer's DELETE/INSERT
  -- (ROW EXCLUSIVE). A complete snapshot is held stable through the allocation.
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload := jsonb_build_array(p_action,p_branch,p_date,p_category,p_picker,p_item,
    p_qty,p_revision,p_barcode,p_returned);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then
      raise sqlstate 'PT409' using message='Request ID already used for a different action.';
    end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines l where l.branch=p_branch
    and l.movement_date=p_date and l.category=p_category and l.item_code=p_item for update;
  if found then
    if v_line.revision<>p_revision then raise sqlstate 'PT409' using message='Picking changed. Refresh before continuing.'; end if;
    if v_line.status<>'released' and (v_line.owner_id<>v_uid or v_line.picker_name<>p_picker) then
      raise sqlstate 'PT409' using message='This order item is already held by another picker.';
    end if;
    v_before := mobile_picking_private.line_json(v_line.id);
  elsif p_revision<>0 or p_action<>'reserve' then
    raise sqlstate 'PT409' using message='Reservation not found. Refresh before continuing.';
  end if;

  if p_action in ('reserve','resize') then
    if v_line.status in ('confirmed','submitted','reconciled') then
      raise sqlstate 'PT409' using message='Return the picked stock and release it before changing batches.';
    end if;
    if p_qty is null or p_qty<=0 or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) then
      raise sqlstate '22023' using message='Qty must be a positive finite number.';
    end if;
    if p_action='resize' and (v_line.status is distinct from 'reserved' or p_qty>v_line.qty) then
      raise sqlstate '22023' using message='Only reduce an existing reservation. Release before increasing.';
    end if;
    -- Lock the authoritative order rows; client quantities and category are untrusted.
    perform 1 from public.product_movement_history m where m.branch=p_branch
      and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order' for share;
    select sum(greatest(m.qty,0)),min(m.item_name),min(m.id) into v_expected,v_item_name,v_movement
      from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date
      and m.item_code=p_item and m.movement_type='daily_order';
    select d.store_item_classifications into v_class from public.daily_order d
      where d.branch=p_branch and d.run_date=p_date and d.item_code=p_item limit 1;
    if v_class is null then
      select m.store_item_classifications into v_class from public.product_movement_history m where m.id=v_movement;
    end if;
    if coalesce(v_expected,0)<=0 or p_qty>v_expected or
      (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>p_category then
      raise sqlstate 'PT409' using message='Order Qty or category changed. Reload the order.';
    end if;
    if exists(select 1 from public.mobile_order_pick_results r where r.branch=p_branch
      and r.movement_date=p_date and r.item_code=p_item and r.picked_qty>0
      and not exists(select 1 from mobile_picking_private.lines l where l.result_id=r.id)) then
      raise sqlstate 'PT409' using message='An older app already uploaded this item. Inventory review is required.';
    end if;
    select max(s.report_date) into v_date from public.stk_ledger_batch s;
    if v_date is distinct from (now() at time zone 'Asia/Dubai')::date then
      raise sqlstate 'PT409' using message='Refresh the STORE batch ledger for today before reserving.';
    end if;
    select min(source_file_sha256) into v_hash from public.stk_ledger_batch where report_date=v_date;
    if v_line.id is null then
      insert into mobile_picking_private.lines(branch,movement_date,category,item_code,owner_id,
        picker_name,expected_qty,status) values(p_branch,p_date,p_category,p_item,v_uid,p_picker,v_expected,'reserved')
        returning * into v_line;
    end if;
    v_remaining := p_qty;
    if p_action='resize' then
      -- Keep the same physical batches, trimming from the last allocated batch.
      for v_pool in select * from mobile_picking_private.allocations where line_id=v_line.id
        order by expiry_date nulls last,batch_no loop
        v_take := least(v_pool.qty,v_remaining);
        if v_take>0 then update mobile_picking_private.allocations set qty=v_take
          where line_id=v_line.id and batch_no=v_pool.batch_no;
        else delete from mobile_picking_private.allocations where line_id=v_line.id and batch_no=v_pool.batch_no; end if;
        v_remaining := v_remaining-v_take;
      end loop;
    else
      if v_line.status='reserved' and v_line.qty>0 then
        raise sqlstate 'PT409' using message='An existing reservation was found. Resume it or explicitly release it.';
      end if;
      delete from mobile_picking_private.allocations where line_id=v_line.id;
      for v_pool in select * from mobile_picking_private.stock(p_item)
        where available_qty>0 order by expiry_date nulls last,batch_no loop
        exit when v_remaining<=0;
        v_take := least(v_pool.available_qty,v_remaining);
        insert into mobile_picking_private.allocations values(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_take);
        v_remaining := v_remaining-v_take;
      end loop;
    end if;
    v_total := p_qty-v_remaining;
    if v_total<=0 then raise sqlstate 'PT409' using message='No unreserved batch Qty is available. Refresh to check again.'; end if;
    update mobile_picking_private.lines set qty=v_total,expected_qty=v_expected,status='reserved',
      owner_id=v_uid,picker_name=p_picker,revision=revision+1,report_date=v_date,source_hash=v_hash,updated_at=now()
      where id=v_line.id;
  elsif p_action='confirm' then
    if v_line.status<>'reserved' or v_line.qty<=0 then
      raise sqlstate 'PT409' using message='Reserve the batch Qty before confirmation.';
    end if;
    if nullif(btrim(p_barcode),'') is null then raise sqlstate '22023' using message='Scan the product before confirmation.'; end if;
    if (select coalesce(sum(greatest(m.qty,0)),0) from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item
      and m.movement_type='daily_order')<>v_line.expected_qty then
      raise sqlstate 'PT409' using message='Order changed. Inventory must review the reserved stock.';
    end if;
    -- Product matching is checked server-side as well as by the scanner UI.
    if mobile_picking_private.scan_key(p_barcode)<>mobile_picking_private.scan_key(p_item) and not exists(
      select 1 from public.item_report i
      cross join lateral jsonb_array_elements_text(case when jsonb_typeof(i.all_barcode)='array'
        then i.all_barcode else jsonb_build_array(i.all_barcode) end) b(barcode)
      where i.item_code=p_item and mobile_picking_private.scan_key(p_barcode)=mobile_picking_private.scan_key(b.barcode)
    ) and not exists(select 1 from public.daily_order d where d.branch=p_branch and d.run_date=p_date
      and d.item_code=p_item and mobile_picking_private.scan_key(d.barcode::text)=mobile_picking_private.scan_key(p_barcode)) then
      raise sqlstate '22023' using message='Scanned barcode does not match the product.';
    end if;
    update mobile_picking_private.lines set status='confirmed',scanned_barcode=p_barcode,
      revision=revision+1,updated_at=now() where id=v_line.id;
  elsif p_action='release' then
    if v_line.status not in ('reserved','confirmed') then
      raise sqlstate 'PT409' using message='Uploaded picks require Inventory transfer reconciliation.';
    end if;
    if p_returned is distinct from true then raise sqlstate '22023' using message='Confirm all stock was returned before releasing.'; end if;
    delete from mobile_picking_private.allocations where line_id=v_line.id;
    update mobile_picking_private.lines set status='released',qty=0,revision=revision+1,updated_at=now() where id=v_line.id;
  elsif p_action='submit' then
    if v_line.status='submitted' then return mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid); end if;
    if v_line.status<>'confirmed' then raise sqlstate 'PT409' using message='Confirm the batch pick before uploading.'; end if;
    if (select coalesce(sum(greatest(m.qty,0)),0) from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item
      and m.movement_type='daily_order')<>v_line.expected_qty then
      raise sqlstate 'PT409' using message='Order changed. Inventory must review the reserved stock.';
    end if;
    -- One session per workspace in the private lines; legacy tables remain report-compatible.
    perform pg_advisory_xact_lock(hashtextextended('mobile_pick_session:'||v_uid||':'||p_branch||':'||p_date||':'||p_picker||':'||p_category,0));
    select r.session_id into v_sid from mobile_picking_private.lines l
      join public.mobile_order_pick_results r on r.id=l.result_id
      where l.owner_id=v_uid and l.branch=p_branch and l.movement_date=p_date
      and l.picker_name=p_picker and l.category=p_category limit 1;
    if v_sid is null then
      insert into public.mobile_order_pick_sessions(branch,movement_date,picker_name,category,status)
        values(p_branch,p_date,p_picker,p_category,'in_progress') returning id into v_sid;
    end if;
    select min(m.item_name),min(m.id) into v_item_name,v_movement from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order';
    insert into public.mobile_order_pick_results(session_id,branch,movement_date,category,picker_name,
      item_code,item_name,expected_qty,picked_qty,scanned_barcode,is_matched,product_movement_id)
      values(v_sid,p_branch,p_date,p_category,p_picker,p_item,coalesce(v_item_name,p_item),
      v_line.expected_qty,v_line.qty,v_line.scanned_barcode,true,v_movement) returning id into v_result;
    update mobile_picking_private.lines set status='submitted',result_id=v_result,
      revision=revision+1,updated_at=now() where id=v_line.id;
    -- Upload does NOT free the stock: the ERP report may still contain it.
  end if;
  v_response := mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state)
    values(v_line.id,v_uid,p_action,v_before,mobile_picking_private.line_json(v_line.id));
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $$;

-- Server-only settlement. Requires an actual transfer reference and a newer
-- ERP snapshot; never infer transfer completion from a clock or a stock drop.
create function mobile_picking_private.reconcile(p_line uuid,p_revision bigint,p_transfer_reference text,p_ledger_hash text)
returns void language plpgsql set search_path = '' as $$
declare v_line mobile_picking_private.lines; v_before jsonb;
begin
  if nullif(btrim(p_transfer_reference),'') is null then raise exception 'Transfer reference required'; end if;
  lock table public.stk_ledger_batch in share mode;
  select * into v_line from mobile_picking_private.lines where id=p_line;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||v_line.item_code,0));
  select * into v_line from mobile_picking_private.lines where id=p_line for update;
  if v_line.status is distinct from 'submitted' or v_line.revision<>p_revision
    or p_ledger_hash is null or not exists(select 1 from public.stk_ledger_batch
      where report_date=(now() at time zone 'Asia/Dubai')::date
      and source_file_sha256=p_ledger_hash and imported_at>v_line.updated_at)
    or p_ledger_hash is distinct from (select min(source_file_sha256) from public.stk_ledger_batch
      where report_date=(select max(report_date) from public.stk_ledger_batch)) then
    raise sqlstate 'PT409' using message='Submitted pick and a newer verified ledger are required.';
  end if;
  v_before := mobile_picking_private.line_json(p_line);
  update mobile_picking_private.lines set status='reconciled',revision=revision+1,updated_at=now() where id=p_line;
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
    values(p_line,coalesce(auth.uid(),v_line.owner_id),'reconcile',v_before,mobile_picking_private.line_json(p_line),p_transfer_reference);
end $$;

create function public.mobile_pick_reconcile(p_line_id uuid,p_revision bigint,p_transfer_reference text,p_ledger_hash text)
returns void language plpgsql security definer set search_path = ''
set statement_timeout = '15s' set lock_timeout = '5s' as $$
declare v_uid uuid := mobile_picking_private.assert_picker();
begin
  if not exists(select 1 from public.app_users where user_id=v_uid and is_active is true
    and lower(btrim(role))='inventory') then
    raise sqlstate '42501' using message='Only Inventory can reconcile a posted ERP transfer.';
  end if;
  perform mobile_picking_private.reconcile(p_line_id,p_revision,p_transfer_reference,p_ledger_hash);
end $$;

revoke all on all functions in schema mobile_picking_private from public,anon,authenticated;
revoke all on function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) from public,anon;
grant execute on function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) to authenticated;
revoke all on function public.mobile_pick_reconcile(uuid,bigint,text,text) from public,anon;
grant execute on function public.mobile_pick_reconcile(uuid,bigint,text,text) to authenticated;
-- Block older clients from bypassing reservation accounting through direct writes.
revoke insert,update,delete,truncate,references,trigger on public.mobile_order_pick_sessions,
  public.mobile_order_pick_results from public,anon,authenticated;
comment on function public.mobile_pick_batch is 'Authenticated mobile picking: atomic FEFO reservations, durable across disconnects and ledger refreshes.';
