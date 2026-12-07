create schema if not exists doh_drugs_private;
revoke all on schema doh_drugs_private from public, anon;
grant usage on schema doh_drugs_private to authenticated;

alter table public."UPP_drugs" alter column drug_code set not null;
create unique index doh_drugs_code_key on public."UPP_drugs" (drug_code);
create sequence public.doh_drugs_source_row_seq;
select setval('public.doh_drugs_source_row_seq',
    coalesce((select max(source_row) from public."UPP_drugs"), 0) + 1, false);
alter sequence public.doh_drugs_source_row_seq owned by public."UPP_drugs".source_row;
alter table public."UPP_drugs" alter column source_row
    set default nextval('public.doh_drugs_source_row_seq');
grant usage, select on sequence public.doh_drugs_source_row_seq to service_role;

create table doh_drugs_private.imports (
    id uuid primary key default gen_random_uuid(),
    created_by uuid not null,
    created_at timestamptz not null default now(),
    applied_at timestamptz,
    file_name text not null,
    file_hash text not null,
    release_date date not null,
    effective_date date not null,
    expected_rows integer not null check (expected_rows between 1 and 1048575),
    base_snapshot text not null,
    status text not null default 'uploading' check (status in ('uploading', 'reviewed', 'applied')),
    summary jsonb not null default '{}'
);
create table doh_drugs_private.staged_rows (
    import_id uuid not null references doh_drugs_private.imports(id) on delete cascade,
    source_row integer not null check (source_row > 0),
    drug_code text not null,
    payload jsonb not null,
    primary key (import_id, source_row),
    unique (import_id, drug_code)
);
create table doh_drugs_private.changes (
    id bigint generated always as identity primary key,
    import_id uuid not null references doh_drugs_private.imports(id) on delete cascade,
    drug_code text not null,
    kind text not null check (kind in ('added', 'updated', 'not_in_file')),
    before_row jsonb,
    after_row jsonb,
    fields text[] not null,
    unique (import_id, drug_code)
);
alter table doh_drugs_private.imports enable row level security;
alter table doh_drugs_private.staged_rows enable row level security;
alter table doh_drugs_private.changes enable row level security;

create function doh_drugs_private.fields()
returns text[] language sql immutable security invoker
set search_path = pg_catalog, public
as $$
select array[
    'drug_code','insurance_plan','package_name','generic_code','generic_name',
    'strength','dosage_form','package_size','dispense_mode','package_price_to_public',
    'package_price_to_pharmacy','unit_price_to_public','unit_price_to_pharmacy','status',
    'delete_effective_date','last_change_date','agent_name','manufacturer_name',
    'insurance_coverage_for_government_funded_program','upp_scope',
    'included_in_thiqa_abm_other_than_1_7_drug_formulary','included_in_basic_drug_formulary',
    'included_in_abm_1_drug_formulary','included_in_abm_7_drug_formulary','unit_markup',
    'package_markup','thiqa_max_reimbursement_price_package','thiqa_co_pay_amount_package',
    'basic_co_pay_amount_package','upp_effective_date','upp_updated_date','upp_expiry_date'
]::text[];
$$;

