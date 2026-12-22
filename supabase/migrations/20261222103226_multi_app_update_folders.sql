-- Apply the existing three-published-APK retention rule independently to every
-- registered application and platform. New applications require no retention list.
create or replace function app_update_private.queue_old_apks()
returns void language plpgsql security definer set search_path='' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('store-picking-app-versions',0));
  insert into app_update_private.apk_cleanup(release_id)
    select ranked.id from (
      select id,row_number() over (
        partition by application_id,platform order by version_code desc
      ) as position
      from public.app_versions where published_at is not null
    ) ranked where ranked.position > 3
    on conflict do nothing;
  update public.app_versions v set release_status='disabled',updated_at=clock_timestamp()
    where v.release_status='published' and exists (
      select 1 from app_update_private.apk_cleanup q where q.release_id=v.id);
  perform app_update_private.request_apk_cleanup();
end;
$$;
revoke all on function app_update_private.queue_old_apks() from public,anon,authenticated,service_role;
select app_update_private.queue_old_apks();
