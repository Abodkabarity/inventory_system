-- APK files retain the newest three successfully published versions.
-- File removal uses the Storage API. Release history remains available.
create table app_update_private.apk_cleanup (
  release_id uuid primary key references public.app_versions(id),
  requested_at timestamptz not null default clock_timestamp(),
  deleted_at timestamptz
);
alter table app_update_private.apk_cleanup enable row level security;
revoke all on app_update_private.apk_cleanup from public,anon,authenticated,service_role;

select vault.create_secret(gen_random_uuid()::text || gen_random_uuid()::text,
  'app_update_retention_worker_token');

create function app_update_private.request_apk_cleanup()
returns void language plpgsql security definer set search_path='' as $$
declare worker_token text;
begin
  if not exists(select 1 from app_update_private.apk_cleanup where deleted_at is null) then return; end if;
  select decrypted_secret into strict worker_token from vault.decrypted_secrets
    where name='app_update_retention_worker_token';
  perform net.http_post(
    url := 'https://rzvxjkbraufqbfhvftcy.supabase.co/functions/v1/app-update-retention',
    headers := jsonb_build_object('Content-Type','application/json','x-worker-token',worker_token),
    body := '{}'::jsonb, timeout_milliseconds := 15000);
end;
$$;
revoke all on function app_update_private.request_apk_cleanup() from public,anon,authenticated,service_role;

create function app_update_private.queue_old_apks()
returns void language plpgsql security definer set search_path='' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('store-picking-app-versions',0));
  insert into app_update_private.apk_cleanup(release_id)
    select id from public.app_versions
    where application_id='com.alainpharmacy.mobile_order_picking' and platform='android'
      and published_at is not null
    order by version_code desc offset 3
    on conflict do nothing;
  update public.app_versions v set release_status='disabled',updated_at=clock_timestamp()
    where v.release_status='published' and exists (
      select 1 from app_update_private.apk_cleanup q where q.release_id=v.id);
  perform app_update_private.request_apk_cleanup();
end;
$$;
revoke all on function app_update_private.queue_old_apks() from public,anon,authenticated,service_role;

create function app_update_private.on_apk_published()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.published_at is not null then perform app_update_private.queue_old_apks(); end if;
  return new;
end;
$$;
revoke all on function app_update_private.on_apk_published() from public,anon,authenticated,service_role;
create trigger app_update_retention after insert or update of published_at on public.app_versions
  for each row execute function app_update_private.on_apk_published();

create function public.app_update_cleanup_work(p_token text,p_deleted uuid default null)
returns table(release_id uuid,apk_storage_path text)
language plpgsql security definer set search_path='' as $$
begin
  if p_token is null or not exists(select 1 from vault.decrypted_secrets
      where name='app_update_retention_worker_token' and decrypted_secret=p_token) then
    raise exception 'Worker authorization required' using errcode='42501';
  end if;
  if p_deleted is not null then
    update app_update_private.apk_cleanup q set deleted_at=clock_timestamp()
      where q.release_id=p_deleted and q.deleted_at is null and not exists (
        select 1 from storage.objects s join public.app_versions v on v.id=q.release_id
        where s.bucket_id='app-updates' and s.name=v.apk_storage_path);
  end if;
  return query select q.release_id,v.apk_storage_path
    from app_update_private.apk_cleanup q join public.app_versions v on v.id=q.release_id
    where q.deleted_at is null and v.release_status='disabled'
      and v.id not in (select a.id from public.app_versions a
        where a.application_id=v.application_id and a.platform=v.platform and a.published_at is not null
        order by a.version_code desc limit 3)
    order by v.version_code limit 20;
end;
$$;
revoke all on function public.app_update_cleanup_work(text,uuid) from public,anon,authenticated;
grant execute on function public.app_update_cleanup_work(text,uuid) to service_role;

select cron.schedule('app-update-retention-retry','*/10 * * * *',
  'select app_update_private.request_apk_cleanup()');
select app_update_private.queue_old_apks();
