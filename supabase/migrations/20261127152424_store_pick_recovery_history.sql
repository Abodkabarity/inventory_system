-- Store save recovery, accurate preparation start and a paged correction log.
set local lock_timeout='5s';
set local statement_timeout='90s';
alter table public.mobile_pick_monitor_status add column started_items integer not null default 0;

create or replace function mobile_picking_private.refresh_monitor(p_branch text,p_date date) returns void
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
    select o.*,case when l.expected_qty=o.expected_qty then l.id end touched_id,l.qty,l.not_found,l.barcode_unreadable,l.prepared_by,l.updated_at,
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
      max(c.updated_at) last_activity,count(c.touched_id)::int started_items
    from (values('Medicine'),('General')) cat(category) left join checked c on c.category=cat.category group by cat.category
  ) insert into public.mobile_pick_monitor_status as old
    (branch,movement_date,category,required_items,prepared_items,uploaded_items,not_found_items,unreadable_items,short_items,preparers,last_activity,revision,started_items)
    select p_branch,p_date,t.category,t.required_items,t.prepared_items,t.uploaded_items,t.not_found_items,t.unreadable_items,t.short_items,t.preparers,t.last_activity,1,t.started_items from totals t
    on conflict(branch,movement_date,category) do update set
      started_items=excluded.started_items,required_items=excluded.required_items,prepared_items=excluded.prepared_items,uploaded_items=excluded.uploaded_items,
      not_found_items=excluded.not_found_items,unreadable_items=excluded.unreadable_items,short_items=excluded.short_items,
      preparers=excluded.preparers,last_activity=excluded.last_activity,revision=old.revision+1
    where (old.started_items,old.required_items,old.prepared_items,old.uploaded_items,old.not_found_items,old.unreadable_items,old.short_items,old.preparers,old.last_activity)
      is distinct from (excluded.started_items,excluded.required_items,excluded.prepared_items,excluded.uploaded_items,excluded.not_found_items,excluded.unreadable_items,excluded.short_items,excluded.preparers,excluded.last_activity);
end $$;
create or replace function public.store_pick_monitor(p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform mobile_picking_private.assert_picker();
  return jsonb_build_object('server_time',now(),'branches',coalesce((
    select jsonb_agg(jsonb_build_object('branch',s.branch_name,'branch_group',b.branch_group,'sections',(
      select jsonb_agg(jsonb_build_object('category',cat.category,'required',coalesce(m.required_items,cold.required_items,0),
        'started_items',coalesce(m.started_items,0),'work_started',coalesce(m.started_items,0)>0,'opened',cl.claim_id is not null,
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

create index mobile_pick_correction_history_idx on mobile_picking_private.events(line_id,id desc) where action='store_correct';

create function public.store_pick_correction_status(p_line uuid,p_request_id uuid) returns jsonb
language plpgsql security definer set search_path='' set statement_timeout='15s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();v mobile_picking_private.lines;op mobile_picking_private.operations;
begin
  if p_line is null or p_request_id is null then raise sqlstate '22023' using message='A saved request and product are required.';end if;
  select * into v from mobile_picking_private.lines where id=p_line;
  if not found or not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.branch_name=v.branch and s.run_date=v.movement_date and s.status='submitted' and b.is_active is true) then
    raise sqlstate '42501' using message='This submitted order item is unavailable.';
  end if;
  -- Wait behind an in-flight save/handoff before examining its committed receipt.
  -- VOLATILE ensures a fresh READ COMMITTED snapshot after these locks.
  perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||v.movement_date||':'||v.branch||':'||v.category,0));
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||v.item_code,0));
  select * into op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if op.owner_id<>uid or op.payload->>0 is distinct from 'store_correct' or op.payload->>1 is distinct from p_line::text then
      raise sqlstate '42501' using message='This save receipt is unavailable for this account.';
    end if;
    select * into v from mobile_picking_private.lines where id=p_line;
    return jsonb_build_object('state','saved','response',op.response,'superseded',v.revision<>(op.response->>'revision')::bigint,
      'current_qty',v.qty,'current_revision',v.revision);
  end if;
  -- Absence is not proof of failure: the original request may still be in transit.
  return jsonb_build_object('state','unconfirmed');
end $$;

create function public.store_pick_correction_history(p_line uuid,p_before bigint default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path='' set statement_timeout='10s' as $$
declare v mobile_picking_private.lines;entries jsonb;has_more boolean;next_id bigint;
begin
  perform mobile_picking_private.assert_picker();
  if p_line is null or p_limit is null or p_limit<1 or p_limit>50 or (p_before is not null and p_before<1) then
    raise sqlstate '22023' using message='Invalid correction history page.';
  end if;
  select * into v from mobile_picking_private.lines where id=p_line;
  if not found or not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.branch_name=v.branch and s.run_date=v.movement_date and s.status='submitted' and b.is_active is true) then
    raise sqlstate '42501' using message='This submitted order item is unavailable.';
  end if;
  with page as materialized (
    select e.* from mobile_picking_private.events e where e.line_id=p_line and e.action='store_correct'
      and (p_before is null or e.id<p_before) order by e.id desc limit p_limit+1
  ),visible as (select * from page order by id desc limit p_limit)
  select coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'at',e.created_at,
    'actor',coalesce(nullif(e.after_state->>'store_corrected_by',''),nullif(u.user_name,''),'Store team'),
    'before_qty',e.before_state->'qty','after_qty',e.after_state->'qty',
    'before_outcome',case when (e.before_state->>'not_found')::boolean then 'Not found' when (e.before_state->>'barcode_unreadable')::boolean then 'Barcode unreadable' else 'Prepared' end,
    'after_outcome',case when (e.after_state->>'not_found')::boolean then 'Not found' when (e.after_state->>'barcode_unreadable')::boolean then 'Barcode unreadable' else 'Prepared' end,
    'before_batches',coalesce((select jsonb_agg(jsonb_build_object('batch_no',a->>'batch_no','qty',a->'qty')) from jsonb_array_elements(coalesce(nullif(e.before_state->'batches','null'::jsonb),'[]'::jsonb)) a),'[]'::jsonb),
    'after_batches',coalesce((select jsonb_agg(jsonb_build_object('batch_no',a->>'batch_no','qty',a->'qty')) from jsonb_array_elements(coalesce(nullif(e.after_state->'batches','null'::jsonb),'[]'::jsonb)) a),'[]'::jsonb),
    'note',coalesce(e.note,'')) order by e.id desc) from visible e left join public.app_users u on u.user_id=e.actor_id),'[]'::jsonb),
    (select count(*)>p_limit from page),(select min(id) from visible) into entries,has_more,next_id;
  return jsonb_build_object('entries',entries,'next_before',case when has_more then next_id end);
end $$;

do $backfill$ declare r record;begin
  for r in select distinct branch,movement_date from public.mobile_pick_monitor_status loop
    perform mobile_picking_private.refresh_monitor(r.branch,r.movement_date);
  end loop;
end $backfill$;
revoke all on function public.store_pick_correction_status(uuid,uuid),public.store_pick_correction_history(uuid,bigint,integer) from public,anon;
grant execute on function public.store_pick_correction_status(uuid,uuid),public.store_pick_correction_history(uuid,bigint,integer) to authenticated;
