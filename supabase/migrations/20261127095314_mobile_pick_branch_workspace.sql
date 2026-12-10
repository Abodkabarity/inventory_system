-- Exclusive per-category leases; branch browsing uses WebSocket Presence only.
create table mobile_picking_private.category_claims (
  branch text not null,movement_date date not null,category text not null check(category in ('Medicine','General')),
  claim_id uuid not null default gen_random_uuid(),client_id uuid not null,owner_id uuid not null,picker_name text not null,
  active boolean not null default true,lease_until timestamptz not null,
  primary key(branch,movement_date,category),unique(claim_id)
);
create table mobile_picking_private.category_events (
  id bigint generated always as identity primary key,branch text not null,movement_date date not null,
  category text not null,actor_id uuid not null,picker_name text not null,action text not null,
  previous_picker text,created_at timestamptz not null default now()
);
alter table mobile_picking_private.category_claims enable row level security;
alter table mobile_picking_private.category_events enable row level security;
revoke all on mobile_picking_private.category_claims,mobile_picking_private.category_events from public,anon,authenticated;

create table public.mobile_pick_category_status (
  branch text not null,movement_date date not null,category text not null check(category in ('Medicine','General')),
  status text not null check(status in ('in_process','available','completed')),picker_name text not null default '',
  revision bigint not null default 1,updated_at timestamptz not null default now(),
  primary key(branch,movement_date,category)
);
alter table public.mobile_pick_category_status enable row level security;
revoke all on public.mobile_pick_category_status from public,anon,authenticated;
grant select on public.mobile_pick_category_status to authenticated;
create policy mobile_pick_category_read on public.mobile_pick_category_status for select to authenticated using(
  exists(select 1 from public.app_users u where u.user_id=(select auth.uid()) and u.is_active is true
    and lower(btrim(u.role)) in ('inventory','store'))
);

alter table mobile_picking_private.lines add column prepared_by text;
update mobile_picking_private.lines set prepared_by=picker_name where status in ('confirmed','submitted','reconciled');
create or replace function mobile_picking_private.track_completion() returns trigger
language plpgsql set search_path='' as $$
begin
  if new.status in ('reserved','released') then
    new.handled_at:=null;new.prepared_by:=null;new.not_found:=false;new.barcode_unreadable:=false;
  elsif new.status='confirmed' then
    if tg_op='INSERT' then new.handled_at:=clock_timestamp();new.prepared_by:=new.picker_name;
    elsif old.status<>'confirmed' or old.qty<>new.qty or old.not_found<>new.not_found or old.barcode_unreadable<>new.barcode_unreadable then
      new.handled_at:=clock_timestamp();new.prepared_by:=new.picker_name;
    end if;
  end if;
  return new;
end $$;
-- Add provenance to the existing guarded read, retaining all batch/Qty fields.
do $provenance$
declare d text;
begin
  select pg_get_functiondef('mobile_picking_private.line_json(uuid)'::regprocedure) into d;
  if position($needle$'picker_name',l.picker_name$needle$ in d)=0 then raise exception 'Unexpected line JSON';end if;
  execute replace(d,$needle$'picker_name',l.picker_name$needle$,$patch$'picker_name',l.picker_name,'prepared_by',l.prepared_by$patch$);
  select pg_get_functiondef('mobile_picking_private.batch_action_base(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)'::regprocedure) into d;
  if position('values(v_sid,p_branch,p_date,p_category,p_picker,p_item' in d)=0 then raise exception 'Unexpected result writer';end if;
  d:=replace(d,'values(v_sid,p_branch,p_date,p_category,p_picker,p_item',
    'values(v_sid,p_branch,p_date,p_category,coalesce(v_line.prepared_by,p_picker),p_item');
  d:=replace(d,'join public.mobile_order_pick_results r on r.id=l.result_id',
    'join public.mobile_order_pick_results r on r.id=l.result_id join public.mobile_order_pick_sessions ps on ps.id=r.session_id and ps.picker_name=p_picker');
  execute d;
end $provenance$;

create function mobile_picking_private.category_status(p_branch text,p_date date,p_category text,p_status text,p_picker text)
returns void language sql set search_path='' as $$
  insert into public.mobile_pick_category_status(branch,movement_date,category,status,picker_name)
    values(p_branch,p_date,p_category,p_status,p_picker)
  on conflict(branch,movement_date,category) do update set status=excluded.status,picker_name=excluded.picker_name,
    revision=mobile_pick_category_status.revision+1,updated_at=now()
  where (mobile_pick_category_status.status,mobile_pick_category_status.picker_name) is distinct from (excluded.status,excluded.picker_name)
$$;

