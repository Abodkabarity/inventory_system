create function upp_analysis_private.search_products(p_query text, p_limit integer default 30)
returns jsonb
language plpgsql stable security definer
set search_path = pg_catalog, public
as $$
declare
    v_query text := lower(btrim(coalesce(p_query, '')));
    v_rows jsonb;
begin
    if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
        raise exception 'Inventory access is required.' using errcode = '42501';
    end if;
    if v_query = '' then return '[]'::jsonb; end if;
    if p_limit is null or p_limit < 1 or p_limit > 50 then
        raise exception 'Invalid search limit.' using errcode = '22023';
    end if;
    with code_counts as (
        select lower(btrim(item_code)) as code, count(*) as n
        from public.item_report_apg group by 1
    ), candidates as (
        select distinct
            public.item_tracker_apg_key(i) as catalog_key,
            btrim(i.item_code) as item_code,
            btrim(i.item_name) as item_name,
            lower(btrim(coalesce(i.is_block, ''))) in
                ('checked', 'true', '1', 'yes', 'block', 'blocked') as is_block,
            c.n > 1 as duplicate_code,
            coalesce((
                select jsonb_agg(m.drug_code order by m.drug_code)
                from public."upp index doh" m where m.apg_item_code = btrim(i.item_code)
            ), '[]'::jsonb) as drug_codes
        from public.item_report_apg i
        join code_counts c on c.code = lower(btrim(i.item_code))
        where nullif(btrim(i.item_code), '') is not null
          and nullif(btrim(i.item_name), '') is not null
          and (strpos(lower(i.item_code), v_query) > 0 or strpos(lower(i.item_name), v_query) > 0)
    ), page as (
        select *, case
            when lower(item_code) = v_query then 0
            when starts_with(lower(item_code), v_query) then 1
            when starts_with(lower(item_name), v_query) then 2
            else 3 end as priority
        from candidates
        order by priority, item_name, item_code, catalog_key
        limit p_limit
    )
    select coalesce(jsonb_agg(
        to_jsonb(page) - 'priority' order by priority, item_name, item_code, catalog_key
    ), '[]'::jsonb) into v_rows from page;
    return v_rows;
end;
$$;
revoke all on function upp_analysis_private.search_products(text, integer) from public, anon;
grant execute on function upp_analysis_private.search_products(text, integer) to authenticated;

create function public.upp_index_search_products(p_query text, p_limit integer default 30)
returns jsonb language sql stable security invoker
set search_path = pg_catalog, public
as $$ select upp_analysis_private.search_products(p_query, p_limit); $$;
revoke all on function public.upp_index_search_products(text, integer) from public, anon;
grant execute on function public.upp_index_search_products(text, integer) to authenticated;

create function upp_analysis_private.save_link(p_item_code text, p_drug_code text, p_catalog_key text)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare
    v_code text;
    v_name text;
    v_drug text := upper(btrim(p_drug_code));
    v_row public."upp index doh"%rowtype;
    v_created boolean;
begin
    if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
        raise exception 'Inventory access is required.' using errcode = '42501';
    end if;
    if nullif(v_drug, '') is null then
        raise exception 'Enter a Drug Code.' using errcode = '22023';
    end if;
    select btrim(i.item_code), btrim(i.item_name) into v_code, v_name
    from public.item_report_apg i
    where lower(btrim(i.item_code)) = lower(btrim(p_item_code))
      and nullif(btrim(i.item_name), '') is not null
      and (p_catalog_key is null or public.item_tracker_apg_key(i) = p_catalog_key)
    order by coalesce(i.added_date_time, i.created_at) desc nulls last, i.item_name
    limit 1;
    if not found then
        raise exception 'The selected APG item changed. Search and select it again.' using errcode = 'P0002';
    end if;
    insert into public."upp index doh" (apg_item_code, drug_code, item_name)
    values (v_code, v_drug, v_name) on conflict do nothing
    returning * into v_row;
    v_created := found;
    if not v_created then
        select * into strict v_row from public."upp index doh" m
        where m.apg_item_code = v_code and lower(m.drug_code) = lower(v_drug);
    end if;
    return jsonb_build_object('created', v_created, 'row', to_jsonb(v_row));
end;
$$;
revoke all on function upp_analysis_private.save_link(text, text, text) from public, anon;
grant execute on function upp_analysis_private.save_link(text, text, text) to authenticated;

create or replace function upp_analysis_private.add_link(p_item_code text, p_drug_code text)
returns jsonb language sql security invoker
set search_path = pg_catalog, public
as $$ select upp_analysis_private.save_link(p_item_code, p_drug_code, null); $$;

create function public.upp_index_add_catalog_link(p_item_code text, p_drug_code text, p_catalog_key text)
returns jsonb
language plpgsql security invoker
set search_path = pg_catalog, public
as $$
begin
    if nullif(btrim(p_catalog_key), '') is null then
        raise exception 'Select an APG item from the search results.' using errcode = '22023';
    end if;
    return upp_analysis_private.save_link(p_item_code, p_drug_code, p_catalog_key);
end;
$$;
revoke all on function public.upp_index_add_catalog_link(text, text, text) from public, anon;
grant execute on function public.upp_index_add_catalog_link(text, text, text) to authenticated;

notify pgrst, 'reload schema';
