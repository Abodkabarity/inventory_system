-- Global weekly routing for newly submitted branch Additional Orders.
-- Existing requests, Inventory-origin orders and NON FORMULARY rules are preserved.
do $guard$
begin
 if md5(pg_get_functiondef('public._additional_request_initial_status(timestamptz,date,text,text,text)'::regprocedure))
    <> '646835cafdfe7a85248b38a50d3738b7' then
  raise exception 'Additional routing baseline changed; review before applying';
 end if;
end $guard$;

create function private.validate_additional_routing_schedule(p_schedule jsonb)
returns void language plpgsql immutable set search_path = '' as $fn$
declare d jsonb; w jsonb; seen integer[] := '{}'; day_no integer; start_min integer; end_min integer; previous_end integer;
begin
 if jsonb_typeof(p_schedule) is distinct from 'array' then
  raise exception using errcode='PT400', message='Schedule must be an array of seven days';
 end if;
 if jsonb_array_length(p_schedule) <> 7 then
  raise exception using errcode='PT400', message='Schedule must include all seven days';
 end if;
 for d in select value from jsonb_array_elements(p_schedule) loop
  if jsonb_typeof(d) is distinct from 'object'
     or jsonb_typeof(d->'day') is distinct from 'number'
     or coalesce(d->>'day','') !~ '^[1-7]$'
     or coalesce(d->>'mode','') not in ('approval','direct','windows')
     or jsonb_typeof(d->'windows') is distinct from 'array'
     or (d - array['day','mode','windows']) <> '{}'::jsonb then
   raise exception using errcode='PT400', message='Invalid day rule';
  end if;
  day_no := (d->>'day')::integer;
  if day_no = any(seen) then
   raise exception using errcode='PT400', message='Duplicate day';
  end if;
  seen := array_append(seen,day_no);
  if d->>'mode' <> 'windows' and jsonb_array_length(d->'windows') <> 0 then
   raise exception using errcode='PT400', message='All-day rules cannot have time windows';
  end if;
  if d->>'mode' = 'windows' and jsonb_array_length(d->'windows') not between 1 and 8 then
   raise exception using errcode='PT400', message='Use between one and eight windows per day';
  end if;
  for w in select value from jsonb_array_elements(d->'windows') loop
   if jsonb_typeof(w) is distinct from 'object'
      or jsonb_typeof(w->'start') is distinct from 'number'
      or jsonb_typeof(w->'end') is distinct from 'number'
      or coalesce(w->>'start','') !~ '^[0-9]{1,4}$'
      or coalesce(w->>'end','') !~ '^[0-9]{1,4}$'
      or (w - array['start','end']) <> '{}'::jsonb then
    raise exception using errcode='PT400', message='Window times must be whole minutes';
   end if;
   start_min := (w->>'start')::integer; end_min := (w->>'end')::integer;
   if start_min < 0 or end_min > 1440 or start_min >= end_min then
    raise exception using errcode='PT400', message='Invalid time range; split overnight windows across two days';
   end if;
  end loop;
  previous_end := -1;
  for w in select value from jsonb_array_elements(d->'windows') order by (value->>'start')::integer loop
   if (w->>'start')::integer < previous_end then
    raise exception using errcode='PT400', message='Time windows cannot overlap';
   end if;
   previous_end := (w->>'end')::integer;
  end loop;
 end loop;
end $fn$;
revoke all on function private.validate_additional_routing_schedule(jsonb) from public, anon, authenticated, service_role;

create table private.additional_routing_settings (
 singleton boolean primary key default true check(singleton),
 revision bigint not null default 1 check(revision > 0),
 schedule jsonb not null,
 updated_at timestamptz not null default now(),
 updated_by uuid
);
create table private.additional_routing_history (
 revision bigint primary key,
 previous_schedule jsonb not null,
 schedule jsonb not null,
 changed_at timestamptz not null default now(),
 changed_by uuid not null
);
alter table private.additional_routing_settings enable row level security;
alter table private.additional_routing_history enable row level security;
revoke all on private.additional_routing_settings, private.additional_routing_history from public, anon, authenticated, service_role;

insert into private.additional_routing_settings(schedule)
select jsonb_agg(jsonb_build_object('day', day_no, 'mode',
 case when day_no=6 then 'direct' when day_no=7 then 'approval' else 'windows' end,
 'windows',case when day_no <=5 then '[{"start":1020,"end":1200}]'::jsonb else '[]'::jsonb end) order by day_no)
