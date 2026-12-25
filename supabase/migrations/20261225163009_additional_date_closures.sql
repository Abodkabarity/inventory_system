-- Dated order-day closures take priority only inside their saved date range.
create table private.additional_date_closures (
  id uuid primary key default gen_random_uuid(),
  first_day date not null,
  last_day date not null,
  branch_message text not null,
  created_by uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  cancelled_by uuid,
  cancelled_at timestamptz,
  order_days daterange generated always as (daterange(first_day,last_day,'[]')) stored,
  check (isfinite(first_day) and isfinite(last_day) and last_day >= first_day),
  check (char_length(branch_message) between 1 and 240 and btrim(branch_message) <> ''),
  check ((cancelled_by is null) = (cancelled_at is null)),
  exclude using gist (order_days with &&) where (cancelled_at is null)
);
alter table private.additional_date_closures enable row level security;
revoke all on private.additional_date_closures from public,anon,authenticated,service_role;

create function private.additional_closure_inventory_actor()
returns uuid language plpgsql stable set search_path='' as $fn$
declare actor uuid := auth.uid();
begin
  if actor is null or not exists (
    select 1 from public.app_users u
    where u.user_id=actor and u.is_active is true and lower(btrim(u.role))='inventory'
  ) then
    raise exception using errcode='PT403', message='Active Inventory access required';
  end if;
  return actor;
end $fn$;

create function public.get_additional_date_closures()
returns jsonb language plpgsql stable security definer set search_path='' as $fn$
declare today date := ((statement_timestamp() at time zone 'Asia/Dubai')+interval '3 hours')::date;
begin
  perform private.additional_closure_inventory_actor();
  return jsonb_build_object('current_order_day',today,'closures',
    coalesce((select jsonb_agg(jsonb_build_object(
      'id',id,'first_day',first_day,'last_day',last_day,'message',branch_message
    ) order by first_day,id) from private.additional_date_closures
      where cancelled_at is null and last_day >= today),'[]'::jsonb));
end $fn$;

create function public.create_additional_date_closure(p_first_day date,p_last_day date,p_message text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
  actor uuid := private.additional_closure_inventory_actor();
  today date := ((statement_timestamp() at time zone 'Asia/Dubai')+interval '3 hours')::date;
  normalized text := regexp_replace(coalesce(p_message,''),'^[[:space:]]+|[[:space:]]+$','','g');
begin
  if p_first_day is null or p_last_day is null or not isfinite(p_first_day)
     or not isfinite(p_last_day) or p_first_day<today or p_last_day<p_first_day then
    raise exception using errcode='PT400', message='Choose a valid current or future order day';
  end if;
  if char_length(normalized) not between 1 and 240 then
    raise exception using errcode='PT400', message='Enter a branch message of 1 to 240 characters';
  end if;
  begin
    insert into private.additional_date_closures(first_day,last_day,branch_message,created_by)
    values(p_first_day,p_last_day,normalized,actor);
  exception when exclusion_violation then
    raise exception using errcode='PT409', message='A temporary closure already covers part of these dates';
  end;
  return public.get_additional_date_closures();
end $fn$;

create function public.cancel_additional_date_closure(p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
  actor uuid := private.additional_closure_inventory_actor();
  today date := ((statement_timestamp() at time zone 'Asia/Dubai')+interval '3 hours')::date;
begin
  update private.additional_date_closures
  set cancelled_at=clock_timestamp(),cancelled_by=actor
  where id=p_id and cancelled_at is null and last_day>=today;
  if not found then
    raise exception using errcode='PT409', message='This closure has expired or already been removed';
  end if;
  return public.get_additional_date_closures();
end $fn$;

do $baseline$
begin
  if md5(pg_get_functiondef('private.additional_order_day_rule(timestamptz)'::regprocedure))
     <> '4a7cb21fa751765fa811269dbe875502' then
    raise exception 'Additional Order routing changed after review';
  end if;
end $baseline$;

-- Both the availability RPC and final insert guard already use this resolver.
-- National calendar labels do not override the application's 21:00 order day.
create or replace function private.additional_order_day_rule(p_at timestamptz)
returns table(rule jsonb,cycle_minute integer)
language sql stable set search_path='' as $fn$
  with clock as (
    select (p_at at time zone 'Asia/Dubai')+interval '3 hours' as shifted
  )
  select
    case when x.id is not null then
      jsonb_build_object('mode','closed','windows','[]'::jsonb,'closed_windows','[]'::jsonb,
                         'closed_message',x.branch_message)
    else d end,
    extract(hour from t.shifted)::int*60+extract(minute from t.shifted)::int
  from clock t
  cross join private.additional_routing_settings s
  cross join lateral jsonb_array_elements(s.schedule) d
  left join private.additional_date_closures x on x.cancelled_at is null
     and x.order_days @> t.shifted::date
  where s.singleton and (d->>'day')::int=extract(isodow from t.shifted)::int;
$fn$;

revoke all on function private.additional_closure_inventory_actor(),
  public.get_additional_date_closures(),public.create_additional_date_closure(date,date,text),
  public.cancel_additional_date_closure(uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_additional_date_closures(),
  public.create_additional_date_closure(date,date,text),public.cancel_additional_date_closure(uuid)
  to authenticated;

notify pgrst,'reload schema';
