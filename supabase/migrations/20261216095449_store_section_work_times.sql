set local lock_timeout='5s';
set local statement_timeout='30s';

-- Nullable: historical verification starts were never recorded. Do not invent
-- them from a heartbeat, approval time, or upload receipt.
alter table mobile_picking_private.verifications
 add column scan_started_at timestamptz;

create function mobile_picking_private.track_verification_start()
returns trigger language plpgsql set search_path='' as $$
begin
 if new.phase='available' and new.counts='[]'::jsonb then
  new.scan_started_at:=null;
 elsif tg_op='INSERT' then
  if new.phase='working' then new.scan_started_at:=statement_timestamp();end if;
 elsif new.counts='[]'::jsonb and old.counts<>'[]'::jsonb then
  new.scan_started_at:=case when new.phase='working' then statement_timestamp()end;
 elsif new.phase='working' and old.phase<>'working'
   and new.scan_started_at is null and new.counts='[]'::jsonb then
  new.scan_started_at:=statement_timestamp();
 end if;
 return new;
end $$;
revoke all on function mobile_picking_private.track_verification_start()
 from public,anon,authenticated;
create trigger aa_verification_start
 before insert or update of phase,counts on mobile_picking_private.verifications
 for each row execute function mobile_picking_private.track_verification_start();

create index mobile_category_event_duration_idx
 on mobile_picking_private.category_events(movement_date,branch,category,created_at)
 where action='acquire';

-- Enrich the existing guarded monitor read. No new public RPC or polling, and
-- only one date-scoped aggregate, independent of the number of order products.
create or replace function public.store_pick_monitor(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare base jsonb; branches jsonb;
begin
 base:=mobile_picking_private.monitor_before_branch_finish(p_date);
 with starts as materialized (
  select e.branch,e.category,min(e.created_at) started_at
  from mobile_picking_private.category_events e
  where e.movement_date=p_date and e.action='acquire'
  group by e.branch,e.category
 ), enriched as (
  select b||jsonb_build_object('sections',(
   select jsonb_agg(s||jsonb_build_object('timing',jsonb_build_object(
    'preparation_started_at',t.started_at,
    'preparation_completed_at',case when (s->>'required')::int>0
      and (s->>'uploaded')::int=(s->>'required')::int and c.is_completed
      then c.completed_at end,
    'scan_started_at',v.scan_started_at,'scan_completed_at',v.completed_at,
    'synced_scan_products',coalesce(jsonb_array_length(v.counts),0)))order by sn)
   from jsonb_array_elements(b->'sections')with ordinality y(s,sn)
   left join starts t on t.branch=b->>'branch'and t.category=s->>'category'
   left join public.mobile_pick_category_status c
    on c.branch=b->>'branch'and c.movement_date=p_date and c.category=s->>'category'
   left join mobile_picking_private.verifications v
    on v.branch=b->>'branch'and v.movement_date=p_date and v.category=s->>'category'
  )) value,bn
  from jsonb_array_elements(base->'branches')with ordinality x(b,bn)
 )
 select coalesce(jsonb_agg(value||jsonb_build_object('finished_at',
   case when f.source_hash=mobile_picking_private.branch_finish_hash(value)
   then f.finished_at end)order by bn),'[]'::jsonb)
 into branches from enriched e left join mobile_picking_private.branch_finishes f
  on f.branch=e.value->>'branch'and f.movement_date=p_date;
 return base||jsonb_build_object('branches',branches);
end $$;
notify pgrst,'reload schema';
