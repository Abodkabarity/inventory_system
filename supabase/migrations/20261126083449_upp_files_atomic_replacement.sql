-- UPP Files imports are complete snapshots, not incremental updates.
-- Existing reports/history, export RPCs, source schemas and access guards remain.
create or replace function upp_files_private.review(ds text,p jsonb)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
  j upp_files_private.imports:=upp_files_private.job(ds,(p->>'id')::uuid);
  total integer; first_row integer; last_row integer;
begin
  if j.status='applied' then return to_jsonb(j); end if;
  if j.status='reviewed' then
    if j.summary->>'mode' is distinct from 'replace' then
      raise exception 'Start a new import to replace this dataset.' using errcode='PT409';
    end if;
    return to_jsonb(j);
  end if;
  if j.status<>'uploading' then
    raise exception 'Start a new import to replace this dataset.' using errcode='PT409';
  end if;
  select count(*),min(source_row),max(source_row) into total,first_row,last_row
    from upp_files_private.staged_rows where import_id=j.id;
  if total<>j.expected_rows or first_row<>1 or last_row<>j.expected_rows then
    raise exception 'Upload the complete file before replacing data.' using errcode='22023';
  end if;
  -- Validate completeness only; do not compare old/new records or create changes.
  update upp_files_private.imports set status='reviewed',review_after=0,
    summary=jsonb_build_object('mode','replace','records',total)
    where id=j.id returning * into j;
  return to_jsonb(j);
end $$;

create or replace function upp_files_private.apply_import(ds text,p jsonb)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
  cfg jsonb:=upp_files_private.config(ds);
  j upp_files_private.imports:=upp_files_private.job(ds,(p->>'id')::uuid);
  columns_sql text; select_sql text; seq text;
  staged integer; inserted integer; stored integer;
begin
  if j.status='applied' then return to_jsonb(j); end if;
  if j.status<>'reviewed' or j.summary->>'mode' is distinct from 'replace' then
    raise exception 'Validate a complete replacement file first.' using errcode='22023';
  end if;
  select count(*) into staged from upp_files_private.staged_rows where import_id=j.id;
  if staged<>j.expected_rows then
    raise exception 'The replacement file is incomplete.' using errcode='22023';
  end if;
  execute format('lock table public.%I in share row exclusive mode',cfg->>'table');
  -- This checksum prevents stale writes; it does not build a comparison report.
  if upp_files_private.snapshot(ds)<>j.base_snapshot then
    raise exception 'The dataset changed. Start a new replacement import.' using errcode='PT409';
  end if;
  select string_agg(format('%I',k),','),string_agg(format('r.%I',k),',')
    into columns_sql,select_sql from jsonb_array_elements_text(cfg->'fields') k;
  seq:='public.'||lower(cfg->>'table')||'_row_seq';
  -- DELETE + INSERT are in the same RPC transaction. A failed insert, timeout or
  -- verification rolls back the deletion as well. Other datasets are not touched.
  execute format('delete from public.%I',cfg->>'table');
  execute format($q$
    insert into public.%I(source_row,%s)
    select nextval(%L)::integer,%s from upp_files_private.staged_rows s
    cross join lateral jsonb_populate_record(null::public.%I,s.payload) r
    where s.import_id=$1 order by s.source_row
  $q$,cfg->>'table',columns_sql,seq,select_sql,cfg->>'table') using j.id;
  get diagnostics inserted=row_count;
  execute format('select count(*) from public.%I',cfg->>'table') into stored;
  if inserted<>j.expected_rows or stored<>j.expected_rows then
    raise exception 'The replacement could not be verified.' using errcode='22023';
  end if;
  update upp_files_private.imports set status='applied',applied_at=clock_timestamp(),
    summary=jsonb_build_object('mode','replace','records',stored)
    where id=j.id returning * into j;
  delete from upp_files_private.staged_rows where import_id=j.id;
  return to_jsonb(j);
end $$;

-- Helpers remain callable only through the existing active-Inventory gateway.
revoke all on function upp_files_private.review(text,jsonb) from public,anon,authenticated;
revoke all on function upp_files_private.apply_import(text,jsonb) from public,anon,authenticated;
notify pgrst,'reload schema';
