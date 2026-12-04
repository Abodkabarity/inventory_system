set local lock_timeout = '3s';

-- The holiday is over. Keep zero-limit enforcement with the normal limit copy.
create or replace function private.guard_additional_request_zero_limit()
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
      message = 'Maximum additional requests allowed: 0';
  end if;
  return new;
end;
$function$;

revoke all on function private.guard_additional_request_zero_limit()
  from public, anon, authenticated, service_role;
