create schema if not exists upp_files_private;
revoke all on schema upp_files_private from public, anon;
grant usage on schema upp_files_private to authenticated;

create unique index upp_disbursements_identity on public."UPP_all_disbursements"(facility_identifier, product_identifier);
create unique index upp_fulfillments_identity on public."UPP_fulfillments"(rdn_number, product_code);
create unique index upp_replenishments_identity on public."UPP_pending_replenishments"(provider, drug_code);

do $$
declare t text; seq text;
begin
  foreach t in array array['UPP_all_disbursements','UPP_fulfillments','UPP_pending_replenishments'] loop
    seq := lower(t) || '_row_seq';
    execute format('create sequence public.%I', seq);
    execute format('select setval(%L,coalesce((select max(source_row) from public.%I),0)+1,false)', 'public.'||seq,t);
    execute format('alter sequence public.%I owned by public.%I.source_row',seq,t);
    execute format('alter table public.%I alter column source_row set default nextval(%L)',t,'public.'||seq);
    execute format('grant usage,select on sequence public.%I to service_role',seq);
  end loop;
end $$;

create table upp_files_private.imports(
  id uuid primary key default gen_random_uuid(),
  dataset text not null check(dataset in ('disbursements','fulfillments','replenishments')),
  created_by uuid not null, created_at timestamptz not null default now(), applied_at timestamptz,
  file_name text not null, file_hash text not null,
  expected_rows integer not null check(expected_rows between 1 and 1048575),
  base_snapshot text not null,
  status text not null default 'uploading' check(status in ('uploading','comparing','reviewed','applied')),
  review_after integer not null default 0,
  summary jsonb not null default '{}'
);
create table upp_files_private.staged_rows(
  import_id uuid not null references upp_files_private.imports(id) on delete cascade,
  source_row integer not null check(source_row>0), row_key text not null, payload jsonb not null,
  primary key(import_id,source_row), unique(import_id,row_key)
);
create table upp_files_private.changes(
  id bigint generated always as identity primary key,
  import_id uuid not null references upp_files_private.imports(id) on delete cascade,
  row_key text not null, kind text not null check(kind in ('added','updated','not_in_file')),
  before_row jsonb, after_row jsonb, fields text[] not null,
  unique(import_id,row_key)
);
alter table upp_files_private.imports enable row level security;
alter table upp_files_private.staged_rows enable row level security;
alter table upp_files_private.changes enable row level security;
create index upp_files_applied_history on upp_files_private.imports(dataset,applied_at desc) where status='applied';

create function upp_files_private.config(ds text)
returns jsonb language plpgsql immutable security invoker set search_path=pg_catalog,public as $$
begin
  case ds
  when 'disbursements' then return '{"table":"UPP_all_disbursements","fields":["facility_identifier","product_identifier","total_quantity"],"keys":["facility_identifier","product_identifier"],"number":"total_quantity","timestamps":[]}';
  when 'fulfillments' then return '{"table":"UPP_fulfillments","fields":["date","distributor","provider","status","rdn_number","product_code","product_name","quantity","created_at","updated_at","exported_on"],"keys":["rdn_number","product_code"],"number":"quantity","timestamps":["created_at","updated_at","exported_on"]}';
  when 'replenishments' then return '{"table":"UPP_pending_replenishments","fields":["provider","drug_code","drug_generic_name","to_be_replenished","exported_on"],"keys":["provider","drug_code"],"number":"to_be_replenished","timestamps":["exported_on"]}';
  else raise exception 'Unknown UPP file.' using errcode='22023';
  end case;
end $$;

create function upp_files_private.row_key(ds text,r jsonb)
returns text language sql immutable security invoker set search_path=pg_catalog,public as $$
select case ds
  when 'disbursements' then jsonb_build_array(r->'facility_identifier',r->'product_identifier')
  when 'fulfillments' then jsonb_build_array(r->'rdn_number',r->'product_code')
  when 'replenishments' then jsonb_build_array(r->'provider',r->'drug_code')
end::text;
$$;

create function upp_files_private.display_row(ds text,r jsonb)
returns jsonb language plpgsql immutable security invoker set search_path=pg_catalog,public as $$
declare cfg jsonb:=upp_files_private.config(ds); result jsonb:=r; k text;
begin
  if r is null then return null; end if;
  k:=cfg->>'number';
  if r ? k then result:=jsonb_set(result,array[k],coalesce(to_jsonb(r->>k),'null')); end if;
  for k in select jsonb_array_elements_text(cfg->'timestamps') loop
    if r ? k then result:=jsonb_set(result,array[k],coalesce(to_jsonb(replace(r->>k,'T',' ')),'null')); end if;
  end loop;
  return result;
