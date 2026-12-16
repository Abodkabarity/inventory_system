set local lock_timeout='5s';
set local statement_timeout='30s';

create table mobile_picking_private.branch_finishes (
 branch text not null,
 movement_date date not null,
 source_hash text not null,
 finished_at timestamptz not null default clock_timestamp(),
 finished_by uuid not null,
 primary key(branch,movement_date)
);
alter table mobile_picking_private.branch_finishes enable row level security;
revoke all on mobile_picking_private.branch_finishes from public,anon,authenticated;

create function mobile_picking_private.branch_finish_hash(p_branch jsonb)
returns text language sql immutable set search_path='' as $$
 select case when count(*)>0 and bool_and(coalesce(
   (s->>'uploaded')::int=(s->>'required')::int
   and s->'verification'->>'phase'='completed'
   and coalesce((s->'verification'->>'export_allowed')::boolean,false),false))
 then md5(jsonb_agg(jsonb_build_array(s->>'category',s->'required',s->'uploaded',s->'revision',
   s->'verification'->'revision',s->'verification'->'generation',
   s->'verification'->'phase',s->'verification'->'review',
   s->'verification'->'export_allowed')order by s->>'category')::text) end
 from jsonb_array_elements(p_branch->'sections')s where (s->>'required')::int>0
$$;
revoke all on function mobile_picking_private.branch_finish_hash(jsonb) from public,anon,authenticated;

do $$
declare definition text;
begin
 definition:=pg_get_functiondef('public.store_pick_monitor(date)'::regprocedure);
 execute replace(definition,'public.store_pick_monitor(', 'mobile_picking_private.monitor_before_branch_finish(');
end $$;
revoke all on function mobile_picking_private.monitor_before_branch_finish(date) from public,anon,authenticated;

create or replace function public.store_pick_monitor(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare base jsonb; branches jsonb;
begin
 base:=mobile_picking_private.monitor_before_branch_finish(p_date);
 select coalesce(jsonb_agg(b||jsonb_build_object('finished_at',
   case when f.source_hash=mobile_picking_private.branch_finish_hash(b)then f.finished_at end)
   order by ordinality),'[]'::jsonb)
 into branches from jsonb_array_elements(base->'branches')with ordinality x(b,ordinality)
 left join mobile_picking_private.branch_finishes f on f.branch=b->>'branch'and f.movement_date=p_date;
 return base||jsonb_build_object('branches',branches);
end $$;

create function public.store_pick_finish_branch(p_branch text,p_date date)
returns jsonb language plpgsql security definer set search_path=''
set statement_timeout='20s' set lock_timeout='5s' as $$
declare actor uuid:=mobile_picking_private.assert_picker(); branch_data jsonb;
 fingerprint text; finished mobile_picking_private.branch_finishes;
begin
 if not exists(select 1 from public.app_users u where u.user_id=actor and u.is_active
   and lower(btrim(u.role))in('store','inventory'))then
  raise sqlstate '42501'using message='Active Store or Inventory access is required.';
 end if;
 if p_date is null or p_date>((now()at time zone 'Asia/Dubai')+interval '3 hours')::date then
  raise sqlstate 'PT409'using message='Choose the current or an earlier work cycle.';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':General',0));
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':Medicine',0));
 select b into branch_data from jsonb_array_elements(
   mobile_picking_private.monitor_before_branch_finish(p_date)->'branches')b where b->>'branch'=p_branch;
 fingerprint:=mobile_picking_private.branch_finish_hash(branch_data);
 if fingerprint is null then
  raise sqlstate 'PT409'using message='Complete preparation, scanning and Store review for every section first.';
 end if;
 insert into mobile_picking_private.branch_finishes(branch,movement_date,source_hash,finished_by)
 values(p_branch,p_date,fingerprint,actor)
 on conflict(branch,movement_date)do update set source_hash=excluded.source_hash,
   finished_at=clock_timestamp(),finished_by=excluded.finished_by
 where branch_finishes.source_hash is distinct from excluded.source_hash;
 select * into strict finished from mobile_picking_private.branch_finishes
 where branch=p_branch and movement_date=p_date;
 -- Emit the existing monitor event without changing preparation counters/revisions.
 update public.mobile_pick_monitor_status set revision=revision
 where branch=p_branch and movement_date=p_date;
 return jsonb_build_object('branch',p_branch,'movement_date',p_date,'finished_at',finished.finished_at);
end $$;
revoke all on function public.store_pick_finish_branch(text,date)from public,anon;
grant execute on function public.store_pick_finish_branch(text,date)to authenticated;
notify pgrst,'reload schema';
