-- DOH imports are complete catalog snapshots. Keep legacy reports as recorded.
alter table doh_drugs_private.changes drop constraint changes_kind_check;
alter table doh_drugs_private.changes add constraint changes_kind_check
    check (kind in ('added','updated','not_in_file','removed','code_changed'));

create table public."UPP_drugs_changes" (
    id bigint generated always as identity primary key,
    import_id uuid not null references doh_drugs_private.imports(id) on delete restrict,
    drug_code text not null,
    change_kind text not null check (change_kind in ('added','updated','removed','code_changed')),
    previous_drug_code text,
    new_drug_code text,
    before_row jsonb,
    after_row jsonb,
    fields text[] not null,
    match_method text not null check (match_method in ('same_drug_code','unique_product_signature','unmatched')),
    applied_by uuid not null,
    applied_at timestamptz not null,
    file_name text not null,
    file_hash text not null,
    release_date date not null,
    effective_date date not null,
    unique(import_id, drug_code)
);
create index upp_drugs_changes_previous_code_idx on public."UPP_drugs_changes"(previous_drug_code);
create index upp_drugs_changes_new_code_idx on public."UPP_drugs_changes"(new_drug_code);
alter table public."UPP_drugs_changes" enable row level security;
revoke all on public."UPP_drugs_changes" from public, anon, authenticated;
grant select on public."UPP_drugs_changes" to authenticated;
grant all on public."UPP_drugs_changes" to service_role;
grant usage, select on sequence public."UPP_drugs_changes_id_seq" to service_role;
create policy inventory_reads_applied_doh_changes on public."UPP_drugs_changes"
    for select to authenticated using (
        (select auth.uid()) is not null and (select public.item_tracker_my_role()) = 'inventory'
    );
comment on table public."UPP_drugs_changes" is
    'Applied-only DOH catalog audit. Complete before/after rows; absent codes are removed from UPP_drugs, not from this history.';

-- A name alone never identifies a replacement code. All eight attributes must
-- be present and identical, and the signature must be unique in BOTH catalogs.
create function doh_drugs_private.product_signature(p_row jsonb)
returns text[] language plpgsql immutable security invoker
set search_path = pg_catalog, public
as $$
declare v_key text; v_value text; v_result text[] := '{}';
begin
    foreach v_key in array array['package_name','generic_code','generic_name','strength',
        'dosage_form','package_size','manufacturer_name','agent_name'] loop
        v_value := nullif(lower(btrim(regexp_replace(p_row->>v_key, '[[:space:]]+', ' ', 'g'))), '');
        if v_value is null then return null; end if;
        v_result := array_append(v_result, v_value);
    end loop;
    return v_result;
end;
$$;
revoke all on function doh_drugs_private.product_signature(jsonb) from public, anon, authenticated;

-- A newly uploaded import has no per-ID planner statistics yet. A bounded row
-- estimate prevents quadratic nested loops over two materialized catalogs.
create function doh_drugs_private.review_rows(p_id uuid)
returns table(drug_code text,payload jsonb)
language plpgsql stable security invoker rows 4000
set search_path = pg_catalog, public
as $$
begin
    return query select s.drug_code,s.payload from doh_drugs_private.staged_rows s where s.import_id=p_id;
end;
$$;
revoke all on function doh_drugs_private.review_rows(uuid) from public, anon, authenticated;

-- Review is resumable and bounded by the client's shared row batch size.
-- Only signature matching needs the two complete catalogs; field comparisons
-- run in indexed batches, so changing every code cannot exceed one API request.
alter table doh_drugs_private.imports drop constraint imports_status_check;
alter table doh_drugs_private.imports add constraint imports_status_check
    check(status in ('uploading','reviewing','reviewed','applied'));
create table doh_drugs_private.code_matches (
    import_id uuid not null references doh_drugs_private.imports(id) on delete cascade,
    previous_drug_code text not null,
    new_drug_code text not null,
    primary key(import_id,previous_drug_code),
    unique(import_id,new_drug_code)
);
alter table doh_drugs_private.code_matches enable row level security;
revoke all on doh_drugs_private.code_matches from public,anon,authenticated;