end $$;

create function upp_files_private.snapshot(ds text)
returns text language plpgsql stable security invoker set search_path=pg_catalog,public as $$
declare result text; cfg jsonb:=upp_files_private.config(ds);
begin
  execute format('select md5(coalesce(string_agg(md5(to_jsonb(d)::text),'''' order by source_row),'''')) from public.%I d',cfg->>'table') into result;
  return result;
end $$;

create function upp_files_private.job(ds text,job_id uuid,writing boolean default true)
returns upp_files_private.imports language plpgsql security invoker set search_path=pg_catalog,public as $$
declare j upp_files_private.imports;
begin
  select * into j from upp_files_private.imports where id=job_id and dataset=ds for update;
  if not found or (j.created_by<>auth.uid() and (writing or j.status<>'applied')) then
    raise exception 'Import was not found.' using errcode='42501';
  end if;
  return j;
end $$;

create function upp_files_private.stage(ds text,p jsonb)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
  cfg jsonb:=upp_files_private.config(ds); j upp_files_private.imports:=upp_files_private.job(ds,(p->>'id')::uuid);
  keys text[]; v_rows jsonb; invalid boolean; total integer;
begin
  if j.status<>'uploading' then raise exception 'This import has already been reviewed.' using errcode='PT409'; end if;
  if jsonb_typeof(p->'rows') is distinct from 'array' or jsonb_array_length(p->'rows') not between 1 and 4000 then
    raise exception 'Upload between 1 and 4000 rows per batch.' using errcode='22023';
  end if;
  select array_agg(k) || array['source_row'] into keys from jsonb_array_elements_text(cfg->'fields') k;
  if exists(select 1 from jsonb_array_elements(p->'rows') r where not (r ?& keys) or
      exists(select 1 from jsonb_object_keys(r) k where not k=any(keys))) then
    raise exception 'The CSV does not match this file template.' using errcode='22023';
  end if;
  execute format('select jsonb_agg(to_jsonb(r)) from jsonb_populate_recordset(null::public.%I,$1) r',cfg->>'table')
    into v_rows using p->'rows';
  select exists(select 1 from jsonb_array_elements(v_rows) r where
    (r->>'source_row')::integer not between 1 and j.expected_rows or
    exists(select 1 from jsonb_each(r) e where e.value='null'::jsonb) or
    r->>(cfg->>'number') in ('NaN','Infinity','-Infinity') or
    exists(select 1 from jsonb_array_elements_text(cfg->'keys') k where nullif(btrim(r->>k),'') is null)) into invalid;
  if invalid then raise exception 'Invalid record identifier, Qty, date or source row.' using errcode='22023'; end if;
  if exists(select 1 from jsonb_array_elements(v_rows) r group by (r->>'source_row')::integer having count(distinct r)>1) or
     exists(select 1 from jsonb_array_elements(v_rows) r join upp_files_private.staged_rows s
       on s.import_id=j.id and s.source_row=(r->>'source_row')::integer where s.payload is distinct from r) then
    raise exception 'A different record was already uploaded at this position.' using errcode='PT409';
  end if;
  insert into upp_files_private.staged_rows(import_id,source_row,row_key,payload)
    select j.id,(r->>'source_row')::integer,upp_files_private.row_key(ds,r),r from jsonb_array_elements(v_rows) r
    on conflict(import_id,source_row) do nothing;
  select count(*) into total from upp_files_private.staged_rows where import_id=j.id;
  return jsonb_build_object('uploaded',total,'total',j.expected_rows);
end $$;

create function upp_files_private.review(ds text,p jsonb)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
  cfg jsonb:=upp_files_private.config(ds); j upp_files_private.imports:=upp_files_private.job(ds,(p->>'id')::uuid);
  total integer; stop_row integer; join_sql text; added integer; updated integer; absent integer; before_total integer;
