-- Restore the pre-reservation Submit path. Existing reservations and the
-- guarded picking/offline workflows are intentionally retained. No ledger hook.
set local lock_timeout = '3s';
set local statement_timeout = '15s';

do $guard$
begin
  if exists (
    select 1 from pg_trigger
    where tgrelid = 'public.order_submissions'::regclass
      and tgname = 'zzzz_mobile_pick_submit_reserve'
      and tgfoid <> 'mobile_picking_private.after_submit_reserve()'::regprocedure
  ) then
    raise exception 'Submit reservation trigger changed; review before removing';
  end if;
end
$guard$;

drop trigger if exists zzzz_mobile_pick_submit_reserve
  on public.order_submissions;