create or replace function doh_drugs_private.review(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare
    v_job doh_drugs_private.imports := doh_drugs_private.job((p->>'id')::uuid);
    v_limit integer := (p->>'limit')::integer;
    v_total integer; v_count integer; v_cursor integer; v_next integer;
    v_added integer; v_updated integer; v_removed integer; v_codes integer;
    v_summary jsonb; v_phase text;
begin
    if v_job.status in ('reviewed','applied') then return to_jsonb(v_job); end if;
    if v_limit is null or v_limit not between 1 and 5000 then
        raise exception 'Supply a review batch limit between 1 and 5000.' using errcode='22023';
    end if;
    perform set_config('lock_timeout','5s',true);
    lock table public."UPP_drugs" in share mode;
    if doh_drugs_private.snapshot() <> v_job.base_snapshot then
        raise exception 'The drug list changed. Create a fresh import preview.' using errcode='PT409';
    end if;
    if v_job.status='uploading' then
        update doh_drugs_private.staged_rows s set payload = (
            select jsonb_object_agg(key, case when jsonb_typeof(value) = 'string'
                then to_jsonb(replace(replace(value #>> '{}',chr(13)||chr(10),chr(10)),chr(13),chr(10)))
                else value end) from jsonb_each(s.payload)
        ) where s.import_id=v_job.id and position(chr(92)||'r' in s.payload::text)>0;
        select count(*) into v_total from doh_drugs_private.staged_rows where import_id=v_job.id;
        if v_total <> v_job.expected_rows then
            raise exception 'The complete file must be uploaded before review.' using errcode='22023';
        end if;
    with old_rows as materialized (
        select drug_code, to_jsonb(d) as payload from public."UPP_drugs" d
    ), new_rows as materialized (
        select drug_code, payload from doh_drugs_private.review_rows(v_job.id)
    ), missing as materialized (
        select o.* from old_rows o where not exists(select 1 from new_rows n where n.drug_code = o.drug_code)
    ), introduced as materialized (
        select n.* from new_rows n where not exists(select 1 from old_rows o where o.drug_code = n.drug_code)
    ), candidate_names as materialized (
        select lower(btrim(regexp_replace(payload->>'package_name','[[:space:]]+',' ','g'))) as name from missing
        intersect
        select lower(btrim(regexp_replace(payload->>'package_name','[[:space:]]+',' ','g'))) from introduced
    ), old_signatures as materialized (
        select o.drug_code, doh_drugs_private.product_signature(o.payload) as signature
        from old_rows o join candidate_names c on
            lower(btrim(regexp_replace(o.payload->>'package_name','[[:space:]]+',' ','g'))) = c.name
    ), new_signatures as materialized (
        select n.drug_code, doh_drugs_private.product_signature(n.payload) as signature
        from new_rows n join candidate_names c on
            lower(btrim(regexp_replace(n.payload->>'package_name','[[:space:]]+',' ','g'))) = c.name
    ), old_unique as materialized (
        select signature, case when count(*)=1 then min(drug_code) end as drug_code from old_signatures
        where signature is not null group by signature
    ), new_unique as materialized (
        select signature, case when count(*)=1 then min(drug_code) end as drug_code from new_signatures
        where signature is not null group by signature
    ), pairs as materialized (
        select o.drug_code as old_code, n.drug_code as new_code
        from old_unique o join new_unique n using(signature)
        join missing m on m.drug_code = o.drug_code
        join introduced i on i.drug_code = n.drug_code
    )
    insert into doh_drugs_private.code_matches(import_id,previous_drug_code,new_drug_code)
    select v_job.id,old_code,new_code from pairs;

        select jsonb_build_object(
            'mode','snapshot','review_phase','new','review_cursor',0,'reviewed_rows',0,
            'review_total',v_total+count(*),'before_total',count(*),'after_total',v_total,
            'before_release_date',coalesce((select release_date from doh_drugs_private.imports where status='applied' order by applied_at desc limit 1),max(release_date)),
            'before_effective_date',coalesce((select effective_date from doh_drugs_private.imports where status='applied' order by applied_at desc limit 1),max(effective_date)),
            'after_release_date',v_job.release_date,'after_effective_date',v_job.effective_date
        ) into v_summary from public."UPP_drugs";
        update doh_drugs_private.imports set status='reviewing',summary=v_summary
        where id=v_job.id returning * into v_job;
        return to_jsonb(v_job);
    end if;
    v_summary := v_job.summary;
    v_phase := v_summary->>'review_phase';
    v_cursor := (v_summary->>'review_cursor')::integer;
    if v_phase='new' then
        select count(*),max(source_row) into v_count,v_next from (
            select source_row from doh_drugs_private.staged_rows
            where import_id=v_job.id and source_row>v_cursor order by source_row limit v_limit
        ) batch;
        with joined as materialized (
            select s.drug_code,s.payload as after_row,to_jsonb(d) as before_row,m.previous_drug_code
            from doh_drugs_private.staged_rows s
            left join doh_drugs_private.code_matches m on m.import_id=s.import_id and m.new_drug_code=s.drug_code
            left join public."UPP_drugs" d on d.drug_code=coalesce(m.previous_drug_code,s.drug_code)
            where s.import_id=v_job.id and s.source_row>v_cursor and s.source_row<=v_next
        ), changed as materialized (
            select * from joined where before_row is null or previous_drug_code is not null or
                (before_row-array['source_row','release_date','effective_date']) is distinct from
                (after_row-array['source_row','release_date','effective_date'])
        )
        insert into doh_drugs_private.changes(import_id,drug_code,kind,before_row,after_row,fields)
        select v_job.id,s.drug_code,
            case when s.before_row is null then 'added' when s.previous_drug_code is not null then 'code_changed' else 'updated' end,
            doh_drugs_private.display_row(s.before_row),doh_drugs_private.display_row(s.after_row),
            case when s.before_row is null then doh_drugs_private.fields()
            else array(select f.key from jsonb_each(s.after_row) f
                where f.key<>all(array['source_row','release_date','effective_date']) and
                    s.before_row->f.key is distinct from f.value
                order by array_position(doh_drugs_private.fields(),f.key)) end
        from changed s;
        if coalesce(v_next,0)>=v_job.expected_rows then
            v_phase := 'old'; v_next := 0;
        end if;
    elsif v_phase='old' then
        select count(*),max(source_row) into v_count,v_next from (
            select source_row from public."UPP_drugs" where source_row>v_cursor order by source_row limit v_limit
        ) batch;
        insert into doh_drugs_private.changes(import_id,drug_code,kind,before_row,after_row,fields)
        select v_job.id,d.drug_code,'removed',doh_drugs_private.display_row(to_jsonb(d)),null,doh_drugs_private.fields()
        from public."UPP_drugs" d
        where d.source_row>v_cursor and d.source_row<=v_next and
            not exists(select 1 from doh_drugs_private.staged_rows s where s.import_id=v_job.id and s.drug_code=d.drug_code) and
            not exists(select 1 from doh_drugs_private.code_matches m where m.import_id=v_job.id and m.previous_drug_code=d.drug_code);
        if v_count<v_limit then v_phase := 'complete'; end if;
    else
        raise exception 'Invalid import review progress. Create a fresh preview.' using errcode='PT409';
    end if;
    v_summary := v_summary || jsonb_build_object('review_phase',v_phase,'review_cursor',coalesce(v_next,v_cursor),
        'reviewed_rows',(v_summary->>'reviewed_rows')::integer+v_count);
    if v_phase='complete' then
        select count(*) filter(where kind='added'),count(*) filter(where kind='updated'),
            count(*) filter(where kind='removed'),count(*) filter(where kind='code_changed')
        into v_added,v_updated,v_removed,v_codes from doh_drugs_private.changes where import_id=v_job.id;
        v_summary := v_summary || jsonb_build_object(
            'added',v_added,'updated',v_updated,'removed',v_removed,'code_changed',v_codes,'not_in_file',0,
            'unchanged',v_job.expected_rows-v_added-v_updated-v_codes,
            'report_rows',v_added+v_updated+v_removed+v_codes);
    end if;
    update doh_drugs_private.imports set summary=v_summary,
        status=case when v_phase='complete' then 'reviewed' else 'reviewing' end
    where id=v_job.id returning * into v_job;
    return to_jsonb(v_job);
end;
$$;

create or replace function doh_drugs_private.apply_import(p jsonb)
returns jsonb language plpgsql security invoker
set search_path = pg_catalog, public
as $$
declare
    v_job doh_drugs_private.imports := doh_drugs_private.job((p->>'id')::uuid);
    v_columns text; v_select text; v_count integer; v_applied_at timestamptz;
begin
    if v_job.status = 'applied' then return to_jsonb(v_job); end if;
    if v_job.status <> 'reviewed' then
        raise exception 'Review the before-and-after report first.' using errcode='22023';
    end if;
    if v_job.summary->>'mode' is distinct from 'snapshot' then
        raise exception 'Import behavior changed. Create a fresh import preview.' using errcode='PT409';
    end if;
    select count(*) into v_count from doh_drugs_private.staged_rows where import_id=v_job.id;
    if v_count <> v_job.expected_rows then
        raise exception 'The complete file must be uploaded before applying.' using errcode='22023';
    end if;
    perform set_config('lock_timeout','5s',true);
    lock table public."UPP_drugs" in access exclusive mode;
    if doh_drugs_private.snapshot() <> v_job.base_snapshot then
        raise exception 'The drug list changed. Create a fresh import preview.' using errcode='PT409';
    end if;
    v_applied_at := clock_timestamp();
    insert into public."UPP_drugs_changes" (
        import_id,drug_code,change_kind,previous_drug_code,new_drug_code,before_row,after_row,fields,
        match_method,applied_by,applied_at,file_name,file_hash,release_date,effective_date
    ) select v_job.id,drug_code,kind,before_row->>'drug_code',after_row->>'drug_code',before_row,after_row,fields,
        case kind when 'updated' then 'same_drug_code' when 'code_changed' then 'unique_product_signature' else 'unmatched' end,
        v_job.created_by,v_applied_at,v_job.file_name,v_job.file_hash,v_job.release_date,v_job.effective_date
    from doh_drugs_private.changes where import_id=v_job.id;

    select string_agg(format('%I',a),',' order by ord), string_agg(format('r.%I',a),',' order by ord)
    into v_columns,v_select
    from unnest(array['release_date','effective_date'] || doh_drugs_private.fields()) with ordinality keys(a,ord);
    -- Safeupdate disallows unqualified DELETE. TRUNCATE and the complete INSERT
    -- share this transaction: any error restores both the catalog and its audit.
    truncate table public."UPP_drugs" continue identity restrict;
    execute format('insert into public."UPP_drugs" (source_row,%s)
        select nextval(''public.doh_drugs_source_row_seq'')::integer,%s
        from doh_drugs_private.staged_rows s
        cross join lateral jsonb_populate_record(null::public."UPP_drugs",s.payload) r
        where s.import_id=$1 order by s.source_row',v_columns,v_select) using v_job.id;
    get diagnostics v_count = row_count;
    if v_count <> v_job.expected_rows then
        raise exception 'Catalog row count does not match the complete file.' using errcode='22023';
    end if;
    update doh_drugs_private.imports set status='applied',applied_at=v_applied_at
    where id=v_job.id returning * into v_job;
    delete from doh_drugs_private.staged_rows where import_id=v_job.id;
    delete from doh_drugs_private.code_matches where import_id=v_job.id;
    return to_jsonb(v_job);
end;
$$;

notify pgrst, 'reload schema';
