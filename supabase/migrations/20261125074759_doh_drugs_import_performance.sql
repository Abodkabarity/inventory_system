-- Optimize the existing DOH import without changing comparison/apply semantics.
-- Convert only the nine decimal fields, without regrouping all 35 JSON fields.
create or replace function doh_drugs_private.display_row(p_row jsonb)
returns jsonb language sql immutable security invoker
set search_path = pg_catalog, public
as $$
select case when p_row is null then null else p_row || jsonb_build_object(
    'package_price_to_public', p_row->>'package_price_to_public',
    'package_price_to_pharmacy', p_row->>'package_price_to_pharmacy',
    'unit_price_to_public', p_row->>'unit_price_to_public',
    'unit_price_to_pharmacy', p_row->>'unit_price_to_pharmacy',
    'unit_markup', p_row->>'unit_markup',
    'package_markup', p_row->>'package_markup',
    'thiqa_max_reimbursement_price_package', p_row->>'thiqa_max_reimbursement_price_package',
    'thiqa_co_pay_amount_package', p_row->>'thiqa_co_pay_amount_package',
    'basic_co_pay_amount_package', p_row->>'basic_co_pay_amount_package'
) end;
$$;

create or replace function doh_drugs_private.stage(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare
    v_job doh_drugs_private.imports := doh_drugs_private.job((p->>'id')::uuid);
    v_keys text[] := doh_drugs_private.fields() || array['source_row'];
    v_rows jsonb; v_invalid boolean; v_count integer;
begin
    if v_job.status <> 'uploading' then
        raise exception 'This import has already been reviewed.' using errcode = 'PT409';
    end if;
    if jsonb_typeof(p->'rows') is distinct from 'array' or
       jsonb_array_length(p->'rows') not between 1 and 5000 then
        raise exception 'Upload between 1 and 5000 rows per batch.' using errcode = '22023';
    end if;
    if exists (
        select 1 from jsonb_array_elements(p->'rows') r
        where not (r ?& v_keys) or exists (
            select 1 from jsonb_object_keys(r) k where not k = any(v_keys)
        )
    ) then
        raise exception 'The import does not match the 32-column Drugs template.' using errcode = '22023';
    end if;
    -- Type and validate the complete batch once, then insert it as one set.
    select jsonb_agg(to_jsonb(r) || jsonb_build_object(
               'release_date', v_job.release_date, 'effective_date', v_job.effective_date)),
           bool_or(nullif(btrim(r.drug_code), '') is null or
               r.source_row is null or r.source_row not between 1 and v_job.expected_rows or
               array[r.package_price_to_public,r.package_price_to_pharmacy,
                     r.unit_price_to_public,r.unit_price_to_pharmacy,r.unit_markup,r.package_markup,
                     r.thiqa_max_reimbursement_price_package,r.thiqa_co_pay_amount_package,
                     r.basic_co_pay_amount_package] && array['NaN','Infinity','-Infinity']::numeric[])
    into v_rows, v_invalid
    from jsonb_populate_recordset(null::public."UPP_drugs", p->'rows') r;
    if v_invalid then
        raise exception 'Invalid Drug Code, source row or numeric value.' using errcode = '22023';
    end if;
    if exists (
        select 1 from jsonb_array_elements(v_rows) r
        group by (r->>'source_row')::integer having count(distinct r) > 1
    ) or exists (
        select 1 from jsonb_array_elements(v_rows) r
        join doh_drugs_private.staged_rows s on s.import_id = v_job.id and
            s.source_row = (r->>'source_row')::integer
        where s.payload is distinct from r
    ) then
        raise exception 'A different row was already uploaded at this position.' using errcode = 'PT409';
    end if;
    insert into doh_drugs_private.staged_rows(import_id, source_row, drug_code, payload)
    select v_job.id, (r->>'source_row')::integer, r->>'drug_code', r
    from jsonb_array_elements(v_rows) r
    on conflict (import_id, source_row) do nothing;
    select count(*) into v_count from doh_drugs_private.staged_rows where import_id = v_job.id;
    if v_count > v_job.expected_rows then
        raise exception 'Too many rows were uploaded.' using errcode = '22023';
    end if;
    return jsonb_build_object('uploaded', v_count, 'total', v_job.expected_rows);
end;
$$;

create or replace function doh_drugs_private.review(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare
    v_job doh_drugs_private.imports := doh_drugs_private.job((p->>'id')::uuid);
    v_total integer; v_added integer; v_updated integer; v_missing integer; v_summary jsonb;
begin
    if v_job.status <> 'uploading' then return to_jsonb(v_job); end if;
    -- Resume previews uploaded by the earlier XML reader with CRLF line endings.
    update doh_drugs_private.staged_rows s set payload = (
        select jsonb_object_agg(key, case when jsonb_typeof(value) = 'string'
            then to_jsonb(replace(replace(value #>> '{}', chr(13)||chr(10), chr(10)), chr(13), chr(10)))
            else value end) from jsonb_each(s.payload)
    ) where s.import_id = v_job.id and position(chr(92)||'r' in s.payload::text) > 0;
    select count(*) into v_total from doh_drugs_private.staged_rows where import_id = v_job.id;
    if v_total <> v_job.expected_rows then
        raise exception 'The complete file must be uploaded before review.' using errcode = '22023';
    end if;
    lock table public."UPP_drugs" in share mode;
    if doh_drugs_private.snapshot() <> v_job.base_snapshot then
        raise exception 'The drug list changed. Create a fresh import preview.' using errcode = 'PT409';
    end if;
    -- Materialize each catalog JSON once; compare whole business rows first.
    -- Field-level reports are only computed for changed or newly added drugs.
    with joined as materialized (
        select s.drug_code, s.payload, to_jsonb(d) as before_row
        from doh_drugs_private.staged_rows s
        left join public."UPP_drugs" d on d.drug_code = s.drug_code
        where s.import_id = v_job.id
    ), changed as materialized (
        select * from joined
        where before_row is null or
              (before_row - array['source_row','release_date','effective_date']) is distinct from
              (payload - array['source_row','release_date','effective_date'])
    )
    insert into doh_drugs_private.changes(import_id, drug_code, kind, before_row, after_row, fields)
    select v_job.id, s.drug_code,
           case when s.before_row is null then 'added' else 'updated' end,
           doh_drugs_private.display_row(s.before_row),
           doh_drugs_private.display_row(s.payload),
           diff.fields
    from changed s
    cross join lateral (
        select array_agg(k order by ord) as fields
        from unnest(doh_drugs_private.fields()) with ordinality keys(k, ord)
        where s.before_row is null or s.before_row->k is distinct from s.payload->k
    ) diff;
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

create or replace function doh_drugs_private.apply_import(p jsonb)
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
         where s.import_id = $1 and
               (d.drug_code is null or (to_jsonb(d) - ''source_row'') is distinct from (s.payload - ''source_row''))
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

notify pgrst, 'reload schema';
