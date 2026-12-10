-- Store monitoring is additive; source/order calculations and stock settlement
-- remain owned by the existing workflows. No per-item client polling.
set local lock_timeout='5s';
set local statement_timeout='90s';
alter table mobile_picking_private.lines add column store_corrected_by text,add column store_corrected_at timestamptz;
create table public.mobile_pick_monitor_status (
  branch text not null,movement_date date not null,category text not null check(category in ('Medicine','General')),
  required_items integer not null,prepared_items integer not null,uploaded_items integer not null,
  not_found_items integer not null,unreadable_items integer not null,short_items integer not null,
  preparers text[] not null,last_activity timestamptz,revision bigint not null default 1,
  primary key(branch,movement_date,category)
);
alter table public.mobile_pick_monitor_status enable row level security;
revoke all on public.mobile_pick_monitor_status from public,anon,authenticated;
grant select on public.mobile_pick_monitor_status to authenticated;
create policy mobile_pick_monitor_read on public.mobile_pick_monitor_status for select to authenticated using(
  exists(select 1 from public.app_users u where u.user_id=(select auth.uid()) and u.is_active is true and lower(btrim(u.role)) in ('inventory','store'))
);

create function mobile_picking_private.refresh_monitor(p_branch text,p_date date) returns void
language plpgsql set search_path='' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('mobile-monitor:'||p_branch||':'||p_date,0));
  with orders as (
    select m.item_code,sum(greatest(m.qty,0)) expected_qty,min(m.store_item_classifications) classification
    from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order'
    group by m.item_code having sum(greatest(m.qty,0))>0
  ), scoped as (
    select o.*,case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,'')) like '%general%'
      then 'General' else 'Medicine' end category
    from orders o left join public.daily_order d on d.branch=p_branch and d.run_date=p_date and d.item_code=o.item_code
  ), checked as (
    select o.*,l.qty,l.not_found,l.barcode_unreadable,l.prepared_by,l.updated_at,
      coalesce(l.expected_qty=o.expected_qty and l.status in ('confirmed','submitted','reconciled'),false) prepared,
      coalesce(l.expected_qty=o.expected_qty and l.status in ('submitted','reconciled') and l.result_id is not null,false) uploaded
    from scoped o left join mobile_picking_private.lines l on l.branch=p_branch and l.movement_date=p_date and l.category=o.category and l.item_code=o.item_code
  ), totals as (
    select cat.category,count(c.item_code)::int required_items,count(*) filter(where c.prepared)::int prepared_items,
      count(*) filter(where c.uploaded)::int uploaded_items,
      count(*) filter(where c.uploaded and c.not_found)::int not_found_items,
      count(*) filter(where c.uploaded and c.barcode_unreadable)::int unreadable_items,
      count(*) filter(where c.uploaded and c.qty>0 and c.qty<c.expected_qty)::int short_items,
      coalesce(array_agg(distinct c.prepared_by order by c.prepared_by) filter(where c.prepared_by is not null and c.prepared),'{}'::text[]) preparers,
      max(c.updated_at) last_activity
    from (values('Medicine'),('General')) cat(category) left join checked c on c.category=cat.category group by cat.category
  ) insert into public.mobile_pick_monitor_status as old
    select p_branch,p_date,t.*,1 from totals t
    on conflict(branch,movement_date,category) do update set
      required_items=excluded.required_items,prepared_items=excluded.prepared_items,uploaded_items=excluded.uploaded_items,
      not_found_items=excluded.not_found_items,unreadable_items=excluded.unreadable_items,short_items=excluded.short_items,
      preparers=excluded.preparers,last_activity=excluded.last_activity,revision=old.revision+1
    where (old.required_items,old.prepared_items,old.uploaded_items,old.not_found_items,old.unreadable_items,old.short_items,old.preparers,old.last_activity)
      is distinct from (excluded.required_items,excluded.prepared_items,excluded.uploaded_items,excluded.not_found_items,excluded.unreadable_items,excluded.short_items,excluded.preparers,excluded.last_activity);
