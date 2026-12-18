-- Only the approved account may administer Store Picking releases.
insert into app_update_private.admins (user_id)
select id from auth.users where id = '94c7aa76-bc23-40e4-8c9a-f2cb9636c821'
on conflict (user_id) do nothing;

create or replace function app_update_private.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(auth.uid() = '94c7aa76-bc23-40e4-8c9a-f2cb9636c821'::uuid, false)
     and exists (select 1 from app_update_private.admins where user_id = auth.uid());
$$;

-- Both release discovery and issuance of Storage download URLs share this audience.
alter policy app_update_versions_read on public.app_versions
  using ((select app_update_private.is_admin()));

create or replace function app_update_private.can_download(p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select app_update_private.is_admin() and exists (
    select 1 from public.app_versions where apk_storage_path = p_path
  );
$$;

create function public.can_manage_store_app_updates()
returns boolean language sql stable security invoker set search_path = '' as $$
  select app_update_private.is_admin();
$$;
revoke all on function public.can_manage_store_app_updates() from public, anon, service_role;
grant execute on function public.can_manage_store_app_updates() to authenticated;

alter table app_update_private.audit drop constraint audit_action_check;
alter table app_update_private.audit add constraint audit_action_check
  check (action in ('draft','publish','disable','policy_required','policy_optional'));

create function public.set_store_app_update_policy(p_code integer, p_required boolean)
returns public.app_versions language plpgsql security definer set search_path = '' as $$
declare
  release public.app_versions;
begin
  if not app_update_private.is_admin() then
    raise exception 'Release administrator required' using errcode = '42501';
  end if;
  if p_required is null then
    raise exception 'Select optional or required';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('store-picking-app-versions',0));
  select * into release from public.app_versions
    where application_id = 'com.alainpharmacy.mobile_order_picking'
      and platform = 'android' and version_code = p_code
      and release_status in ('draft','published');
  if release.id is null then
    raise exception 'Release is unavailable';
  end if;
  if release.force_update is distinct from p_required then
    update public.app_versions set force_update = p_required, updated_at = clock_timestamp()
      where id = release.id returning * into release;
    insert into app_update_private.audit(release_id,actor,action)
      values (release.id,auth.uid(),case when p_required then 'policy_required' else 'policy_optional' end);
  end if;
  return release;
end;
$$;
revoke all on function public.set_store_app_update_policy(integer,boolean) from public, anon, service_role;
grant execute on function public.set_store_app_update_policy(integer,boolean) to authenticated;
