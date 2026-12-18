-- Keep the deleted tracker data in a private audit receipt. Catalog data and
-- attachment objects are independent of the tracker deletion.
create schema if not exists items_tracker_private;
revoke all on schema items_tracker_private from public, anon, authenticated;

create table items_tracker_private.deletions (
  id uuid primary key default gen_random_uuid(),
  deleted_at timestamptz not null default clock_timestamp(),
  deleted_by uuid not null,
  company text,
  snapshot jsonb not null
);
alter table items_tracker_private.deletions enable row level security;
revoke all on items_tracker_private.deletions from public, anon, authenticated;

create function public.item_tracker_delete_records(p_records jsonb, p_company text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  ids uuid[];
  receipt jsonb;
begin
  if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
    raise exception 'ITEM_TRACKER_INVENTORY_ONLY' using errcode = '42501';
  end if;
  if jsonb_typeof(p_records) is distinct from 'array' then
    raise exception 'Select valid tracker products.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_records) = 0 then
    raise exception 'Select valid tracker products.' using errcode = '22023';
  end if;
  select array_agg(r.id order by r.id) into ids
    from jsonb_to_recordset(p_records) as r(id uuid, row_version bigint);
  if array_position(ids, null) is not null
    or cardinality(ids) <> (select count(distinct id) from unnest(ids) id)
    or exists(select 1 from jsonb_to_recordset(p_records) as r(id uuid, row_version bigint)
      where r.row_version is null) then
    raise exception 'Select valid tracker products.' using errcode = '22023';
  end if;
  p_company := nullif(btrim(p_company), '');
  if p_company is null and cardinality(ids) <> 1 then
    raise exception 'Select one product or a complete company.' using errcode = '22023';
  end if;
  -- Company membership must remain identical to the confirmation, including
  -- products hidden by filters and products created during the confirmation.
  if p_company is not null then
    lock table public.items_tracker_items in share row exclusive mode;
    if (select array_agg(i.id order by i.id) from public.items_tracker_items i
      where lower(btrim(i.company)) = lower(p_company)) is distinct from ids then
      raise exception 'ITEM_TRACKER_STALE_VERSION' using errcode = 'P0001';
    end if;
  end if;
  perform i.id from public.items_tracker_items i where i.id = any(ids) order by i.id for update;
  if (select count(*) from public.items_tracker_items i
    join jsonb_to_recordset(p_records) as r(id uuid, row_version bigint)
      on r.id = i.id and r.row_version = i.row_version) <> cardinality(ids) then
    raise exception 'ITEM_TRACKER_STALE_VERSION' using errcode = 'P0001';
  end if;
  select jsonb_build_object(
    'items', (select jsonb_agg(to_jsonb(i)) from public.items_tracker_items i where i.id = any(ids)),
    'events', (select jsonb_agg(to_jsonb(e)) from public.items_tracker_events e where e.item_id = any(ids)),
    'comments', (select jsonb_agg(to_jsonb(c)) from public.items_tracker_comments c where c.item_id = any(ids)),
    'attachments', (select jsonb_agg(to_jsonb(a)) from public.items_tracker_attachments a where a.item_id = any(ids)),
    'notifications', (select jsonb_agg(to_jsonb(n)) from public.items_tracker_notifications n where n.item_id = any(ids)),
    'email_items', (select jsonb_agg(to_jsonb(e)) from public.items_tracker_email_items e where e.item_id = any(ids))
  ) into receipt;
  insert into items_tracker_private.deletions(deleted_by, company, snapshot)
    values(auth.uid(), p_company, receipt);
  delete from public.items_tracker_email_items where item_id = any(ids);
  delete from public.items_tracker_attachments where item_id = any(ids);
  delete from public.items_tracker_comments where item_id = any(ids);
  delete from public.items_tracker_events where item_id = any(ids);
  delete from public.items_tracker_items where id = any(ids);
end;
$function$;
revoke all on function public.item_tracker_delete_records(jsonb, text) from public, anon;
grant execute on function public.item_tracker_delete_records(jsonb, text) to authenticated;

-- Existing Outlook snapshots may include a removed tracker product. Require
-- discarding that draft before preparing an updated email for the survivors.
do $patch$
declare definition text;
begin
  select pg_get_functiondef('public.item_tracker_open_email(uuid,boolean)'::regprocedure) into definition;
  if strpos(definition, 'select * into strict email from public.items_tracker_emails') = 0
    or strpos(definition, 'if email.status<>''draft''') = 0 then
    raise exception 'Unexpected tracker email definition';
  end if;
  definition := replace(definition,
    'if email.status<>''draft''',
    'if exists (select 1 from jsonb_array_elements(email.products) p
      where not exists(select 1 from public.items_tracker_items i where i.id=(p->>''id'')::uuid)) then
      raise exception ''A product was deleted from Item Tracker. Discard this draft and prepare a new email.'' using errcode=''22023'';
    end if;
    if email.status<>''draft''');
  execute definition;
end $patch$;