end $$;
create function mobile_picking_private.after_monitor_line() returns trigger language plpgsql security definer set search_path='' as $$
begin perform mobile_picking_private.refresh_monitor(new.branch,new.movement_date);return new;end $$;
create trigger zz_mobile_pick_monitor_line after insert or update of status,qty,not_found,barcode_unreadable on mobile_picking_private.lines
  for each row execute function mobile_picking_private.after_monitor_line();
create function mobile_picking_private.after_monitor_submission() returns trigger language plpgsql security definer set search_path='' as $$
begin perform mobile_picking_private.refresh_monitor(new.branch_name,new.run_date);return new;end $$;
create trigger zzz_mobile_pick_monitor_submission after insert or update of status on public.order_submissions for each row
  when(new.status='submitted') execute function mobile_picking_private.after_monitor_submission();

create function public.store_pick_monitor(p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform mobile_picking_private.assert_picker();
  return jsonb_build_object('server_time',now(),'branches',coalesce((
    select jsonb_agg(jsonb_build_object('branch',s.branch_name,'branch_group',b.branch_group,'sections',(
      select jsonb_agg(jsonb_build_object('category',cat.category,'required',coalesce(m.required_items,cold.required_items,0),
        'prepared',coalesce(m.prepared_items,0),'uploaded',coalesce(m.uploaded_items,0),'not_found',coalesce(m.not_found_items,0),
        'unreadable',coalesce(m.unreadable_items,0),'short',coalesce(m.short_items,0),'preparers',coalesce(m.preparers,'{}'::text[]),
        'last_activity',m.last_activity,'revision',coalesce(m.revision,0),'picker',coalesce(cl.picker_name,''),
        'started',cl.claim_id is not null or coalesce(m.prepared_items,0)>0,
        'connection',case when cl.active and cl.lease_until>now() then 'working' when cl.active then 'disconnected'
          when cl.claim_id is not null then 'paused' else 'not_started' end,
        'lease_until',case when cl.active then cl.lease_until end,
        'last_seen',case when cl.active then cl.lease_until-interval '120 seconds' else cl.lease_until end) order by cat.category)
      from (values('Medicine'),('General')) cat(category)
      left join public.mobile_pick_monitor_status m on m.branch=s.branch_name and m.movement_date=p_date and m.category=cat.category
      left join lateral (
        select count(*)::int required_items from (
          select pm.item_code,min(pm.store_item_classifications) classification from public.product_movement_history pm
          where m.branch is null and pm.branch=s.branch_name and pm.movement_date=p_date and pm.movement_type='daily_order'
          group by pm.item_code having sum(greatest(pm.qty,0))>0
        ) o left join public.daily_order d on d.branch=s.branch_name and d.run_date=p_date and d.item_code=o.item_code
        where case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,'')) like '%general%'
          then 'General' else 'Medicine' end=cat.category
      ) cold on m.branch is null
      left join mobile_picking_private.category_claims cl on cl.branch=s.branch_name and cl.movement_date=p_date and cl.category=cat.category
    )) order by lower(s.branch_name))
    from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.run_date=p_date and s.status='submitted' and b.is_active is true),'[]'::jsonb));
end $$;

