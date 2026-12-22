-- Application identities are enrolled by the existing release administrator.
create table public.app_update_applications (
 application_id text primary key check(application_id ~ '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$'),
 display_name text not null check(length(btrim(display_name)) between 1 and 80),
 signer_sha256 text not null check(signer_sha256 ~ '^[0-9a-f]{64}$'),
 signing_key_sha256 text not null check(signing_key_sha256 ~ '^[0-9a-f]{64}$'),
 created_at timestamptz not null default now()
);
alter table public.app_update_applications enable row level security;
revoke all on public.app_update_applications from public,anon,authenticated,service_role;
grant select on public.app_update_applications to authenticated;
create policy app_update_applications_read on public.app_update_applications for select to authenticated
 using ((select app_update_private.is_admin()));
insert into public.app_update_applications(application_id,display_name,signer_sha256,signing_key_sha256)
values('com.alainpharmacy.mobile_order_picking','Store Picking',
 '5b5d2a41735d4b4f8a59c704f9b2778a9ac45028d70a328a3e8c44f6e77a735d',
 '1d518b96623f15245bf615b0f288ce4b516b016a5122db4868b629413eb856d2');

alter table public.app_versions alter column force_update set default true;
alter table public.app_versions drop constraint app_versions_application_id_check;
alter table public.app_versions drop constraint app_versions_signer_sha256_check;
alter table public.app_versions add constraint app_versions_application_id_fkey
 foreign key(application_id) references public.app_update_applications(application_id);
create function app_update_private.guard_application_signer()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.app_update_applications a
  where a.application_id=new.application_id and a.signer_sha256=new.signer_sha256) then
  raise exception 'APK signing certificate does not match this application';
 end if;
 return new;
end;
$$;
revoke all on function app_update_private.guard_application_signer() from public,anon,authenticated,service_role;
create trigger app_update_application_signer before insert or update of application_id,signer_sha256 on public.app_versions
 for each row execute function app_update_private.guard_application_signer();

create function public.register_update_application(p_application text,p_name text,p_signer text,p_signing_key text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not app_update_private.is_admin() then raise exception 'Release administrator required' using errcode='42501'; end if;
 insert into public.app_update_applications(application_id,display_name,signer_sha256,signing_key_sha256)
 values(p_application,btrim(p_name),p_signer,p_signing_key);
end;
$$;
revoke all on function public.register_update_application(text,text,text,text) from public,anon,service_role;
grant execute on function public.register_update_application(text,text,text,text) to authenticated;

create function public.manage_application_update(p_application text,p_action text, p_code integer, p_release jsonb default '{}'::jsonb)
returns public.app_versions language plpgsql security definer set search_path = '' as $$
declare
  release public.app_versions;
  object_size text;
begin
  if auth.uid() is null or not app_update_private.is_admin() then
    raise exception 'Release administrator required' using errcode = '42501';
  end if;
  if not exists(select 1 from public.app_update_applications where application_id=p_application) then raise exception 'Select a registered application'; end if;
  perform pg_advisory_xact_lock(hashtextextended('store-picking-app-versions',0));
  select * into release from public.app_versions
    where application_id = p_application and version_code = p_code;
  if p_action = 'draft' then
    if release.id is not null then
      raise exception 'Version code already exists';
    end if;
    insert into public.app_versions (
      application_id,version_code,version_name,minimum_supported_version_code,min_sdk,max_sdk,abis,
      apk_storage_path,apk_file_size,apk_sha256,signer_sha256,release_notes,force_update,created_by
    ) values (
      p_application,p_code,p_release->>'version_name',
      (p_release->>'minimum_supported_version_code')::integer,(p_release->>'min_sdk')::integer,
      (p_release->>'max_sdk')::integer,array(select jsonb_array_elements_text(p_release->'abis')),
      p_application || '/' || p_code::text || '/' || (p_release->>'apk_sha256') || '.apk',
      (p_release->>'apk_file_size')::bigint,p_release->>'apk_sha256',p_release->>'signer_sha256',
      coalesce(p_release->>'release_notes',''),coalesce((p_release->>'force_update')::boolean,true),auth.uid()
    ) returning * into release;
  elsif p_action = 'publish' and release.release_status = 'draft' then
    if exists (select 1 from public.app_versions where application_id=p_application and platform='android' and published_at is not null and version_code >= p_code) then
      raise exception 'Publish a higher version code';
    end if;
    select metadata->>'size' into object_size from storage.objects
      where bucket_id = 'app-updates' and name = release.apk_storage_path;
    if object_size is distinct from release.apk_file_size::text then
      raise exception 'APK object missing or size does not match';
    end if;
    update public.app_versions set release_status='published',published_at=clock_timestamp(),
      updated_at=clock_timestamp() where id=release.id returning * into release;
  elsif p_action = 'disable' and release.release_status = 'published' then
    update public.app_versions set release_status='disabled',updated_at=clock_timestamp()
      where id=release.id returning * into release;
  elsif (p_action = 'publish' and release.release_status = 'published')
      or (p_action = 'disable' and release.release_status = 'disabled') then
    return release;
  else
    raise exception 'Invalid release or transition';
  end if;
  insert into app_update_private.audit(release_id,actor,action) values (release.id,auth.uid(),p_action);
  return release;
end;
$$;

revoke all on function public.manage_application_update(text,text,integer,jsonb) from public,anon,service_role;
grant execute on function public.manage_application_update(text,text,integer,jsonb) to authenticated;
create or replace function public.manage_app_update(p_action text,p_code integer,p_release jsonb default '{}'::jsonb)
returns public.app_versions language sql security invoker set search_path='' as $$
 select public.manage_application_update('com.alainpharmacy.mobile_order_picking',p_action,p_code,p_release);
$$;
create function public.set_application_update_policy(p_application text,p_code integer, p_required boolean)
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
    where application_id = p_application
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

revoke all on function public.set_application_update_policy(text,integer,boolean) from public,anon,service_role;
grant execute on function public.set_application_update_policy(text,integer,boolean) to authenticated;
create or replace function public.set_store_app_update_policy(p_code integer,p_required boolean)
returns public.app_versions language sql security invoker set search_path='' as $$
 select public.set_application_update_policy('com.alainpharmacy.mobile_order_picking',p_code,p_required);
$$;
