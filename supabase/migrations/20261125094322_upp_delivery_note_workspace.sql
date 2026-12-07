-- Read-only Inventory access to the existing delivery table. Source RLS,
-- permissions, rows, constraints and ingestion jobs are unchanged.
create schema if not exists upp_delivery_private;
revoke all on schema upp_delivery_private from public,anon;
grant usage on schema upp_delivery_private to authenticated;

create function upp_delivery_private.read_notes(
  p_after jsonb default null,p_limit integer default 4000,p_snapshot text default null
)
returns jsonb language plpgsql security definer
set search_path=pg_catalog,public
as $$
declare
  v_company integer; v_customer integer; v_month date; v_row integer;
  v_snapshot text; v_total integer; v_rows jsonb; v_summary jsonb;
begin
  if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
    raise exception 'Active Inventory access is required.' using errcode='42501';
  end if;
  if p_limit is null or p_limit not between 1 and 4000 then
    raise exception 'Choose a batch between 1 and 4000 rows.' using errcode='22023';
  end if;
  if p_after is not null then
    if jsonb_typeof(p_after) is distinct from 'array' or jsonb_array_length(p_after)<>4 then
      raise exception 'Invalid delivery note cursor.' using errcode='22023';
    end if;
    v_company:=(p_after->>0)::integer; v_customer:=(p_after->>1)::integer;
    v_month:=(p_after->>2)::date; v_row:=(p_after->>3)::integer;
    if v_company is null or v_customer is null or v_month is null or v_row is null or v_row<1 then
      raise exception 'Invalid delivery note cursor.' using errcode='22023';
    end if;
  end if;
  -- Keep checksum, count and batch on the same version within each request.
  lock table public.delivery_note_upp in share mode;
  select md5(coalesce(string_agg(md5(to_jsonb(d)::text),'' order by company_id,customer_id,source_month,source_row),'')),count(*)
    into v_snapshot,v_total from public.delivery_note_upp d;
  if p_snapshot is not null and p_snapshot<>v_snapshot then
    raise exception 'Delivery notes changed while loading. Please refresh.' using errcode='PT409';
  end if;
  select jsonb_build_object(
    'total',v_total,'notes',count(distinct (company_id,customer_id,dvn_no,dvn_date)),
    'products',count(distinct item_code),'qty',sum(qty)::text,
    'from_date',min(dvn_date),'to_date',max(dvn_date)
  ) into v_summary from public.delivery_note_upp;
  select coalesce(jsonb_agg(to_jsonb(r)||jsonb_build_object('qty',r.qty::text)
    order by company_id,customer_id,source_month,source_row),'[]') into v_rows
  from (
    select * from public.delivery_note_upp
    where p_after is null or (company_id,customer_id,source_month,source_row)>(v_company,v_customer,v_month,v_row)
    order by company_id,customer_id,source_month,source_row limit p_limit
  ) r;
  return jsonb_build_object('rows',v_rows,'total',v_total,'snapshot',v_snapshot,'summary',v_summary);
end;
$$;
revoke all on function upp_delivery_private.read_notes(jsonb,integer,text) from public,anon;
grant execute on function upp_delivery_private.read_notes(jsonb,integer,text) to authenticated;

create function public.get_upp_delivery_notes(
  p_after jsonb default null,p_limit integer default 4000,p_snapshot text default null
)
returns jsonb language sql security invoker set search_path=pg_catalog,public
as $$ select upp_delivery_private.read_notes(p_after,p_limit,p_snapshot); $$;
revoke all on function public.get_upp_delivery_notes(jsonb,integer,text) from public,anon;
grant execute on function public.get_upp_delivery_notes(jsonb,integer,text) to authenticated;
notify pgrst,'reload schema';