create function public.store_pick_items(p_branch text,p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform mobile_picking_private.assert_picker();
  if not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.branch_name=p_branch and s.run_date=p_date and s.status='submitted' and b.is_active is true) then
    raise sqlstate '42501' using message='This submitted branch order is unavailable.';
  end if;
  return coalesce((with orders as (
    select m.item_code,sum(greatest(m.qty,0)) expected_qty,min(m.item_name) item_name,min(m.store_item_classifications) classification
    from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order'
    group by m.item_code having sum(greatest(m.qty,0))>0
  ),scoped as (
    select o.*,coalesce(nullif(btrim(d.item_name),''),o.item_name,o.item_code) description,coalesce(d.supplier,'') supplier,
      coalesce(d.category,'') sort_category,coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,'') sort_class,
      case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,'')) like '%general%'
        then 'General' else 'Medicine' end category
    from orders o left join public.daily_order d on d.branch=p_branch and d.run_date=p_date and d.item_code=o.item_code
  ) select jsonb_agg(jsonb_build_object('item_code',o.item_code,'description',o.description,'supplier',o.supplier,'category',o.category,
      'expected_qty',o.expected_qty,'line_id',l.id,'revision',l.revision,'qty',coalesce(l.qty,0),'status',coalesce(l.status,'waiting'),
      'uploaded',coalesce(l.status in ('submitted','reconciled') and l.result_id is not null,false),
      'not_found',coalesce(l.not_found,false),'barcode_unreadable',coalesce(l.barcode_unreadable,false),'prepared_by',l.prepared_by,
      'corrected_by',l.store_corrected_by,'corrected_at',l.store_corrected_at,'source_changed',coalesce(l.expected_qty<>o.expected_qty,false),
      'editable',coalesce(l.expected_qty=o.expected_qty and l.result_id is not null and (l.status='submitted' or
        (l.status='reconciled' and l.qty=0 and (l.not_found or l.barcode_unreadable))),false),
      'batches',coalesce((select jsonb_agg(jsonb_build_object('batch_no',a.batch_no,'qty',a.qty) order by a.expiry_date nulls last,a.batch_no)
        from mobile_picking_private.allocations a where a.line_id=l.id),'[]'::jsonb))
    order by o.category,lower(btrim(case when o.category='General' then o.sort_category else o.sort_class end)),lower(btrim(o.supplier)),lower(btrim(o.description)),o.item_code)
    from scoped o left join mobile_picking_private.lines l on l.branch=p_branch and l.movement_date=p_date and l.category=o.category and l.item_code=o.item_code),'[]'::jsonb);
end $$;

create function public.store_pick_correct(p_line uuid,p_revision bigint,p_qty numeric,p_outcome text,p_returned boolean,p_request_id uuid,p_note text default '')
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();v mobile_picking_private.lines;v_before jsonb;v_payload jsonb;v_op mobile_picking_private.operations;
  v_actor text;v_expected numeric;v_class text;v_delta numeric;v_remaining numeric;v_take numeric;pool record;v_date date;v_hash text;v_response jsonb;
