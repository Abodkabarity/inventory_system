-- Replace full-table DELETE rejected by the API safeupdate guard with TRUNCATE.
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
  execute format('lock table public.%I in access exclusive mode',cfg->>'table');
  -- This checksum prevents stale writes; it does not build a comparison report.
  if upp_files_private.snapshot(ds)<>j.base_snapshot then
    raise exception 'The dataset changed. Start a new replacement import.' using errcode='PT409';
  end if;
  select string_agg(format('%I',k),','),string_agg(format('r.%I',k),',')
    into columns_sql,select_sql from jsonb_array_elements_text(cfg->'fields') k;
  seq:='public.'||lower(cfg->>'table')||'_row_seq';
  -- TRUNCATE + INSERT share one transaction. Keep existing sequences and never
  -- cascade into another table. Insert/verification failure restores old records.
  execute format('truncate table public.%I continue identity restrict',cfg->>'table');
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

revoke all on function upp_files_private.apply_import(text,jsonb) from public,anon,authenticated;
notify pgrst,'reload schema';
