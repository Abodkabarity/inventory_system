set local lock_timeout = '3s';

-- Block stale clients and saved drafts as well as new Additional requests.
-- Existing requests may still be processed; only INSERT is guarded.
create function private.guard_additional_request_zero_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if exists (
    select 1 from public.branches b
    where b.branch_name = new.branch_name
      and b.additional_order_limit = 0
  ) then
    raise exception using errcode = 'PT403',
      message = 'The Store is closed on Wednesday, 2 December and Thursday, 3 December 2026. Additional orders will reopen on Friday, 4 December 2026.';
  end if;
  return new;
end;
$function$;

revoke all on function private.guard_additional_request_zero_limit()
  from public, anon, authenticated, service_role;

create trigger additional_request_zero_limit_guard
before insert on public.additional_requests
for each row execute function private.guard_additional_request_zero_limit();