begin
  if j.status in ('reviewed','applied') then return to_jsonb(j); end if;
  select count(*) into total from upp_files_private.staged_rows where import_id=j.id;
  if total<>j.expected_rows then raise exception 'Upload the complete file before review.' using errcode='22023'; end if;
  execute format('lock table public.%I in share mode',cfg->>'table');
  if upp_files_private.snapshot(ds)<>j.base_snapshot then
    raise exception 'The dataset changed. Create a fresh import preview.' using errcode='PT409';
  end if;
  select string_agg(format('d.%I=s.payload->>%L',k,k),' and ') into join_sql from jsonb_array_elements_text(cfg->'keys') k;
  stop_row:=least(j.expected_rows,j.review_after+4000);
  execute format($q$
    with joined as materialized (
      select s.row_key,s.payload,to_jsonb(d) as old from upp_files_private.staged_rows s
      left join public.%I d on %s where s.import_id=$1 and s.source_row>$2 and s.source_row<=$3
    ), changed as materialized (
      select * from joined where old is null or (old-'source_row') is distinct from (payload-'source_row')
    )
    insert into upp_files_private.changes(import_id,row_key,kind,before_row,after_row,fields)
    select $1,s.row_key,case when old is null then 'added' else 'updated' end,
      upp_files_private.display_row($4,diff.before_row),upp_files_private.display_row($4,diff.after_row),diff.fields
    from changed s cross join lateral (
      select array_agg(k order by ord) fields,jsonb_object_agg(k,old->k) before_row,jsonb_object_agg(k,payload->k) after_row
      from jsonb_array_elements_text($5) with ordinality keys(k,ord)
      where old is null or old->k is distinct from payload->k
    ) diff
  $q$,cfg->>'table',join_sql) using j.id,j.review_after,stop_row,ds,cfg->'fields';
  if stop_row=j.expected_rows then
    execute format($q$
      insert into upp_files_private.changes(import_id,row_key,kind,before_row,after_row,fields)
      select $1,upp_files_private.row_key($2,to_jsonb(d)),'not_in_file',null,null,'{}'::text[]
      from public.%I d where not exists(select 1 from upp_files_private.staged_rows s
        where s.import_id=$1 and %s)
    $q$,cfg->>'table',join_sql) using j.id,ds;
    select count(*) filter(where kind='added'),count(*) filter(where kind='updated'),count(*) filter(where kind='not_in_file')
      into added,updated,absent from upp_files_private.changes where import_id=j.id;
    execute format('select count(*) from public.%I',cfg->>'table') into before_total;
    update upp_files_private.imports set status='reviewed',review_after=stop_row,summary=jsonb_build_object(
      'added',added,'updated',updated,'unchanged',j.expected_rows-added-updated,'not_in_file',absent,
      'report_rows',added+updated+absent,'before_total',before_total,'after_total',before_total+added)
      where id=j.id returning * into j;
  else
    update upp_files_private.imports set status='comparing',review_after=stop_row where id=j.id returning * into j;
  end if;
  return to_jsonb(j);
end $$;

create function upp_files_private.apply_import(ds text,p jsonb)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
  cfg jsonb:=upp_files_private.config(ds); j upp_files_private.imports:=upp_files_private.job(ds,(p->>'id')::uuid);
  columns_sql text; select_sql text; update_sql text; keys_sql text; join_sql text; seq text;
begin
  if j.status='applied' then return to_jsonb(j); end if;
  if j.status<>'reviewed' then raise exception 'Review the import report first.' using errcode='22023'; end if;
  execute format('lock table public.%I in share row exclusive mode',cfg->>'table');
  if upp_files_private.snapshot(ds)<>j.base_snapshot then
    raise exception 'The dataset changed. Create a fresh import preview.' using errcode='PT409';
  end if;
  select string_agg(format('%I',k),','),string_agg(format('r.%I',k),','),string_agg(format('%I=excluded.%I',k,k),',')
    into columns_sql,select_sql,update_sql from jsonb_array_elements_text(cfg->'fields') k;
  select string_agg(format('%I',k),','),string_agg(format('d.%I=s.payload->>%L',k,k),' and ')
    into keys_sql,join_sql from jsonb_array_elements_text(cfg->'keys') k;
  seq:='public.'||lower(cfg->>'table')||'_row_seq';
  execute format($q$
    insert into public.%I as target(source_row,%s)
    select coalesce(d.source_row,nextval(%L)::integer),%s from upp_files_private.staged_rows s
    cross join lateral jsonb_populate_record(null::public.%I,s.payload) r
    left join public.%I d on %s where s.import_id=$1 and
      (d.source_row is null or (to_jsonb(d)-'source_row') is distinct from (s.payload-'source_row'))
    on conflict(%s) do update set %s
    where (to_jsonb(target)-'source_row') is distinct from (to_jsonb(excluded)-'source_row')
  $q$,cfg->>'table',columns_sql,seq,select_sql,cfg->>'table',cfg->>'table',join_sql,keys_sql,update_sql) using j.id;
  update upp_files_private.imports set status='applied',applied_at=clock_timestamp() where id=j.id returning * into j;
  delete from upp_files_private.staged_rows where import_id=j.id;
  return to_jsonb(j);
