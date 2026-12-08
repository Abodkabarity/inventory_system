-- Installed 2026-12-01 after explicit approval to activate project deletion/Undo.
-- Keep the installed workspace/receipts unchanged around the new two actions.
do $upgrade$
declare definition text; replacement text;
begin
  if to_regprocedure('branch_near_expiry_private.workspace_before_project_removal_20261201(text,text,jsonb)') is not null then
    raise exception 'Near Expiry project removal is already installed';
  end if;
  definition := pg_get_functiondef('branch_near_expiry_private.workspace_base_20261130(text,text,jsonb)'::regprocedure);
  replacement := replace(definition, 'FUNCTION branch_near_expiry_private.workspace_base_20261130(',
    'FUNCTION branch_near_expiry_private.workspace_before_project_removal_20261201(');
  if replacement=definition then raise exception 'Unexpected Near Expiry workspace definition'; end if;
  execute replacement;
end;
$upgrade$;
revoke all on function branch_near_expiry_private.workspace_before_project_removal_20261201(text,text,jsonb)
  from public, anon, authenticated;

create table branch_near_expiry_private.project_removals (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null,
  branch_name text not null,
  month date not null check (extract(day from month)=1),
  actor uuid not null,
  project_name text not null,
  previous_status text not null check (previous_status in ('draft','submitted','approved','closed','imported')),
  archived_updated_at timestamptz not null,
  product_count bigint not null check (product_count>=0),
  entry_count bigint not null check (entry_count>=0),
  removed_at timestamptz not null default now(),
  restored_at timestamptz
);
alter table branch_near_expiry_private.project_removals enable row level security;
revoke all on branch_near_expiry_private.project_removals from public, anon, authenticated;
create unique index branch_expiry_project_removal_active
  on branch_near_expiry_private.project_removals(project_id) where restored_at is null;
create index branch_expiry_project_removal_undo
  on branch_near_expiry_private.project_removals(branch_name,month,actor,removed_at desc,id)
  where restored_at is null;

-- Only restoring the private removal record first can reopen a deleted project.
-- Old scanner/table upserts cannot silently resurrect it or change its items.
create function branch_near_expiry_private.guard_removed_project()
returns trigger language plpgsql security definer set search_path = '' as $function$
declare old_doc jsonb; new_doc jsonb; old_id uuid; new_id uuid; ctx record;
begin
  if TG_OP<>'INSERT' then old_doc:=to_jsonb(old); end if;
  if TG_OP<>'DELETE' then new_doc:=to_jsonb(new); end if;
  if TG_TABLE_NAME='stock_take_sessions' then
    old_id:=(old_doc->>'id')::uuid; new_id:=(new_doc->>'id')::uuid;
    for ctx in
      select distinct d->>'branch_name' as branch_name,
        branch_near_expiry_private.period((d->>'source_created_at')::timestamptz,(d->>'created_at')::timestamptz) as month
      from (values(old_doc),(new_doc)) docs(d)
      where d->>'source_kind'='near_expiry' and d->>'branch_name' is not null
      order by 1,2
    loop
      perform branch_near_expiry_private.lock_month(ctx.branch_name,ctx.month);
    end loop;
  else
    old_id:=(old_doc->>'session_id')::uuid; new_id:=(new_doc->>'session_id')::uuid;
    for ctx in
      select distinct s.branch_name,
        branch_near_expiry_private.period(s.source_created_at,s.created_at) as month
      from public.stock_take_sessions s where s.id in (old_id,new_id) and s.source_kind='near_expiry'
      order by 1,2
    loop
      perform branch_near_expiry_private.lock_month(ctx.branch_name,ctx.month);
    end loop;
  end if;
  if exists(select 1 from branch_near_expiry_private.project_removals
    where project_id in (old_id,new_id) and restored_at is null) then
    raise exception 'This Near Expiry project was deleted. Refresh before continuing.' using errcode='55000';
  end if;
  if TG_OP='DELETE' then return old; end if;
  return new;
end;
$function$;
revoke all on function branch_near_expiry_private.guard_removed_project() from public, anon, authenticated;
create trigger branch_expiry_removed_project_sessions
  before insert or update or delete on public.stock_take_sessions
  for each row execute function branch_near_expiry_private.guard_removed_project();
create trigger branch_expiry_removed_project_items
  before insert or update or delete on public.stock_take_near_expiry_items
  for each row execute function branch_near_expiry_private.guard_removed_project();

