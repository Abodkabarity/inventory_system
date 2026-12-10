-- Durable, read-only completion metadata for mobile picking and future Store UI.
set local lock_timeout='5s';
set local statement_timeout='60s';
-- Existing branch/item index scanned years of a branch for each upload.
-- Bound this read to one order day without changing any source/calculation.
create index mobile_pick_completion_order_idx on public.product_movement_history(branch,movement_date,item_code)
  include(qty,store_item_classifications) where movement_type='daily_order';
alter table public.mobile_pick_category_status
  add column is_completed boolean not null default false,
  add column is_partially_completed boolean not null default false,
  add column required_items integer not null default 0,
  add column completed_at timestamptz,
  add column completed_by text;
create table public.mobile_pick_branch_completion (
  branch text not null,movement_date date not null,
  medicine_required integer not null,general_required integer not null,
  medicine_completed boolean not null,general_completed boolean not null,
  medicine_partially_completed boolean not null,general_partially_completed boolean not null,
  fully_completed boolean not null,
  completion_status text not null check(completion_status in ('pending','partial_medicine','partial_general','partial_both','medicine_completed','general_completed','fully_completed')),
  completed_at timestamptz,completed_by text,
  revision bigint not null default 1,updated_at timestamptz not null default now(),
  primary key(branch,movement_date)
);
alter table public.mobile_pick_branch_completion enable row level security;
revoke all on public.mobile_pick_branch_completion from public,anon,authenticated;
grant select on public.mobile_pick_branch_completion to authenticated;
create policy mobile_pick_branch_completion_read on public.mobile_pick_branch_completion for select to authenticated using(
  exists(select 1 from public.app_users u where u.user_id=(select auth.uid()) and u.is_active is true and lower(btrim(u.role)) in ('inventory','store'))
);

create function mobile_picking_private.refresh_completion(p_branch text,p_date date,p_picker text default '')
returns void language plpgsql set search_path='' as $$
declare m_total integer;g_total integer;m_done integer;g_done integer;
  m_complete boolean;g_complete boolean;m_partial boolean;g_partial boolean;all_complete boolean;summary text;r record;v_claim mobile_picking_private.category_claims;
begin
  -- Serialize metadata only, independently of per-SKU stock allocation.
  perform pg_advisory_xact_lock(hashtextextended('mobile-completion:'||p_branch||':'||p_date,0));
  with orders as (
    select m.item_code,sum(greatest(m.qty,0)) expected_qty,
      case when lower(coalesce(nullif(btrim((select d.store_item_classifications from public.daily_order d
        where d.branch=p_branch and d.run_date=p_date and d.item_code=m.item_code limit 1)),''),min(m.store_item_classifications),''))
        like '%general%' then 'General' else 'Medicine' end category
    from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order'
    group by m.item_code having sum(greatest(m.qty,0))>0
  ),checked as (
    select o.category,exists(select 1 from mobile_picking_private.lines l
      where l.branch=p_branch and l.movement_date=p_date and l.category=o.category and l.item_code=o.item_code
      and l.expected_qty=o.expected_qty and l.status in ('submitted','reconciled') and l.result_id is not null) uploaded
    from orders o
  ) select count(*) filter(where category='Medicine'),count(*) filter(where category='General'),
    count(*) filter(where category='Medicine' and uploaded),count(*) filter(where category='General' and uploaded)
    into m_total,g_total,m_done,g_done from checked;
  m_complete:=m_total>0 and m_done=m_total;g_complete:=g_total>0 and g_done=g_total;
  m_partial:=m_done>0 and m_done<m_total;g_partial:=g_done>0 and g_done<g_total;
  all_complete:=m_total+g_total>0 and m_done+g_done=m_total+g_total;
  summary:=case when all_complete then 'fully_completed' when m_complete then 'medicine_completed'
    when g_complete then 'general_completed' when m_partial and g_partial then 'partial_both'
    when m_partial then 'partial_medicine' when g_partial then 'partial_general' else 'pending' end;
  for r in select 'Medicine' category,m_total total,m_complete complete,m_partial partial union all select 'General',g_total,g_complete,g_partial loop
    select * into v_claim from mobile_picking_private.category_claims
      where branch=p_branch and movement_date=p_date and category=r.category and active and lease_until>clock_timestamp();
    insert into public.mobile_pick_category_status(branch,movement_date,category,status,picker_name,is_completed,is_partially_completed,required_items,completed_at,completed_by)
      values(p_branch,p_date,r.category,case when r.complete then 'completed' when v_claim.claim_id is not null then 'in_process' else 'available' end,
        case when r.complete then '' else coalesce(v_claim.picker_name,'') end,r.complete,r.partial,r.total,
        case when r.complete then clock_timestamp() end,case when r.complete then nullif(p_picker,'') end)
    on conflict(branch,movement_date,category) do update set
      status=excluded.status,picker_name=excluded.picker_name,is_completed=excluded.is_completed,is_partially_completed=excluded.is_partially_completed,required_items=excluded.required_items,
      completed_at=case when excluded.is_completed then coalesce(mobile_pick_category_status.completed_at,excluded.completed_at) end,
      completed_by=case when excluded.is_completed then coalesce(mobile_pick_category_status.completed_by,excluded.completed_by) end,
      revision=mobile_pick_category_status.revision+1,updated_at=now()
    where (mobile_pick_category_status.status,mobile_pick_category_status.picker_name,mobile_pick_category_status.is_completed,mobile_pick_category_status.is_partially_completed,mobile_pick_category_status.required_items)
      is distinct from (excluded.status,excluded.picker_name,excluded.is_completed,excluded.is_partially_completed,excluded.required_items);
  end loop;
  insert into public.mobile_pick_branch_completion(branch,movement_date,medicine_required,general_required,medicine_completed,general_completed,
    medicine_partially_completed,general_partially_completed,fully_completed,completion_status,completed_at,completed_by)
    values(p_branch,p_date,m_total,g_total,m_complete,g_complete,m_partial,g_partial,all_complete,summary,
      case when all_complete then clock_timestamp() end,case when all_complete then nullif(p_picker,'') end)
  on conflict(branch,movement_date) do update set
    medicine_required=excluded.medicine_required,general_required=excluded.general_required,
    medicine_completed=excluded.medicine_completed,general_completed=excluded.general_completed,
    medicine_partially_completed=excluded.medicine_partially_completed,general_partially_completed=excluded.general_partially_completed,
    fully_completed=excluded.fully_completed,completion_status=excluded.completion_status,
    completed_at=case when excluded.fully_completed then coalesce(mobile_pick_branch_completion.completed_at,excluded.completed_at) end,
    completed_by=case when excluded.fully_completed then coalesce(mobile_pick_branch_completion.completed_by,excluded.completed_by) end,
    revision=mobile_pick_branch_completion.revision+1,updated_at=now()
  where (mobile_pick_branch_completion.medicine_required,mobile_pick_branch_completion.general_required,
    mobile_pick_branch_completion.medicine_completed,mobile_pick_branch_completion.general_completed,mobile_pick_branch_completion.medicine_partially_completed,mobile_pick_branch_completion.general_partially_completed,mobile_pick_branch_completion.fully_completed)
    is distinct from (excluded.medicine_required,excluded.general_required,excluded.medicine_completed,excluded.general_completed,excluded.medicine_partially_completed,excluded.general_partially_completed,excluded.fully_completed);
