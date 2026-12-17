-- A ledger generation versions stock at export, NOT an already allocated order.
-- Keep the existing whole-box, historical, offline, review and locking code.
set local lock_timeout='3s';
-- Avoid a nested max-date lookup for every source row after bulk replacement
-- (planner statistics may still describe a nearly empty table).
create or replace function mobile_picking_private.cycle_ledger(p_at timestamptz default now())
returns table(report_date date,source_hash text,imported_at timestamptz)
language sql stable set search_path='' as $$
  with scope as materialized (
    select mobile_picking_private.work_cycle_start(p_at) as cycle_start,
           (p_at at time zone 'Asia/Dubai')::date as today,
           max(s.report_date) as latest
      from public.stk_ledger_batch s
     where s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE'
  )
  select s.report_date,min(s.source_file_sha256),min(s.imported_at)
    from public.stk_ledger_batch s
   where s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE'
     and s.report_date=(select latest from scope)
   group by s.report_date
  having s.report_date>=(select (cycle_start at time zone 'Asia/Dubai')::date from scope)
     and s.report_date<=(select today from scope)
     and count(s.imported_at)=count(*) and min(s.imported_at)>=(select cycle_start from scope)
     and max(s.imported_at)<=p_at
     and count(s.source_file_sha256)=count(*) and count(distinct s.source_file_sha256)=1
     and nullif(btrim(min(s.source_file_sha256)),'') is not null
$$;

do $migration$
declare
 d text;
 old text;
begin
 d:=replace(pg_get_functiondef('mobile_picking_private.publish_reservation_ledger(date,text,bigint)'::regprocedure),E'\r\n',E'\n');
 if position('if g is not null then' in d)=0 or position('stk-ledger-publication:APG:68' in d)=0 then
   raise exception 'Expected the verified retention publisher';
 end if;
 -- Under the existing publication lock check the PREVIOUS import, not its calendar
 -- date. The 21:00 UAE rollover can be on the same date as the prior report.
 d:=replace(d,'  g bigint;', '  g bigint; first_in_cycle boolean;');
 d:=replace(d,'  insert into mobile_picking_private.ledger_publication as old',
 $fn$  select not exists(select 1 from mobile_picking_private.ledger_publication
     where singleton and imported_at>=mobile_picking_private.work_cycle_start())
    into first_in_cycle;
  insert into mobile_picking_private.ledger_publication as old$fn$);
 d:=replace(d,'if g is not null then','if g is not null and first_in_cycle and imports>=mobile_picking_private.work_cycle_start() then');
 if position('into first_in_cycle' in d)=0 then raise exception 'Publisher changed'; end if;
 execute d;

 d:=pg_get_functiondef('public.mobile_pick_directory(date)'::regprocedure);
 old:='ledger_valid and j.generation=pub.generation';
 if position(old in d)=0 then raise exception 'Directory changed';end if;
 execute replace(d,old,'ledger_valid and j.movement_date=p_date and j.generation<=pub.generation');
 d:=pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure);
 if position('pub.generation=j.generation' in d)=0 then raise exception 'Offline gate changed';end if;
 execute replace(d,'pub.generation=j.generation','pub.generation>=j.generation');

 -- A Submit being processed in pages keeps its cursor. The next page reads
 -- the publication AFTER the SHARE lock, including a renewal while it waited.
 d:=replace(pg_get_functiondef('mobile_picking_private.work_reservations(integer)'::regprocedure),E'\r\n',E'\n');
 old:=substring(d from ' if j.generation<>pub.generation then.*?generation_reset''\);\s*end if;');
 if old is null or position('lock table public.stk_ledger_batch in share mode;' in d)=0 then raise exception 'Reservation worker changed';end if;
 d:=replace(d,old,'');
 d:=replace(d,'lock table public.stk_ledger_batch in share mode;', $fn$lock table public.stk_ledger_batch in share mode;
  select * into pub from mobile_picking_private.ledger_publication where singleton;$fn$);
 execute replace(d,'set cursor_item=coalesce(last_code','set generation=pub.generation,cursor_item=coalesce(last_code');

 -- Gather all missing SKUs under the same locks, then abort the entire plan.
 -- The message remains useful to older clients. PostgREST details feed the table.
 d:=replace(pg_get_functiondef('public.store_pick_transfer_export(text,date,text)'::regprocedure),E'\r\n',E'\n');
 old:=substring(d from '  if remaining>0 then raise sqlstate ''PT409'' using message=format\(''Export stopped:[^\n]+');
 if old is null or position('-- Only AFTER the recipient' in d)=0 then raise exception 'Unexpected export planner';end if;
 d:=replace(d,'declare uid uuid', $fn$declare shortages jsonb:='[]'; uid uuid$fn$);
 d:=replace(d,old,$fn$  if remaining>0 then
    shortages:=shortages||jsonb_build_array(jsonb_build_object(
      'code',item.code,'name',item.description,'required',l.qty,
      'available',l.qty-remaining,'short',remaining));
    continue;
  end if;$fn$);
 execute replace(d,'-- Only AFTER the recipient',$fn$if jsonb_array_length(shortages)>0 then
   raise sqlstate 'PT409' using message=format(
    'Export stopped: %s (%s) is short by %s BOX. %s product(s) need stock. No transfer was saved.',
    shortages->0->>'name',shortages->0->>'code',shortages->0->>'short',jsonb_array_length(shortages)),
    detail=jsonb_build_object('stock_shortages',shortages)::text;
 end if;
 -- Only AFTER the recipient$fn$);
end
$migration$;
