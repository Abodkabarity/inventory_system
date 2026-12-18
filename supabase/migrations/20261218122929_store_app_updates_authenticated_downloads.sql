-- Every signed-in Store Picking user can see and download published releases.
-- Draft visibility, uploads and release management still require the administrator.
alter policy app_update_versions_read on public.app_versions
  using (is_active or (select app_update_private.is_admin()));

create or replace function app_update_private.can_download(p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1
    from public.app_versions v
    where v.apk_storage_path = p_path
      and (v.is_active or app_update_private.is_admin())
  );
$$;