create function public.mobile_pick_directory(p_date date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform mobile_picking_private.assert_picker();
  return coalesce((select jsonb_agg(jsonb_build_object('name',s.branch_name,'branch_group',b.branch_group,
    'categories',coalesce((select jsonb_agg(jsonb_build_object('category',c.category,'status',case when c.status='in_process' and not exists(select 1 from mobile_picking_private.category_claims cl where cl.branch=c.branch and cl.movement_date=c.movement_date and cl.category=c.category and cl.active and cl.lease_until>now()) then 'available' else c.status end,'picker_name',c.picker_name))
      from public.mobile_pick_category_status c where c.branch=s.branch_name and c.movement_date=s.run_date),'[]'::jsonb))
    order by lower(s.branch_name)) from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.run_date=p_date and s.status='submitted' and b.is_active is true),'[]'::jsonb);
end $$;

create function public.mobile_pick_category(p_action text,p_branch text,p_date date,p_category text,p_picker text,p_client_id uuid,p_claim_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='10s' set lock_timeout='3s' as $$
declare v_uid uuid:=mobile_picking_private.assert_picker();v mobile_picking_private.category_claims;
  previous text; r record; complete boolean;
begin
  p_picker:=btrim(p_picker);
  if p_client_id is null or p_branch is null or p_date is null or p_category is null or p_category not in ('Medicine','General')
    or nullif(p_picker,'') is null or length(p_picker)>120 or p_action is null or p_action not in ('acquire','heartbeat','release') then
    raise sqlstate '22023' using message='Invalid preparation session.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
  select * into v from mobile_picking_private.category_claims where branch=p_branch and movement_date=p_date and category=p_category for update;
  if p_action='acquire' then
    if not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
      where s.branch_name=p_branch and s.run_date=p_date and s.status='submitted' and b.is_active is true) then
      raise sqlstate 'PT409' using message='This branch has no active submitted order for this date.';
    end if;
    if v.active and v.lease_until>clock_timestamp() and (v.owner_id<>v_uid or v.client_id<>p_client_id or v.picker_name<>p_picker) then
      raise sqlstate 'PT409' using message=p_category||' is In process by '||v.picker_name||'.';
    end if;
    previous:=v.picker_name;
    if v.claim_id is null or not v.active or v.lease_until<=clock_timestamp() then
      insert into mobile_picking_private.category_claims(branch,movement_date,category,client_id,owner_id,picker_name,lease_until)
        values(p_branch,p_date,p_category,p_client_id,v_uid,p_picker,clock_timestamp()+interval '120 seconds')
      on conflict(branch,movement_date,category) do update set claim_id=gen_random_uuid(),client_id=excluded.client_id,
        owner_id=excluded.owner_id,picker_name=excluded.picker_name,active=true,lease_until=excluded.lease_until returning * into v;
      -- Handoff is ownership only: batches, Qty, results, completion order and
      -- original preparer stay intact; revision changes fence delayed clients.
      for r in select * from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date
        and l.category=p_category and l.status<>'released' order by l.item_code for update loop
        insert into mobile_picking_private.events(line_id,actor_id,action,before_state,note)
          values(r.id,v_uid,'category_handoff',mobile_picking_private.line_json(r.id),'From '||r.picker_name||' to '||p_picker);
        update mobile_picking_private.lines set owner_id=v_uid,picker_name=p_picker,revision=revision+1 where id=r.id;
      end loop;
      insert into mobile_picking_private.category_events(branch,movement_date,category,actor_id,picker_name,action,previous_picker)
        values(p_branch,p_date,p_category,v_uid,p_picker,'acquire',previous);
      perform mobile_picking_private.category_status(p_branch,p_date,p_category,'in_process',p_picker);
    else
      update mobile_picking_private.category_claims set lease_until=clock_timestamp()+interval '120 seconds' where claim_id=v.claim_id returning * into v;
    end if;
  else
    if p_claim_id is null or v.claim_id is null or v.claim_id<>p_claim_id or not v.active or v.owner_id<>v_uid or v.client_id<>p_client_id or v.picker_name<>p_picker then
      raise sqlstate 'PT409' using message='Preparation session changed. Reopen the section.';
    end if;
    if p_action='heartbeat' then
      -- One tiny private-row renewal per minute; no broadcast, scan or source read.
      update mobile_picking_private.category_claims set lease_until=clock_timestamp()+interval '120 seconds' where claim_id=v.claim_id returning * into v;
    else
      update mobile_picking_private.category_claims set active=false,lease_until=clock_timestamp() where claim_id=v.claim_id returning * into v;
      select exists(select 1 from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order' and m.qty>0
        and (case when lower(coalesce(m.store_item_classifications,'')) like '%general%' then 'General' else 'Medicine' end)=p_category)
        and not exists(select 1 from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order' and m.qty>0
          and (case when lower(coalesce(m.store_item_classifications,'')) like '%general%' then 'General' else 'Medicine' end)=p_category
          and not exists(select 1 from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date and l.category=p_category
            and l.item_code=m.item_code and l.status in ('submitted','reconciled'))) into complete;
      perform mobile_picking_private.category_status(p_branch,p_date,p_category,case when complete then 'completed' else 'available' end,'');
      insert into mobile_picking_private.category_events(branch,movement_date,category,actor_id,picker_name,action)
        values(p_branch,p_date,p_category,v_uid,p_picker,'release');
    end if;
  end if;
  return jsonb_build_object('claim_id',v.claim_id,'branch',v.branch,'date',v.movement_date,'category',v.category,
    'picker_name',v.picker_name,'active',v.active,'lease_until',v.lease_until);
end $$;

create function mobile_picking_private.assert_category(p_branch text,p_date date,p_category text,p_picker text,p_client uuid,p_claim uuid)
returns void language plpgsql set search_path='' as $$
declare uid uuid:=mobile_picking_private.assert_picker();
begin
  if p_client is null or p_claim is null then raise sqlstate 'PT409' using message='Open the section in the updated picking app first.';end if;
  perform 1 from mobile_picking_private.category_claims c where c.branch=p_branch and c.movement_date=p_date and c.category=p_category
    and c.owner_id=uid and c.client_id=p_client and c.claim_id=p_claim and c.picker_name=btrim(p_picker)
    and c.active and c.lease_until>clock_timestamp() for share;
  if not found then raise sqlstate 'PT409' using message='This section is no longer assigned to this device. Reopen it.';end if;
end $$;

alter function public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) set schema mobile_picking_private;
alter function mobile_picking_private.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) rename to batch_before_category;
create function public.mobile_pick_batch(p_action text,p_branch text,p_date date,p_category text,p_picker text,
  p_item text default null,p_qty numeric default null,p_revision bigint default 0,p_request_id uuid default null,p_barcode text default null,p_returned boolean default false)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='15s' set lock_timeout='5s' as $$
