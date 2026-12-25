-- Operational weekdays begin at 21:00 UAE on the previous calendar day.
-- This activation also applies the explicitly selected Sunday closure.
alter table private.additional_routing_history
  alter column changed_by drop not null,
  add column database_actor name,
  add constraint additional_routing_history_actor
    check ((changed_by is null) <> (database_actor is null));

do $activation$
declare
  prior private.additional_routing_settings%rowtype;
  expected jsonb;
  next_schedule jsonb;
begin
  select * into strict prior from private.additional_routing_settings where singleton for update;
  select jsonb_agg(jsonb_build_object('day',d,
    'mode',case when d=6 then 'direct' when d=7 then 'approval' else 'windows' end,
    'windows',case when d<=5 then '[{"start":1020,"end":1200}]'::jsonb else '[]'::jsonb end
  ) order by d) into expected from generate_series(1,7) as series(d);
  if prior.revision <> 1 or prior.schedule is distinct from expected then
    raise exception 'Additional routing changed after review; aborting operational-day activation';
  end if;
  select jsonb_agg(
    case when d=7 then
      jsonb_build_object('day',d,'mode','closed','windows','[]'::jsonb,
        'closed_windows','[]'::jsonb,'closed_message','Store Closed Today')
    else
      jsonb_build_object('day',d,'mode','windows','windows',
        case when d=6 then '[{"start":180,"end":1440}]'::jsonb
        else '[{"start":1200,"end":1380}]'::jsonb end)
    end order by d) into next_schedule from generate_series(1,7) as series(d);
  perform private.validate_additional_closures(next_schedule);
  update private.additional_routing_settings
    set schedule=next_schedule, revision=prior.revision+1,
        updated_at=clock_timestamp(),updated_by=null
    where singleton;
  insert into private.additional_routing_history
    (revision,previous_schedule,schedule,database_actor)
    values(prior.revision+1,prior.schedule,next_schedule,current_user);
end $activation$;

create function private.additional_order_day_rule(p_at timestamptz)
returns table(rule jsonb, cycle_minute integer)
language sql stable set search_path='' as $fn$
  select d, extract(hour from t.shifted)::int*60+extract(minute from t.shifted)::int
  from private.additional_routing_settings s
  cross join lateral jsonb_array_elements(s.schedule) d
  cross join lateral (select (p_at at time zone 'Asia/Dubai') + interval '3 hours' as shifted) t
  where s.singleton and (d->>'day')::int=extract(isodow from t.shifted)::int;
$fn$;

create or replace function private.additional_closure_message(p_at timestamptz)
returns text language sql stable set search_path='' as $fn$
  select coalesce(nullif(btrim(r.rule->>'closed_message'),''),'Additional Orders are closed at this time.')
  from private.additional_order_day_rule(p_at) r
  where r.rule->>'mode'='closed' or exists (
    select 1 from jsonb_array_elements(coalesce(r.rule->'closed_windows','[]'::jsonb)) w
    where r.cycle_minute >= (w->>'start')::int and r.cycle_minute < (w->>'end')::int
  );
$fn$;

create or replace function public._additional_request_initial_status(
 p_submitted_at timestamptz,p_run_date date,p_branch_name text,p_item_code text,p_final_reorder_qty text)
returns text language plpgsql stable set search_path='pg_catalog' as $fn$
declare v_rule jsonb; v_minute integer; v_direct boolean;
begin
 select rule,cycle_minute into v_rule,v_minute
 from private.additional_order_day_rule(p_submitted_at);
 v_direct := v_rule->>'mode'='direct' or (
  v_rule->>'mode'='windows' and exists(select 1 from jsonb_array_elements(v_rule->'windows') w
   where v_minute >= (w->>'start')::integer and v_minute < (w->>'end')::integer));
 if not coalesce(v_direct,false) then return 'pending'; end if;
 if upper(regexp_replace(coalesce(p_final_reorder_qty, ''), '[[:space:]-]+', '', 'g')) = 'NONFORMULARY'
    or exists (
      select 1 from public.daily_order d
      where d.run_date = p_run_date and d.branch = p_branch_name and d.item_code = p_item_code
        and upper(regexp_replace(coalesce(d.final_reorder_qty_store_stock_gt_0, ''), '[[:space:]-]+', '', 'g')) = 'NONFORMULARY'
    ) then return 'pending'; end if;
 return 'sent_to_store';
end $fn$;

create function public.get_additional_order_day_settings()
returns jsonb language plpgsql stable security definer set search_path='' as $fn$
begin
 if auth.uid() is null or not exists (
   select 1 from public.app_users u where u.user_id=auth.uid() and u.is_active and lower(btrim(u.role))='inventory'
 ) then raise exception using errcode='PT403', message='Active Inventory access required'; end if;
 return (
   select jsonb_build_object('timezone','Asia/Dubai','order_cycle_start',1260,
      'revision',s.revision,'schedule',s.schedule,'updated_at',s.updated_at,'updated_by_name',u.user_name)
   from private.additional_routing_settings s
   left join public.app_users u on u.user_id=s.updated_by
   where s.singleton
 );
end $fn$;