-- Preserve decimal precision across JSON and browser round trips.
create function doh_drugs_private.display_row(p_row jsonb)
returns jsonb language sql immutable security invoker
set search_path = pg_catalog, public
as $$
select case when p_row is null then null else (
    select jsonb_object_agg(key, case
        when jsonb_typeof(value) = 'number' and key <> 'source_row'
        then to_jsonb(value #>> '{}') else value end)
    from jsonb_each(p_row)
) end;
$$;

create function doh_drugs_private.snapshot()
returns text language sql stable security invoker
set search_path = pg_catalog, public
as $$
select md5(coalesce(string_agg(md5(to_jsonb(d)::text), '' order by drug_code), ''))
from public."UPP_drugs" d;
$$;

create function doh_drugs_private.job(p_id uuid, p_write boolean default true)
returns doh_drugs_private.imports language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare v_job doh_drugs_private.imports;
begin
    select * into v_job from doh_drugs_private.imports where id = p_id for update;
    if not found or (v_job.created_by <> auth.uid() and (p_write or v_job.status <> 'applied')) then
        raise exception 'Import report was not found.' using errcode = '42501';
    end if;
    return v_job;
end;
$$;

create function doh_drugs_private.page(p jsonb)
returns jsonb language plpgsql stable security invoker
set search_path = pg_catalog, public
as $$
declare
    v_snapshot text := doh_drugs_private.snapshot();
    v_after integer := coalesce((p->>'after')::integer, 0);
    v_limit integer := coalesce((p->>'limit')::integer, 5000);
    v_rows jsonb; v_summary jsonb;
begin
    if v_after < 0 or v_limit < 1 or v_limit > 5000 then
        raise exception 'Invalid batch size or cursor.' using errcode = '22023';
    end if;
    if p->>'snapshot' is not null and p->>'snapshot' <> v_snapshot then
        raise exception 'The drug list changed while loading. Please refresh.' using errcode = 'PT409';
    end if;
    select jsonb_build_object(
        'total', count(*),
        'active', count(*) filter (where lower(status) = 'active'),
        'grace', count(*) filter (where lower(status) = 'grace'),
        'deleted', count(*) filter (where lower(status) = 'deleted'),
        'release_date', coalesce((select release_date from doh_drugs_private.imports where status = 'applied' order by applied_at desc limit 1), max(release_date)),
        'effective_date', coalesce((select effective_date from doh_drugs_private.imports where status = 'applied' order by applied_at desc limit 1), max(effective_date)),
        'statuses', jsonb_agg(distinct status) filter (where status is not null)
    ) into v_summary from public."UPP_drugs";
    select coalesce(jsonb_agg(doh_drugs_private.display_row(to_jsonb(r)) order by source_row), '[]')
    into v_rows from (
        select * from public."UPP_drugs" where source_row > v_after order by source_row limit v_limit
    ) r;
    return jsonb_build_object('rows', v_rows, 'snapshot', v_snapshot, 'summary', v_summary);
end;
$$;

create function doh_drugs_private.begin_import(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare v_job doh_drugs_private.imports;
begin
    insert into doh_drugs_private.imports (
        created_by, file_name, file_hash, release_date, effective_date, expected_rows, base_snapshot
    ) values (
        auth.uid(), p->>'file_name', p->>'file_hash', (p->>'release_date')::date,
        (p->>'effective_date')::date, (p->>'expected_rows')::integer, doh_drugs_private.snapshot()
    ) returning * into v_job;
    return to_jsonb(v_job);
end;
$$;

create function doh_drugs_private.stage(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare
    v_job doh_drugs_private.imports := doh_drugs_private.job((p->>'id')::uuid);
    v_input jsonb; v_data jsonb; v_typed public."UPP_drugs"; v_existing jsonb;
    v_count integer; v_keys text[] := doh_drugs_private.fields();
begin
    if v_job.status <> 'uploading' then
        raise exception 'This import has already been reviewed.' using errcode = 'PT409';
    end if;
    if jsonb_typeof(p->'rows') is distinct from 'array' or jsonb_array_length(p->'rows') not between 1 and 5000 then
        raise exception 'Upload between 1 and 5000 rows per batch.' using errcode = '22023';
    end if;
    for v_input in select value from jsonb_array_elements(p->'rows') loop
        if not (v_input ?& (v_keys || array['source_row'])) or
           exists(select 1 from jsonb_object_keys(v_input) k where not k = any(v_keys || array['source_row'])) then
            raise exception 'The import does not match the 32-column Drugs template.' using errcode = '22023';
        end if;
        select * into v_typed from jsonb_populate_record(null::public."UPP_drugs",
            v_input || jsonb_build_object('release_date', v_job.release_date, 'effective_date', v_job.effective_date));
        if nullif(btrim(v_typed.drug_code), '') is null or
           v_typed.source_row is null or v_typed.source_row not between 1 and v_job.expected_rows then
            raise exception 'Invalid Drug Code or source row.' using errcode = '22023';
        end if;
        v_data := to_jsonb(v_typed);
        if exists(select 1 from jsonb_each_text(v_data) e
                  where e.value in ('NaN', 'Infinity', '-Infinity') and e.key = any(array[
                    'package_price_to_public','package_price_to_pharmacy','unit_price_to_public',
                    'unit_price_to_pharmacy','unit_markup','package_markup',
                    'thiqa_max_reimbursement_price_package','thiqa_co_pay_amount_package','basic_co_pay_amount_package'])) then
            raise exception 'Invalid numeric value in the Drugs file.' using errcode = '22023';
        end if;
        insert into doh_drugs_private.staged_rows values (v_job.id, v_typed.source_row, v_typed.drug_code, v_data)
        on conflict (import_id, source_row) do nothing;
        if not found then
            select payload into v_existing from doh_drugs_private.staged_rows
            where import_id = v_job.id and source_row = v_typed.source_row;
            if v_existing is distinct from v_data then
                raise exception 'A different row was already uploaded at this position.' using errcode = 'PT409';
            end if;
        end if;
    end loop;
    select count(*) into v_count from doh_drugs_private.staged_rows where import_id = v_job.id;
    if v_count > v_job.expected_rows then
        raise exception 'Too many rows were uploaded.' using errcode = '22023';
    end if;
    return jsonb_build_object('uploaded', v_count, 'total', v_job.expected_rows);
end;
$$;

create function doh_drugs_private.review(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare
    v_job doh_drugs_private.imports := doh_drugs_private.job((p->>'id')::uuid);
    v_total integer; v_added integer; v_updated integer; v_missing integer; v_summary jsonb;
begin
    if v_job.status <> 'uploading' then return to_jsonb(v_job); end if;
    select count(*) into v_total from doh_drugs_private.staged_rows where import_id = v_job.id;
    if v_total <> v_job.expected_rows then
        raise exception 'The complete file must be uploaded before review.' using errcode = '22023';
    end if;
    lock table public."UPP_drugs" in share mode;
    if doh_drugs_private.snapshot() <> v_job.base_snapshot then
        raise exception 'The drug list changed. Create a fresh import preview.' using errcode = 'PT409';
    end if;
    insert into doh_drugs_private.changes(import_id, drug_code, kind, before_row, after_row, fields)
    select v_job.id, s.drug_code,
           case when d.drug_code is null then 'added' else 'updated' end,
           case when d.drug_code is not null then doh_drugs_private.display_row(to_jsonb(d)) end,
           doh_drugs_private.display_row(s.payload),
           diff.fields
    from doh_drugs_private.staged_rows s
    left join public."UPP_drugs" d on d.drug_code = s.drug_code
    cross join lateral (
        select array_agg(k order by ord) as fields
        from unnest(doh_drugs_private.fields()) with ordinality keys(k, ord)
        where d.drug_code is null or to_jsonb(d)->k is distinct from s.payload->k
    ) diff
    where s.import_id = v_job.id and (d.drug_code is null or cardinality(diff.fields) > 0);
    insert into doh_drugs_private.changes(import_id, drug_code, kind, before_row, after_row, fields)
    select v_job.id, d.drug_code, 'not_in_file',
           jsonb_build_object('drug_code', d.drug_code, 'package_name', d.package_name),
           jsonb_build_object('drug_code', d.drug_code, 'package_name', d.package_name), '{}'::text[]
    from public."UPP_drugs" d
    where not exists(select 1 from doh_drugs_private.staged_rows s where s.import_id = v_job.id and s.drug_code = d.drug_code);
    select count(*) filter(where kind = 'added'), count(*) filter(where kind = 'updated'),
           count(*) filter(where kind = 'not_in_file')
    into v_added, v_updated, v_missing
    from doh_drugs_private.changes where import_id = v_job.id;
    select jsonb_build_object(
        'added', v_added, 'updated', v_updated, 'unchanged', v_total - v_added - v_updated,
        'not_in_file', v_missing, 'report_rows', v_added + v_updated + v_missing,
        'before_total', count(*), 'after_total', count(*) + v_added,
        'before_release_date', coalesce((select release_date from doh_drugs_private.imports where status = 'applied' order by applied_at desc limit 1), max(release_date)),
        'before_effective_date', coalesce((select effective_date from doh_drugs_private.imports where status = 'applied' order by applied_at desc limit 1), max(effective_date)),
        'after_release_date', v_job.release_date, 'after_effective_date', v_job.effective_date
    ) into v_summary from public."UPP_drugs";
    update doh_drugs_private.imports set status = 'reviewed', summary = v_summary
    where id = v_job.id returning * into v_job;
    return to_jsonb(v_job);
end;
$$;

create function doh_drugs_private.apply_import(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare
    v_job doh_drugs_private.imports := doh_drugs_private.job((p->>'id')::uuid);
    v_columns text; v_select text; v_update text;
begin
    if v_job.status = 'applied' then return to_jsonb(v_job); end if;
    if v_job.status <> 'reviewed' then
        raise exception 'Review the before-and-after report first.' using errcode = '22023';
    end if;
    perform set_config('lock_timeout', '15s', true);
    lock table public."UPP_drugs" in share row exclusive mode;
    if doh_drugs_private.snapshot() <> v_job.base_snapshot then
        raise exception 'The drug list changed. Create a fresh import preview.' using errcode = 'PT409';
    end if;
    select string_agg(format('%I', a), ','),
           string_agg(format('r.%I', a), ','),
           string_agg(format('%I = excluded.%I', a, a), ',')
    into v_columns, v_select, v_update
    from unnest(array['release_date','effective_date'] || doh_drugs_private.fields()) a;
    execute format(
        'insert into public."UPP_drugs" as target (source_row,%s)
         select coalesce(d.source_row,nextval(''public.doh_drugs_source_row_seq'')::integer),%s
         from doh_drugs_private.staged_rows s
         cross join lateral jsonb_populate_record(null::public."UPP_drugs",s.payload) r
         left join public."UPP_drugs" d on d.drug_code = s.drug_code
         where s.import_id = $1
         on conflict (drug_code) do update set %s
         where (to_jsonb(target) - ''source_row'') is distinct from (to_jsonb(excluded) - ''source_row'')',
         v_columns, v_select, v_update
    ) using v_job.id;
    update doh_drugs_private.imports set status = 'applied', applied_at = clock_timestamp()
    where id = v_job.id returning * into v_job;
    delete from doh_drugs_private.staged_rows where import_id = v_job.id;
    return to_jsonb(v_job);
end;
$$;

create function doh_drugs_private.workspace(p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public
as $$
declare v_job doh_drugs_private.imports; v_rows jsonb; v_limit integer; v_after bigint;
begin
    if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
        raise exception 'Inventory access is required.' using errcode = '42501';
    end if;
    case p_action
    when 'page' then return doh_drugs_private.page(p_payload);
    when 'begin' then return doh_drugs_private.begin_import(p_payload);
    when 'stage' then return doh_drugs_private.stage(p_payload);
    when 'review' then return doh_drugs_private.review(p_payload);
    when 'apply' then return doh_drugs_private.apply_import(p_payload);
    when 'imports' then
        select coalesce(jsonb_agg(to_jsonb(j) order by created_at desc), '[]') into v_rows
        from (select * from doh_drugs_private.imports
              where status = 'applied' or (created_by = auth.uid() and status = 'reviewed')
              order by created_at desc limit 30) j;
        return v_rows;
    when 'changes' then
        v_job := doh_drugs_private.job((p_payload->>'id')::uuid, false);
        v_limit := coalesce((p_payload->>'limit')::integer, 5000);
        v_after := coalesce((p_payload->>'after')::bigint, 0);
        if v_limit not between 1 and 5000 or v_after < 0 then
            raise exception 'Invalid report batch.' using errcode = '22023';
        end if;
        select coalesce(jsonb_agg(to_jsonb(r) order by id), '[]') into v_rows
        from (select id, drug_code, kind, before_row, after_row, fields
              from doh_drugs_private.changes where import_id = v_job.id and id > v_after
              order by id limit v_limit) r;
        return jsonb_build_object('rows', v_rows, 'total', coalesce((v_job.summary->>'report_rows')::integer,0));
    else raise exception 'Unknown DOH Drug action.' using errcode = '22023';
    end case;
end;
$$;

revoke all on all tables in schema doh_drugs_private from public, anon, authenticated;
revoke all on all sequences in schema doh_drugs_private from public, anon, authenticated;
revoke all on all functions in schema doh_drugs_private from public, anon, authenticated;
grant execute on function doh_drugs_private.workspace(text, jsonb) to authenticated;
create function public.doh_drugs_workspace(p_action text, p_payload jsonb default '{}')
returns jsonb language sql security invoker set search_path = pg_catalog, public
as $$ select doh_drugs_private.workspace(p_action, p_payload); $$;
revoke all on function public.doh_drugs_workspace(text, jsonb) from public, anon;
grant execute on function public.doh_drugs_workspace(text, jsonb) to authenticated;
notify pgrst, 'reload schema';