create or replace function branch_near_expiry_private.workspace_base_20261130(
  p_branch text, p_action text, p_payload jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  -- Matches the existing, explicitly requested historical editing trial.
  -- Restore false together with the original workspace/client trial policy.
  allow_history_editing_for_testing constant boolean := true;
  actor_id uuid := auth.uid();
  current_month date := date_trunc('month',now() at time zone 'Asia/Dubai')::date;
  requested_month date := coalesce((p_payload->>'month')::date,current_month);
  project public.stock_take_sessions%rowtype;
  removal branch_near_expiry_private.project_removals%rowtype;
  current_revision bigint; product_count bigint; entry_count bigint;
  archived_version timestamptz; result jsonb; undo jsonb; versioned_projects jsonb;
begin
  if actor_id is null or stock_take_private.can_access_branch(p_branch) is not true
    or coalesce(stock_take_private.current_user_role(),'') not in ('branch','store','inventory','zone_manager') then
    raise insufficient_privilege using message='Near Expiry branch access denied';
  end if;
  if p_action not in ('delete_project','restore_project') then
    result:=branch_near_expiry_private.workspace_before_project_removal_20261201(p_branch,p_action,p_payload);
    if p_action='load' then
      select coalesce(jsonb_agg(p.doc || jsonb_build_object('updated_at',s.updated_at)
        order by p.ordinality),'[]'::jsonb) into versioned_projects
        from jsonb_array_elements(result->'projects') with ordinality p(doc,ordinality)
        join public.stock_take_sessions s on s.id=(p.doc->>'id')::uuid
        where s.branch_name=p_branch and s.source_kind='near_expiry' and s.status<>'archived'
          and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month;
      if result->>'confirmed_at' is null then
        select jsonb_build_object('id',d.id,'project_id',d.project_id,'name',d.project_name,
          'product_count',d.product_count,'entry_count',d.entry_count,'removed_at',d.removed_at)
          into undo
          from branch_near_expiry_private.project_removals d
          join public.stock_take_sessions s on s.id=d.project_id
          where d.branch_name=p_branch and d.month=requested_month and d.actor=actor_id
            and d.restored_at is null and s.status='archived'
            and s.branch_name=p_branch and s.source_kind='near_expiry'
            and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month
            and s.updated_at=d.archived_updated_at
          order by d.removed_at desc,d.id limit 1;
      end if;
      result:=result || jsonb_build_object('projects',versioned_projects,
        'project_delete_ready',true,'project_undo',undo);
    end if;
    return result;
  end if;
  if requested_month<>date_trunc('month',requested_month)::date or requested_month>current_month
    or (requested_month<>current_month and not allow_history_editing_for_testing) then
    raise exception 'Select an editable review month.';
  end if;
  perform branch_near_expiry_private.lock_month(p_branch,requested_month);
  select revision into current_revision from branch_near_expiry_private.months
    where branch_name=p_branch and month=requested_month;
  if current_revision is distinct from (p_payload->>'revision')::bigint then
    raise exception 'The project changed on another device. Refresh before deleting or restoring it.' using errcode='PT409';
  end if;
  if p_action='delete_project' then
    select s.* into project from public.stock_take_sessions s
      where s.id=(p_payload->>'id')::uuid and s.branch_name=p_branch
        and s.source_kind='near_expiry' and s.status<>'archived'
        and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month;
    if not found then raise exception 'This project is no longer available. Refresh.' using errcode='PT409'; end if;
    if not (p_payload ? 'expected_updated_at')
      or project.updated_at is distinct from (p_payload->>'expected_updated_at')::timestamptz then
      raise exception 'This project changed on another device. Refresh before deleting it.' using errcode='PT409';
    end if;
    select count(distinct i.item_code),count(*) into product_count,entry_count
      from public.stock_take_near_expiry_items i where i.session_id=project.id and i.deleted_at is null;
    update public.stock_take_sessions set status='archived' where id=project.id returning updated_at into archived_version;
    insert into branch_near_expiry_private.project_removals
      (project_id,branch_name,month,actor,project_name,previous_status,archived_updated_at,product_count,entry_count)
      values(project.id,p_branch,requested_month,actor_id,project.name,project.status,archived_version,product_count,entry_count)
      returning * into removal;
  else
    select d.* into removal from branch_near_expiry_private.project_removals d
      where d.id=(p_payload->>'archive_id')::uuid and d.branch_name=p_branch
        and d.month=requested_month and d.actor=actor_id and d.restored_at is null;
    if not found then raise exception 'Undo is no longer available for this project. Refresh.' using errcode='PT409'; end if;
    select s.* into project from public.stock_take_sessions s
      where s.id=removal.project_id and s.branch_name=p_branch and s.source_kind='near_expiry'
        and s.status='archived' and s.updated_at=removal.archived_updated_at
        and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month;
    if not found then raise exception 'This project changed. Refresh before using Undo.' using errcode='PT409'; end if;
    update branch_near_expiry_private.project_removals set restored_at=now() where id=removal.id;
    update public.stock_take_sessions set status=removal.previous_status where id=project.id;
  end if;
  insert into branch_near_expiry_private.audit(branch_name,month,action,before_data,after_data)
    values(p_branch,requested_month,p_action,to_jsonb(project),
      jsonb_build_object('archive_id',removal.id,'project_id',project.id,
        'product_count',removal.product_count,'entry_count',removal.entry_count));
  return jsonb_build_object('ok',true,'archive_id',removal.id,'project_id',project.id);
end;
$function$;
revoke all on function branch_near_expiry_private.workspace_base_20261130(text,text,jsonb)
  from public, anon, authenticated;
