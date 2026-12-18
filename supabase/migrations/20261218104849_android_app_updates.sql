create schema app_update_private;
revoke all on schema app_update_private from public;
grant usage on schema app_update_private to authenticated;

create table app_update_private.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);
alter table app_update_private.admins enable row level security;

create function app_update_private.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app_update_private.admins where user_id = auth.uid());
$$;
revoke all on function app_update_private.is_admin() from public;
grant execute on function app_update_private.is_admin() to authenticated;

create table public.app_versions (
  id uuid primary key default gen_random_uuid(),
  application_id text not null check (application_id = 'com.alainpharmacy.mobile_order_picking'),
  platform text not null default 'android' check (platform = 'android'),
  version_code integer not null check (version_code between 1 and 2100000000),
  version_name text not null check (length(btrim(version_name)) between 1 and 80),
  minimum_supported_version_code integer not null,
  min_sdk integer not null check (min_sdk >= 24),
  max_sdk integer check (max_sdk >= min_sdk),
  abis text[] not null check (cardinality(abis) between 1 and 4 and
    abis <@ array['arm64-v8a','armeabi-v7a','x86','x86_64']::text[]),
  apk_storage_path text not null unique,
  apk_file_size bigint not null check (apk_file_size between 1 and 209715200),
  apk_sha256 text not null check (apk_sha256 ~ '^[0-9a-f]{64}$'),
  signer_sha256 text not null check (signer_sha256 = '5b5d2a41735d4b4f8a59c704f9b2778a9ac45028d70a328a3e8c44f6e77a735d'),
  release_notes text not null default '' check (length(release_notes) <= 4000),
  force_update boolean not null default false,
  release_status text not null default 'draft' check (release_status in ('draft','published','disabled')),
  is_active boolean generated always as (release_status = 'published') stored,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid not null,
  unique (application_id, platform, version_code),
  check (minimum_supported_version_code between 1 and version_code),
  check (apk_storage_path = application_id || '/' || version_code::text || '/' || apk_sha256 || '.apk'),
  check ((release_status = 'draft') = (published_at is null))
);
alter table public.app_versions enable row level security;
revoke all on public.app_versions from public, anon, authenticated, service_role;
grant select on public.app_versions to authenticated;
create index app_versions_live on public.app_versions (application_id, version_code desc) where is_active;
create policy app_update_versions_read on public.app_versions for select to authenticated
  using (is_active or (select app_update_private.is_admin()));

create table app_update_private.audit (
  id bigint generated always as identity primary key,
  release_id uuid not null references public.app_versions(id),
  actor uuid not null,
  action text not null check (action in ('draft','publish','disable')),
  occurred_at timestamptz not null default clock_timestamp()
);
alter table app_update_private.audit enable row level security;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('app-updates','app-updates',false,209715200,array['application/vnd.android.package-archive']);

create function app_update_private.can_download(p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.app_versions v where v.apk_storage_path = p_path
      and (v.is_active or app_update_private.is_admin())
  );
$$;
create function app_update_private.can_upload(p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and app_update_private.is_admin() and exists (
    select 1 from public.app_versions v where v.apk_storage_path = p_path and v.release_status = 'draft'
  );
$$;
revoke all on function app_update_private.can_download(text), app_update_private.can_upload(text) from public;
grant execute on function app_update_private.can_download(text), app_update_private.can_upload(text) to anon, authenticated;

create policy app_update_storage_download on storage.objects for select to authenticated
  using (bucket_id = 'app-updates' and app_update_private.can_download(name));
create policy app_update_storage_create on storage.objects for insert to authenticated
  with check (bucket_id = 'app-updates' and app_update_private.can_upload(name));
-- Restrictive policies also protect this bucket from broader pre-existing
-- storage policies. The service role stays a trusted infrastructure identity.
create policy app_update_private_read on storage.objects as restrictive for select to public
  using (bucket_id <> 'app-updates' or app_update_private.can_download(name));
create policy app_update_private_create on storage.objects as restrictive for insert to public
  with check (bucket_id <> 'app-updates' or app_update_private.can_upload(name));
create policy app_update_immutable_update on storage.objects as restrictive for update to public
  using (bucket_id <> 'app-updates') with check (bucket_id <> 'app-updates');
create policy app_update_immutable_delete on storage.objects as restrictive for delete to public
  using (bucket_id <> 'app-updates');

create function public.manage_app_update(p_action text, p_code integer, p_release jsonb default '{}'::jsonb)
returns public.app_versions language plpgsql security definer set search_path = '' as $$
declare
  release public.app_versions;
  object_size text;
begin
  if auth.uid() is null or not app_update_private.is_admin() then
    raise exception 'Release administrator required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('store-picking-app-versions',0));
  select * into release from public.app_versions
    where application_id = 'com.alainpharmacy.mobile_order_picking' and version_code = p_code;
  if p_action = 'draft' then
    if release.id is not null then
      raise exception 'Version code already exists';
    end if;
    insert into public.app_versions (
      application_id,version_code,version_name,minimum_supported_version_code,min_sdk,max_sdk,abis,
      apk_storage_path,apk_file_size,apk_sha256,signer_sha256,release_notes,force_update,created_by
    ) values (
      'com.alainpharmacy.mobile_order_picking',p_code,p_release->>'version_name',
      (p_release->>'minimum_supported_version_code')::integer,(p_release->>'min_sdk')::integer,
      (p_release->>'max_sdk')::integer,array(select jsonb_array_elements_text(p_release->'abis')),
      'com.alainpharmacy.mobile_order_picking/' || p_code::text || '/' || (p_release->>'apk_sha256') || '.apk',
      (p_release->>'apk_file_size')::bigint,p_release->>'apk_sha256',p_release->>'signer_sha256',
      coalesce(p_release->>'release_notes',''),coalesce((p_release->>'force_update')::boolean,false),auth.uid()
    ) returning * into release;
  elsif p_action = 'publish' and release.release_status = 'draft' then
    if exists (select 1 from public.app_versions where published_at is not null and version_code >= p_code) then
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
revoke all on function public.manage_app_update(text,integer,jsonb) from public, anon, service_role;
grant execute on function public.manage_app_update(text,integer,jsonb) to authenticated;