end $$;

create function mobile_picking_private.after_upload_completion() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  perform mobile_picking_private.refresh_completion(new.branch,new.movement_date,new.picker_name);
  return new;
end $$;
create trigger mobile_pick_after_upload_completion after update of status on mobile_picking_private.lines for each row
  when(new.status in ('submitted','reconciled') and old.status not in ('submitted','reconciled'))
  execute function mobile_picking_private.after_upload_completion();

-- Keep a completed category completed when it is reopened for read-only review.
create or replace function mobile_picking_private.category_status(p_branch text,p_date date,p_category text,p_status text,p_picker text)
returns void language sql set search_path='' as $$
  insert into public.mobile_pick_category_status(branch,movement_date,category,status,picker_name)
    values(p_branch,p_date,p_category,case when p_status='completed' then 'available' else p_status end,p_picker)
  on conflict(branch,movement_date,category) do update set
    status=case when mobile_pick_category_status.is_completed then 'completed' else excluded.status end,
    picker_name=case when mobile_pick_category_status.is_completed then '' else excluded.picker_name end,
    revision=mobile_pick_category_status.revision+1,updated_at=now()
  where (mobile_pick_category_status.status,mobile_pick_category_status.picker_name) is distinct from
    (case when mobile_pick_category_status.is_completed then 'completed' else excluded.status end,
     case when mobile_pick_category_status.is_completed then '' else excluded.picker_name end)
$$;

-- Runs after the existing submission-to-movement synchronizer; changes no source.
create function mobile_picking_private.after_submission_completion() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from public.mobile_pick_branch_completion where branch=new.branch_name and movement_date=new.run_date) then
    perform mobile_picking_private.refresh_completion(new.branch_name,new.run_date,'');
  end if;
  return new;
end $$;
create trigger zz_mobile_pick_submission_completion after insert or update of status on public.order_submissions for each row
  when(new.status='submitted') execute function mobile_picking_private.after_submission_completion();

create or replace function public.mobile_pick_directory(p_date date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform mobile_picking_private.assert_picker();
  return coalesce((select jsonb_agg(jsonb_build_object('name',s.branch_name,'branch_group',b.branch_group,
    'completion_status',coalesce(bc.completion_status,'pending'),'fully_completed',coalesce(bc.fully_completed,false),
    'completed_at',bc.completed_at,'categories',coalesce((select jsonb_agg(jsonb_build_object(
      'category',c.category,'status',case when c.is_completed then 'completed'
        when c.status='completed' then 'available'
        when c.status='in_process' and not exists(select 1 from mobile_picking_private.category_claims cl where cl.branch=c.branch
          and cl.movement_date=c.movement_date and cl.category=c.category and cl.active and cl.lease_until>now()) then 'available' else c.status end,
      'picker_name',c.picker_name,'is_completed',c.is_completed,'is_partially_completed',c.is_partially_completed,'required_items',c.required_items,'completed_at',c.completed_at,'completed_by',c.completed_by))
      from public.mobile_pick_category_status c where c.branch=s.branch_name and c.movement_date=s.run_date),'[]'::jsonb)) order by lower(s.branch_name))
    from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    left join public.mobile_pick_branch_completion bc on bc.branch=s.branch_name and bc.movement_date=s.run_date
    where s.run_date=p_date and s.status='submitted' and b.is_active is true),'[]'::jsonb);
end $$;

-- Backfill only existing mobile workspaces, never scan all branches/history.
do $backfill$
declare r record;
begin
  for r in select distinct branch,movement_date from mobile_picking_private.lines where status in ('submitted','reconciled') loop
    perform mobile_picking_private.refresh_completion(r.branch,r.movement_date,'');
  end loop;
end $backfill$;
revoke all on function mobile_picking_private.refresh_completion(text,date,text),
  mobile_picking_private.after_upload_completion(),mobile_picking_private.after_submission_completion() from public,anon,authenticated;
revoke all on function public.mobile_pick_directory(date) from public,anon;
grant execute on function public.mobile_pick_directory(date) to authenticated;