begin
  if p_line is null or p_revision is null or p_request_id is null or p_qty is null or p_qty<0 or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)
    or p_outcome is null or p_outcome not in ('prepared','not_found','barcode_unreadable') or (p_qty>0)<>(p_outcome='prepared') or length(coalesce(p_note,''))>500 then
    raise sqlstate '22023' using message='Enter a valid total Qty and outcome.';
  end if;
  select * into v from mobile_picking_private.lines where id=p_line;
  if not found then raise sqlstate 'PT409' using message='This uploaded item is unavailable.';end if;
  -- Same category/claim fencing and SKU lock order as mobile handoff/allocation.
  perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||v.movement_date||':'||v.branch||':'||v.category,0));
  perform 1 from mobile_picking_private.category_claims where branch=v.branch and movement_date=v.movement_date and category=v.category for share;
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||v.item_code,0));
  v_payload:=jsonb_build_array('store_correct',p_line,p_revision,p_qty,p_outcome,p_returned,coalesce(p_note,''));
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>uid or v_op.payload<>v_payload then raise sqlstate 'PT409' using message='Request ID already used.';end if;
    return v_op.response;
  end if;
  select * into v from mobile_picking_private.lines where id=p_line for update;
  if v.revision<>p_revision or v.result_id is null or not(v.status='submitted' or (v.status='reconciled' and v.qty=0 and (v.not_found or v.barcode_unreadable))) then
    raise sqlstate 'PT409' using message='This item changed or its Transfer was settled. Refresh before editing.';
  end if;
  if not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.branch_name=v.branch and s.run_date=v.movement_date and s.status='submitted' and b.is_active is true) then
    raise sqlstate '42501' using message='This submitted branch order is unavailable.';
  end if;
  perform 1 from public.product_movement_history m where m.branch=v.branch and m.movement_date=v.movement_date
    and m.item_code=v.item_code and m.movement_type='daily_order' for share;
  select sum(greatest(m.qty,0)),min(m.store_item_classifications) into v_expected,v_class from public.product_movement_history m
    where m.branch=v.branch and m.movement_date=v.movement_date and m.item_code=v.item_code and m.movement_type='daily_order';
  select coalesce((select nullif(btrim(d.store_item_classifications),'') from public.daily_order d
    where d.branch=v.branch and d.run_date=v.movement_date and d.item_code=v.item_code),v_class) into v_class;
  if v_expected is distinct from v.expected_qty or p_qty>v_expected or
    (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>v.category then
    raise sqlstate 'PT409' using message='Order Qty or section changed. Reload before editing.';
  end if;
  if (select coalesce(sum(qty),0) from mobile_picking_private.allocations where line_id=v.id)<>v.qty then
    raise sqlstate 'PT409' using message='Reserved batches need Inventory review.';
  end if;
  perform 1 from public.mobile_order_pick_results r where r.id=v.result_id and r.branch=v.branch and r.movement_date=v.movement_date
    and r.category=v.category and r.item_code=v.item_code and r.expected_qty=v.expected_qty and r.picked_qty=v.qty for update;
  if not found then raise sqlstate 'PT409' using message='The uploaded result changed. Reload before editing.';end if;
  v_before:=to_jsonb(v)||jsonb_build_object('batches',(select jsonb_agg(to_jsonb(a)) from mobile_picking_private.allocations a where line_id=v.id));
  v_delta:=p_qty-v.qty;
  if v_delta>0 then
    select max(report_date) into v_date from public.stk_ledger_batch;
    if v_date is distinct from (now() at time zone 'Asia/Dubai')::date then
      raise sqlstate 'PT409' using message='Refresh the STORE batch ledger for today before reserving extra Qty.';
    end if;
    select min(source_file_sha256) into v_hash from public.stk_ledger_batch where report_date=v_date;
    v_remaining:=v_delta;
    for pool in select * from mobile_picking_private.stock(v.item_code) where available_qty>0 order by expiry_date nulls last,batch_no loop
      exit when v_remaining<=0;v_take:=least(pool.available_qty,v_remaining);
      insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty) values(v.id,v.item_code,pool.batch_no,pool.expiry_date,v_take)
        on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then raise sqlstate 'PT409' using message='Not enough unreserved batch Qty. The previous result is unchanged.';end if;
  elsif v_delta<0 then
    if p_returned is distinct from true then raise sqlstate '22023' using message='Confirm the removed units are back on the shelf before reducing Qty.';end if;
    v_remaining:=p_qty;
    for pool in select * from mobile_picking_private.allocations where line_id=v.id order by expiry_date nulls last,batch_no loop
      v_take:=least(pool.qty,v_remaining);
      if v_take>0 then update mobile_picking_private.allocations set qty=v_take where line_id=v.id and batch_no=pool.batch_no;
      else delete from mobile_picking_private.allocations where line_id=v.id and batch_no=pool.batch_no;end if;
      v_remaining:=v_remaining-v_take;
    end loop;
  end if;
  select coalesce(nullif(btrim(user_name),''),'Store team') into v_actor from public.app_users where user_id=uid;
  update mobile_picking_private.lines set qty=p_qty,not_found=p_outcome='not_found',barcode_unreadable=p_outcome='barcode_unreadable',
    status=case when p_qty>0 then 'submitted' else 'reconciled' end,revision=revision+1,updated_at=clock_timestamp(),
    store_corrected_by=v_actor,store_corrected_at=clock_timestamp(),report_date=coalesce(v_date,report_date),source_hash=coalesce(v_hash,source_hash)
    where id=v.id returning * into v;
  update public.mobile_order_pick_results set picked_qty=p_qty,not_found=v.not_found,barcode_unreadable=v.barcode_unreadable,is_matched=false where id=v.result_id;
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
    values(v.id,uid,'store_correct',v_before,to_jsonb(v)||jsonb_build_object('batches',(select jsonb_agg(to_jsonb(a)) from mobile_picking_private.allocations a where line_id=v.id)),
      v_actor||': '||coalesce(p_note,'')||case when v_delta<0 then ' [Removed units explicitly returned]' else '' end);
  perform mobile_picking_private.refresh_completion(v.branch,v.movement_date,'');
  perform mobile_picking_private.refresh_monitor(v.branch,v.movement_date);
  v_response:=jsonb_build_object('line_id',v.id,'revision',v.revision,'qty',v.qty,'corrected_by',v_actor,
    'batches',coalesce((select jsonb_agg(jsonb_build_object('batch_no',a.batch_no,'qty',a.qty) order by a.expiry_date nulls last,a.batch_no)
    from mobile_picking_private.allocations a where line_id=v.id),'[]'::jsonb));
  insert into mobile_picking_private.operations values(p_request_id,uid,v_payload,v_response,now());
  return v_response;