create function public.save_additional_order_day_settings(p_expected_revision bigint,p_schedule jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare current_row private.additional_routing_settings%rowtype; normalized jsonb; actor uuid := auth.uid();
begin
 if actor is null or not exists (
   select 1 from public.app_users u where u.user_id=actor and u.is_active and lower(btrim(u.role))='inventory'
 ) then raise exception using errcode='PT403', message='Active Inventory access required'; end if;
 perform private.validate_additional_closures(p_schedule);
 select * into strict current_row from private.additional_routing_settings where singleton for update;
 if p_expected_revision is distinct from current_row.revision then
   raise exception using errcode='PT409', message='Schedule changed. Reload the latest settings before saving';
 end if;
 select jsonb_agg(
   jsonb_build_object('day',(d->>'day')::integer,'mode',d->>'mode','windows',
     (select coalesce(jsonb_agg(w order by (w->>'start')::int),'[]'::jsonb) from jsonb_array_elements(d->'windows') w))
   || case when d->>'mode'='closed' or jsonb_array_length(coalesce(d->'closed_windows','[]'))>0 then
     jsonb_build_object(
       'closed_message',regexp_replace(d->>'closed_message','^[[:space:]]+|[[:space:]]+$','','g'),
       'closed_windows',(select coalesce(jsonb_agg(w order by (w->>'start')::int),'[]'::jsonb)
                         from jsonb_array_elements(coalesce(d->'closed_windows','[]')) w))
      else '{}'::jsonb end
   order by (d->>'day')::int
 ) into normalized from jsonb_array_elements(p_schedule) d;
 if normalized <> current_row.schedule then
   update private.additional_routing_settings set schedule=normalized,revision=current_row.revision+1,
     updated_at=clock_timestamp(),updated_by=actor where singleton;
   insert into private.additional_routing_history(revision,previous_schedule,schedule,changed_by)
     values(current_row.revision+1,current_row.schedule,normalized,actor);
 end if;
 return public.get_additional_order_day_settings();
end $fn$;

-- The already published editor can still read truthful calendar-day hours.
-- Writes must come through the new RPC to avoid treating calendar times as offsets.
create function private.additional_calendar_view(p_schedule jsonb)
returns jsonb language sql immutable set search_path='' as $fn$
 with days as (
   select (d->>'day')::int as weekday,d as rule from jsonb_array_elements(p_schedule) d
 ),
 slices as (
   select weekday,rule,180 lo,1440 hi,-180 shift from days
   union all select (weekday+5)%7+1,rule,0,180,1260 from days
 ),
 raw as (
   select s.weekday,k.kind,greatest(s.lo,(w->>'start')::int)+s.shift as starts,
          least(s.hi,(w->>'end')::int)+s.shift as ends,
          case when k.kind='closed' then s.rule->>'closed_message' end as message
   from slices s
   cross join lateral (values
     ('direct',case s.rule->>'mode'
       when 'direct' then '[{"start":0,"end":1440}]'::jsonb
       when 'windows' then s.rule->'windows' else '[]'::jsonb end),
     ('closed',case when s.rule->>'mode'='closed' then '[{"start":0,"end":1440}]'::jsonb
       else coalesce(s.rule->'closed_windows','[]'::jsonb) end)
   ) k(kind,windows)
   cross join lateral jsonb_array_elements(k.windows) w
 ),
 ranges as (
   select weekday,kind,jsonb_agg(jsonb_build_object('start',starts,'end',ends) order by starts) periods,
          sum(ends-starts) total,string_agg(distinct message,' / ' order by message) message
   from raw where ends>starts group by weekday,kind
 )
 select jsonb_agg(jsonb_build_object('day',d.weekday,'mode',
    case when c.total=1440 then 'closed' when w.total=1440 then 'direct'
         when w.total>0 then 'windows' else 'approval' end,
    'windows',case when coalesce(c.total,0)<1440 and w.total between 1 and 1439 then w.periods else '[]'::jsonb end
  )||case when c.total>0 then jsonb_build_object(
    'closed_windows',case when c.total=1440 then '[]'::jsonb else c.periods end,
    'closed_message',left(c.message,240)) else '{}'::jsonb end order by d.weekday)
 from days d left join ranges w on w.weekday=d.weekday and w.kind='direct'
 left join ranges c on c.weekday=d.weekday and c.kind='closed';
$fn$;

create or replace function public.get_additional_routing_settings()
returns jsonb language sql stable security definer set search_path='' as $fn$
  select j - 'order_cycle_start' ||
    jsonb_build_object('schedule',private.additional_calendar_view(j->'schedule'))
  from public.get_additional_order_day_settings() j;
$fn$;

create or replace function public.save_additional_routing_settings(p_expected_revision bigint,p_schedule jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
 perform public.get_additional_order_day_settings();
 raise exception using errcode='PT409', message='Refresh the website to edit the 21:00 order-day schedule';
end $fn$;

revoke all on function private.additional_order_day_rule(timestamptz), private.additional_calendar_view(jsonb),
  public.get_additional_order_day_settings(),public.save_additional_order_day_settings(bigint,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function public.get_additional_order_day_settings(),public.save_additional_order_day_settings(bigint,jsonb) to authenticated;
notify pgrst,'reload schema';