begin
  perform mobile_picking_private.assert_category(p_branch,p_date,p_category,p_picker,
    nullif(current_setting('mobile_picking.client_id',true),'')::uuid,nullif(current_setting('mobile_picking.claim_id',true),'')::uuid);
  return mobile_picking_private.batch_before_category(p_action,p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_request_id,p_barcode,p_returned);
end $$;
create function public.mobile_pick_batch_claimed(p_client_id uuid,p_claim_id uuid,p_action text,p_branch text,p_date date,p_category text,p_picker text,
  p_item text default null,p_qty numeric default null,p_revision bigint default 0,p_request_id uuid default null,p_barcode text default null,p_returned boolean default false)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='15s' set lock_timeout='5s' as $$
begin
  perform set_config('mobile_picking.client_id',p_client_id::text,true);
  perform set_config('mobile_picking.claim_id',p_claim_id::text,true);
  return public.mobile_pick_batch(p_action,p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_request_id,p_barcode,p_returned);
end $$;

-- Presence is a private, date-scoped WebSocket topic. It contains display-only
-- branch/picker names, never lease proofs; authorization stays in the RPCs.
create policy mobile_pick_presence_read on realtime.messages for select to authenticated using(
  extension='presence' and (select realtime.topic()) ~ '^mobile-pick-live:[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  and exists(select 1 from public.app_users where user_id=(select auth.uid()) and is_active is true and lower(btrim(role)) in ('inventory','store'))
);
create policy mobile_pick_presence_write on realtime.messages for insert to authenticated with check(
  extension='presence' and (select realtime.topic()) ~ '^mobile-pick-live:[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  and exists(select 1 from public.app_users where user_id=(select auth.uid()) and is_active is true and lower(btrim(role)) in ('inventory','store'))
);
do $publication$
begin
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mobile_pick_category_status') then
    alter publication supabase_realtime add table public.mobile_pick_category_status;
  end if;
end $publication$;
revoke all on all functions in schema mobile_picking_private from public,anon,authenticated;
revoke all on function public.mobile_pick_directory(date),public.mobile_pick_category(text,text,date,text,text,uuid,uuid),
  public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean),
  public.mobile_pick_batch_claimed(uuid,uuid,text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) from public,anon;
grant execute on function public.mobile_pick_directory(date),public.mobile_pick_category(text,text,date,text,text,uuid,uuid),
  public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean),
  public.mobile_pick_batch_claimed(uuid,uuid,text,text,date,text,text,text,numeric,bigint,uuid,text,boolean) to authenticated;
