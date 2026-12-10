-- Entering a section must not prevent the worker from finishing the budget that
-- a fresh download is waiting for. Only an actual offline pin freezes budgets.
do $unpinned$ declare d text;
 needle text:='c.active and (c.offline_pinned or c.lease_until>clock_timestamp())';
begin
 select pg_get_functiondef('mobile_picking_private.work_reservations(integer)'::regprocedure) into d;
 if position(needle in d)=0 then raise exception 'Background device guard changed';end if;
 execute replace(d,needle,'c.active and c.offline_pinned');
end $unpinned$;
