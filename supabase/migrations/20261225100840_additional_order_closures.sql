-- A closure takes priority over direct-to-Store and approval hours.
create function private.additional_closure_message(p_at timestamptz)
returns text language sql stable set search_path='' as $fn$
 with local_time as (select p_at at time zone 'Asia/Dubai' as value),
 clock as (select extract(isodow from value)::int as weekday,
                  extract(hour from value)::int*60+extract(minute from value)::int as minute
           from local_time),
 rule as (
   select d as day_rule, clock.minute
   from private.additional_routing_settings s
   cross join lateral jsonb_array_elements(s.schedule) d
   cross join clock
   where s.singleton and (d->>'day')::int=clock.weekday
 )
 select coalesce(nullif(btrim(day_rule->>'closed_message'),''),'Additional Orders are closed at this time.')
 from rule
 where day_rule->>'mode'='closed' or exists (
   select 1 from jsonb_array_elements(coalesce(day_rule->'closed_windows','[]'::jsonb)) w
   where rule.minute >= (w->>'start')::int and rule.minute < (w->>'end')::int
 );
$fn$;

create function public.get_branch_additional_closure()
returns text language plpgsql stable security definer set search_path='' as $fn$
begin
 if auth.uid() is null or not exists (
   select 1 from public.app_users where user_id=auth.uid()
     and is_active is true and lower(btrim(role))='branch'
 ) then
   raise exception using errcode='42501', message='Active branch access required';
 end if;
 return private.additional_closure_message(statement_timestamp());
end $fn$;

create function private.guard_additional_order_closure()
returns trigger language plpgsql security definer set search_path='' as $fn$
declare message_for_branch text := private.additional_closure_message(statement_timestamp());
begin
 if message_for_branch is not null then
   raise exception using errcode='PT423', message=message_for_branch;
 end if;
 return new;
end $fn$;

create trigger additional_order_closure_guard
before insert on public.additional_requests
for each row execute function private.guard_additional_order_closure();

create function private.validate_additional_closures(p_schedule jsonb)
returns void language plpgsql immutable set search_path='' as $fn$
declare d jsonb; routing jsonb := '[]'; closures jsonb := '[]';
        closed_windows jsonb; closed_message text; all_day boolean;
begin
 if jsonb_typeof(p_schedule) is distinct from 'array' then
   raise exception using errcode='PT400', message='Schedule must be an array of seven days';
 end if;
 if jsonb_array_length(p_schedule) <> 7 then
   raise exception using errcode='PT400', message='Schedule must include all seven days';
 end if;
 for d in select value from jsonb_array_elements(p_schedule) loop
   closed_windows := coalesce(d->'closed_windows','[]'::jsonb);
   if jsonb_typeof(d) is distinct from 'object'
     or jsonb_typeof(closed_windows) is distinct from 'array'
     or (d ? 'closed_message' and jsonb_typeof(d->'closed_message') is distinct from 'string')
     or (d - array['day','mode','windows','closed_windows','closed_message']) <> '{}'::jsonb then
     raise exception using errcode='PT400', message='Invalid day or closing hours';
   end if;
   all_day := coalesce(d->>'mode'='closed',false);
   if all_day and jsonb_array_length(closed_windows) <> 0 then
     raise exception using errcode='PT400', message='A closed day does not need closing hours';
   end if;
   closed_message := regexp_replace(coalesce(d->>'closed_message',''),'^[[:space:]]+|[[:space:]]+$','','g');
   if (all_day or jsonb_array_length(closed_windows)>0) and char_length(closed_message) not between 1 and 240 then
     raise exception using errcode='PT400', message='Enter a branch message of 1 to 240 characters';
   end if;
   routing := routing || jsonb_build_object(
     'day',d->'day','mode',case when all_day then 'approval' else d->>'mode' end,
     'windows',d->'windows'
   );
   closures := closures || jsonb_build_object(
     'day',d->'day','mode',case when jsonb_array_length(closed_windows)>0 then 'windows' else 'approval' end,
     'windows',closed_windows
   );
 end loop;
 perform private.validate_additional_routing_schedule(routing);
 perform private.validate_additional_routing_schedule(closures);
end $fn$;

revoke all on function private.additional_closure_message(timestamptz),
 private.guard_additional_order_closure(),private.validate_additional_closures(jsonb),
 public.get_branch_additional_closure() from public,anon,authenticated,service_role;
grant execute on function public.get_branch_additional_closure() to authenticated;

create or replace function public.save_additional_routing_settings(p_expected_revision bigint,p_schedule jsonb)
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
 if exists (select 1 from jsonb_array_elements(current_row.schedule) d where d ? 'closed_windows')
   and exists (select 1 from jsonb_array_elements(p_schedule) d where not (d ? 'closed_windows' and d ? 'closed_message')) then
   raise exception using errcode='PT409', message='Open the latest Additional Setting page to change closing hours';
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
 return public.get_additional_routing_settings();
end $fn$;

notify pgrst,'reload schema';