from generate_series(1,7) day_no;

create function public.get_additional_routing_settings()
returns jsonb language plpgsql stable security definer set search_path='' as $fn$
begin
 if auth.uid() is null or not exists (
  select 1 from public.app_users u where u.user_id=auth.uid() and u.is_active and lower(btrim(u.role))='inventory'
 ) then raise exception using errcode='PT403', message='Active Inventory access required'; end if;
 return (select jsonb_build_object('timezone','Asia/Dubai','revision',s.revision,'schedule',s.schedule,
  'updated_at',s.updated_at,'updated_by_name',(select u.user_name from public.app_users u where u.user_id=s.updated_by))
  from private.additional_routing_settings s where singleton);
end $fn$;

create function public.save_additional_routing_settings(p_expected_revision bigint, p_schedule jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare current_row private.additional_routing_settings%rowtype; normalized jsonb; actor uuid := auth.uid();
begin
 if actor is null or not exists (
  select 1 from public.app_users u where u.user_id=actor and u.is_active and lower(btrim(u.role))='inventory'
 ) then raise exception using errcode='PT403', message='Active Inventory access required'; end if;
 perform private.validate_additional_routing_schedule(p_schedule);
 select jsonb_agg(jsonb_build_object('day',(d->>'day')::integer,'mode',d->>'mode','windows',
  (select coalesce(jsonb_agg(w order by (w->>'start')::integer),'[]'::jsonb) from jsonb_array_elements(d->'windows') w))
  order by (d->>'day')::integer) into normalized from jsonb_array_elements(p_schedule) d;
 select * into strict current_row from private.additional_routing_settings where singleton for update;
 if p_expected_revision is distinct from current_row.revision then
  raise exception using errcode='PT409', message='Schedule changed. Reload the latest settings before saving';
 end if;
 if normalized <> current_row.schedule then
  update private.additional_routing_settings set schedule=normalized, revision=current_row.revision+1,
   updated_at=clock_timestamp(), updated_by=actor where singleton;
  insert into private.additional_routing_history(revision,previous_schedule,schedule,changed_by)
   values(current_row.revision+1,current_row.schedule,normalized,actor);
 end if;
 return public.get_additional_routing_settings();
end $fn$;
revoke all on function public.get_additional_routing_settings(), public.save_additional_routing_settings(bigint,jsonb) from public, anon, authenticated, service_role;
grant execute on function public.get_additional_routing_settings(), public.save_additional_routing_settings(bigint,jsonb) to authenticated;

create or replace function public._additional_request_initial_status(
 p_submitted_at timestamptz,p_run_date date,p_branch_name text,p_item_code text,p_final_reorder_qty text)
returns text language plpgsql stable set search_path='pg_catalog' as $function$
declare
 v_dubai timestamp := p_submitted_at at time zone 'Asia/Dubai';
 v_day integer := extract(isodow from v_dubai);
 v_minute integer := extract(hour from v_dubai)::integer * 60 + extract(minute from v_dubai)::integer;
 v_rule jsonb; v_direct boolean;
begin
 select d into v_rule from private.additional_routing_settings s
 cross join lateral jsonb_array_elements(s.schedule) d
 where s.singleton and (d->>'day')::integer=v_day;
 v_direct := v_rule->>'mode'='direct' or (
  v_rule->>'mode'='windows' and exists(select 1 from jsonb_array_elements(v_rule->'windows') w
   where v_minute >= (w->>'start')::integer and v_minute < (w->>'end')::integer));
 if not coalesce(v_direct,false) then return 'pending'; end if;
 -- Preserve both submitted and authoritative NON FORMULARY checks.
 if upper(regexp_replace(coalesce(p_final_reorder_qty, ''), '[[:space:]-]+', '', 'g')) = 'NONFORMULARY'
    or exists (
      select 1 from public.daily_order d
      where d.run_date = p_run_date and d.branch = p_branch_name and d.item_code = p_item_code
        and upper(regexp_replace(coalesce(d.final_reorder_qty_store_stock_gt_0, ''), '[[:space:]-]+', '', 'g')) = 'NONFORMULARY'
    ) then return 'pending'; end if;
 return 'sent_to_store';
end $function$;
-- CREATE OR REPLACE preserves the helper's existing postgres-only execute ACL.
notify pgrst, 'reload schema';