end $$;

create function public.store_pick_transfer_export(p_branch text,p_date date,p_category text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare m jsonb;g jsonb;m_required boolean;g_required boolean;
begin
  perform mobile_picking_private.assert_picker();
  if p_category is null or p_category not in ('Medicine','General','Both') then raise sqlstate '22023' using message='Choose Medicine, General or Both.';end if;
  if p_category<>'Both' then return public.mobile_pick_transfer_export(p_branch,p_date,p_category);end if;
  -- Decide nonempty sections from current authority, never a stale cache.
  with orders as (
    select m.item_code,min(m.store_item_classifications) classification from public.product_movement_history m
    where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order'
    group by m.item_code having sum(greatest(m.qty,0))>0
  ),categories as (
    select case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,'')) like '%general%'
      then 'General' else 'Medicine' end category
    from orders o left join public.daily_order d on d.branch=p_branch and d.run_date=p_date and d.item_code=o.item_code
  ) select coalesce(bool_or(category='Medicine'),false),coalesce(bool_or(category='General'),false) into m_required,g_required from categories;
  if m_required then m:=public.mobile_pick_transfer_export(p_branch,p_date,'Medicine');end if;
  if g_required then g:=public.mobile_pick_transfer_export(p_branch,p_date,'General');end if;
  if m is null and g is null then raise sqlstate 'PT409' using message='There are no completed sections to export.';end if;
  return jsonb_build_object('branch',p_branch,'movement_date',p_date,'category','Both','rows',coalesce(m->'rows','[]'::jsonb)||coalesce(g->'rows','[]'::jsonb));
end $$;

-- Prepare only active submitted order days already present in this workflow.
do $backfill$ declare r record;begin
  for r in select distinct s.branch_name,s.run_date from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.status='submitted' and b.is_active is true and (s.run_date>=(now() at time zone 'Asia/Dubai')::date-7
      or exists(select 1 from mobile_picking_private.lines l where l.branch=s.branch_name and l.movement_date=s.run_date)) loop
    perform mobile_picking_private.refresh_monitor(r.branch_name,r.run_date);
  end loop;
end $backfill$;
do $publication$ begin
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mobile_pick_monitor_status') then
    alter publication supabase_realtime add table public.mobile_pick_monitor_status;
  end if;
end $publication$;
revoke all on function mobile_picking_private.refresh_monitor(text,date),mobile_picking_private.after_monitor_line(),mobile_picking_private.after_monitor_submission() from public,anon,authenticated;
revoke all on function public.store_pick_monitor(date),public.store_pick_items(text,date),public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text),public.store_pick_transfer_export(text,date,text) from public,anon;
grant execute on function public.store_pick_monitor(date),public.store_pick_items(text,date),public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text),public.store_pick_transfer_export(text,date,text) to authenticated;
