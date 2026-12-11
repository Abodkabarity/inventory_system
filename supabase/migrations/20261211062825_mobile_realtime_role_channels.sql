-- Separate observers from preparer Presence. Duplicate topics on the same socket
-- cause the SDK to unsubscribe the earlier channel when another mode opens.
set local lock_timeout='5s';
set local statement_timeout='30s';
create policy mobile_pick_role_observer_read on realtime.messages for select to authenticated using (
 extension='presence' and (select realtime.topic()) ~ '^mobile-(verify|monitor)-live:[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 and exists(select 1 from public.app_users u where u.user_id=(select auth.uid())
  and u.is_active is true and lower(btrim(u.role)) in ('inventory','store'))
);
-- No client write permission or new broadcast, polling, table or cron.
