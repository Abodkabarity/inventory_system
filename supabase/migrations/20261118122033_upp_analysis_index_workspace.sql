create sequence public.upp_index_source_row_seq;
select setval(
    'public.upp_index_source_row_seq',
    coalesce((select max(source_row) from public."upp index doh"), 0) + 1,
    false
);
alter sequence public.upp_index_source_row_seq owned by public."upp index doh".source_row;
grant usage, select on sequence public.upp_index_source_row_seq to service_role;
alter table public."upp index doh"
    alter column source_row set default nextval('public.upp_index_source_row_seq');

create unique index upp_index_product_drug_case_key
    on public."upp index doh" (apg_item_code, lower(drug_code));

grant select on public."upp index doh" to authenticated;
create policy upp_index_inventory_read on public."upp index doh"
    for select to authenticated
    using ((select public.item_tracker_my_role()) = 'inventory');

create schema if not exists upp_analysis_private;
revoke all on schema upp_analysis_private from public, anon;
grant usage on schema upp_analysis_private to authenticated;

create function upp_analysis_private.lookup_product(p_item_code text)
returns jsonb
language plpgsql stable security definer
set search_path = pg_catalog, public
as $$
declare
    v_code text;
    v_name text;
begin
    if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
        raise exception 'Inventory access is required.' using errcode = '42501';
    end if;
    if nullif(btrim(p_item_code), '') is null then
        raise exception 'Enter an Item Code.' using errcode = '22023';
    end if;
    select btrim(i.item_code), btrim(i.item_name) into v_code, v_name
    from public.item_report_apg i
    where lower(btrim(i.item_code)) = lower(btrim(p_item_code))
      and nullif(btrim(i.item_name), '') is not null
    order by coalesce(i.added_date_time, i.created_at) desc nulls last, i.item_name
    limit 1;
    if not found then
        raise exception 'Item Code was not found in the APG catalog.' using errcode = 'P0002';
    end if;
    return jsonb_build_object(
        'item_code', v_code,
        'item_name', v_name,
        'drug_codes', coalesce((
            select jsonb_agg(m.drug_code order by m.drug_code)
            from public."upp index doh" m where m.apg_item_code = v_code
        ), '[]'::jsonb)
    );
end;
$$;
revoke all on function upp_analysis_private.lookup_product(text) from public, anon;
grant execute on function upp_analysis_private.lookup_product(text) to authenticated;

create function public.upp_index_lookup_product(p_item_code text)
returns jsonb language sql stable security invoker
set search_path = pg_catalog, public
as $$ select upp_analysis_private.lookup_product(p_item_code); $$;
revoke all on function public.upp_index_lookup_product(text) from public, anon;
grant execute on function public.upp_index_lookup_product(text) to authenticated;

create function upp_analysis_private.add_link(p_item_code text, p_drug_code text)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare
    v_product jsonb;
    v_drug text := upper(btrim(p_drug_code));
    v_row public."upp index doh"%rowtype;
    v_created boolean;
begin
    v_product := upp_analysis_private.lookup_product(p_item_code);
    if nullif(v_drug, '') is null then
        raise exception 'Enter a Drug Code.' using errcode = '22023';
    end if;
    insert into public."upp index doh" (apg_item_code, drug_code, item_name)
    values (v_product->>'item_code', v_drug, v_product->>'item_name')
    on conflict do nothing
    returning * into v_row;
    v_created := found;
    if not v_created then
        select * into strict v_row from public."upp index doh" m
        where m.apg_item_code = v_product->>'item_code'
          and lower(m.drug_code) = lower(v_drug);
    end if;
    return jsonb_build_object('created', v_created, 'row', to_jsonb(v_row));
end;
$$;
revoke all on function upp_analysis_private.add_link(text, text) from public, anon;
grant execute on function upp_analysis_private.add_link(text, text) to authenticated;

create function public.upp_index_add_link(p_item_code text, p_drug_code text)
returns jsonb language sql security invoker
set search_path = pg_catalog, public
as $$ select upp_analysis_private.add_link(p_item_code, p_drug_code); $$;
revoke all on function public.upp_index_add_link(text, text) from public, anon;
grant execute on function public.upp_index_add_link(text, text) to authenticated;

create function public.upp_index_page(
    p_after integer default 0,
    p_limit integer default 5000,
    p_snapshot text default null
)
returns jsonb
language plpgsql stable security invoker
set search_path = pg_catalog, public
as $$
declare
    v_snapshot text;
    v_total integer;
    v_products integer;
    v_multiple integer;
    v_rows jsonb;
begin
    if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
        raise exception 'Inventory access is required.' using errcode = '42501';
    end if;
    if p_after is null or p_after < 0 or p_limit is null or p_limit < 1 or p_limit > 5000 then
        raise exception 'Invalid index batch size or cursor.' using errcode = '22023';
    end if;
    select count(*)::integer,
           md5(coalesce(string_agg(md5(to_jsonb(m)::text), '' order by source_row), ''))
    into v_total, v_snapshot from public."upp index doh" m;
    if p_snapshot is not null and p_snapshot <> v_snapshot then
        raise exception 'The index changed while loading. Please refresh.' using errcode = '40001';
    end if;
    select count(*)::integer, count(*) filter (where n > 1)::integer
    into v_products, v_multiple
    from (select count(*) as n from public."upp index doh" group by apg_item_code) products;

    select coalesce(jsonb_agg(to_jsonb(page) order by source_row), '[]'::jsonb)
    into v_rows from (
        select * from (
            select m.*, count(*) over (partition by apg_item_code)::integer as linked_codes
            from public."upp index doh" m
        ) numbered
        where source_row > p_after
        order by source_row limit p_limit
    ) page;
    return jsonb_build_object(
        'rows', v_rows, 'total', v_total, 'products', v_products,
        'multiple_products', v_multiple, 'snapshot', v_snapshot
    );
end;
$$;
revoke all on function public.upp_index_page(integer, integer, text) from public, anon;
grant execute on function public.upp_index_page(integer, integer, text) to authenticated;

notify pgrst, 'reload schema';