end $$;

create function upp_files_private.workspace(action text,ds text,p jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare
  cfg jsonb; j upp_files_private.imports; result jsonb; item jsonb; all_items jsonb:='[]';
  v_dataset text; total integer; v_after bigint; batch integer; snap text;
begin
  if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
    raise exception 'Active Inventory access is required.' using errcode='42501';
  end if;
  if action='overview' then
    foreach v_dataset in array array['disbursements','fulfillments','replenishments'] loop
      cfg:=upp_files_private.config(v_dataset);
      execute format('select count(*) from public.%I',cfg->>'table') into total;
      select jsonb_build_object('id',id,'file_name',file_name,'applied_at',applied_at,'summary',summary) into item
        from upp_files_private.imports where imports.dataset=v_dataset and status='applied' order by applied_at desc limit 1;
      all_items:=all_items||jsonb_build_array(jsonb_build_object('dataset',v_dataset,'total',total,'last_import',item));
    end loop;
    return all_items;
  end if;
  cfg:=upp_files_private.config(ds);
  case action
  when 'export' then
    v_after:=coalesce((p->>'after')::bigint,0); batch:=coalesce((p->>'limit')::integer,4000);
    if v_after<0 or batch not between 1 and 4000 then raise exception 'Invalid export batch.' using errcode='22023'; end if;
    execute format('lock table public.%I in share mode',cfg->>'table');
    snap:=upp_files_private.snapshot(ds);
    if p->>'snapshot' is not null and p->>'snapshot'<>snap then
      raise exception 'The dataset changed while exporting. Please retry.' using errcode='PT409';
    end if;
    execute format('select count(*) from public.%I',cfg->>'table') into total;
    execute format('select coalesce(jsonb_agg(upp_files_private.display_row($1,to_jsonb(r)) order by source_row),''[]'') from (select * from public.%I where source_row>$2 order by source_row limit $3) r',cfg->>'table')
      into result using ds,v_after,batch;
    return jsonb_build_object('rows',result,'total',total,'snapshot',snap);
  when 'begin' then
    insert into upp_files_private.imports(dataset,created_by,file_name,file_hash,expected_rows,base_snapshot)
      values(ds,auth.uid(),p->>'file_name',p->>'file_hash',(p->>'expected_rows')::integer,upp_files_private.snapshot(ds)) returning * into j;
    return to_jsonb(j);
  when 'stage' then return upp_files_private.stage(ds,p);
  when 'review' then return upp_files_private.review(ds,p);
  when 'apply' then return upp_files_private.apply_import(ds,p);
  when 'changes' then
    j:=upp_files_private.job(ds,(p->>'id')::uuid,false);
    v_after:=coalesce((p->>'after')::bigint,0); batch:=coalesce((p->>'limit')::integer,4000);
    if v_after<0 or batch not between 1 and 4000 then raise exception 'Invalid report batch.' using errcode='22023'; end if;
    select coalesce(jsonb_agg(to_jsonb(r) order by id),'[]') into result from
      (select id,row_key,kind,before_row,after_row,fields from upp_files_private.changes
       where import_id=j.id and id>v_after order by id limit batch) r;
    return jsonb_build_object('rows',result,'total',coalesce((j.summary->>'report_rows')::integer,0));
  else raise exception 'Unknown UPP action.' using errcode='22023';
  end case;
end $$;

revoke all on all tables in schema upp_files_private from public,anon,authenticated;
revoke all on all sequences in schema upp_files_private from public,anon,authenticated;
revoke all on all functions in schema upp_files_private from public,anon,authenticated;
grant execute on function upp_files_private.workspace(text,text,jsonb) to authenticated;
create function public.upp_files_workspace(p_action text,p_dataset text,p_payload jsonb default '{}')
returns jsonb language sql security invoker set search_path=pg_catalog,public as $$
  select upp_files_private.workspace(p_action,p_dataset,p_payload);
$$;
revoke all on function public.upp_files_workspace(text,text,jsonb) from public,anon;
grant execute on function public.upp_files_workspace(text,text,jsonb) to authenticated;
notify pgrst,'reload schema';
