-- Trusted automation only. No authenticated/anonymous upload endpoint.
create table mobile_picking_private.ledger_api_receipts(
 request_id uuid primary key,payload_hash text not null,response jsonb not null,
 created_at timestamptz not null default clock_timestamp()
);
alter table mobile_picking_private.ledger_api_receipts enable row level security;
revoke all on mobile_picking_private.ledger_api_receipts from public,anon,authenticated,service_role;

create function public.publish_stk_ledger_batch(
 p_request_id uuid default null,p_date date default null,p_source_hash text default null,
 p_rows jsonb default '[]',p_expected_rows integer default null,p_totals jsonb default null,
 p_action text default 'publish',p_expected_revision text default null
) returns jsonb language plpgsql security definer set search_path=''
set statement_timeout='55s' set lock_timeout='15s' as $$
declare op mobile_picking_private.ledger_api_receipts;fingerprint text;revision text;
 n integer;offset_row integer;actual_totals jsonb;result jsonb;identical boolean;difference bigint;
begin
 if (select auth.role()) is distinct from 'service_role' then raise sqlstate '42501' using message='Trusted automation access required.';end if;
 if p_action='status' then
  select * into op from mobile_picking_private.ledger_api_receipts where request_id=p_request_id;
  return coalesce(op.response,jsonb_build_object('status','not_found'));
 end if;
 if p_date is null or p_action is null or p_action not in ('snapshot','publish') then raise sqlstate '22023' using message='Invalid ledger API action/date.';end if;
 if p_action='publish' then
  if p_request_id is null or p_source_hash is null or p_source_hash!~'^[0-9a-f]{64}$'
   or p_expected_rows is null or p_expected_rows<1 or p_expected_rows>100000
   or jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows)<>p_expected_rows
   or jsonb_typeof(p_totals) is distinct from 'array' or jsonb_array_length(p_totals)<>4 then
   raise sqlstate '22023' using message='Invalid complete ledger payload.';end if;
  fingerprint:=md5(jsonb_build_array(p_date,p_source_hash,p_rows,p_expected_rows,p_totals,p_expected_revision)::text);
  perform pg_advisory_xact_lock(hashtextextended('stk-ledger-api:'||p_request_id,0));
  select * into op from mobile_picking_private.ledger_api_receipts where request_id=p_request_id;
  if found then
   if op.payload_hash<>fingerprint then raise sqlstate 'PT409' using message='Upload request already used for a different payload.';end if;
   return op.response;
  end if;
  perform pg_advisory_xact_lock(hashtext('stk_ledger_batch:APG:68:'||p_date));
 end if;
 select md5(jsonb_build_array(count(*),min(source_file_sha256),max(source_file_sha256),min(imported_at),max(imported_at),sum(qty),sum(reserved),sum(pending),sum(actual_qty))::text)
 into revision from public.stk_ledger_batch where report_date=p_date and company='APG' and report_branch_id=68;
 if p_action='snapshot' then return jsonb_build_object('revision',revision);end if;
 if p_expected_revision is distinct from revision then raise sqlstate 'PT409' using message='A newer ledger was published. Verify the frozen upload before starting another report.';end if;
 if exists(select 1 from jsonb_array_elements(p_rows) x where jsonb_typeof(x) is distinct from 'object') then raise sqlstate '22023' using message='Invalid source row object.';end if;
 if exists(select 1 from jsonb_array_elements(p_rows) x where (select count(*) from jsonb_object_keys(x))<>13 or not(x ?& array['branch_name','item_code','bar_code','bar_code2','item_name','batch_no','expiry_date','category','sub_category','qty','reserved','pending','actual_qty'])) then
  raise sqlstate '22023' using message='Source columns changed.';end if;
 create temporary table batch_ledger_api_stage on commit drop as
 select branch_name,item_code,bar_code,bar_code2,item_name,batch_no,expiry_date,category,sub_category,qty,reserved,pending,actual_qty,
 report_date,company,report_branch_id,source_row_no,source_file_sha256 from public.stk_ledger_batch with no data;
 -- Keep the approved 4,000-row staging bound within one atomic HTTP operation.
 offset_row:=0;
 while offset_row<p_expected_rows loop
  insert into pg_temp.batch_ledger_api_stage
  select x.branch_name,x.item_code,x.bar_code,x.bar_code2,x.item_name,x.batch_no,x.expiry_date,x.category,x.sub_category,x.qty,x.reserved,x.pending,x.actual_qty,
   p_date,'APG',68,(r.ordinality)::integer,p_source_hash
  from jsonb_array_elements(p_rows) with ordinality r(value,ordinality)
  cross join lateral jsonb_to_record(r.value) as x(branch_name text,item_code text,bar_code text,bar_code2 text,item_name text,batch_no text,expiry_date date,category text,sub_category text,qty numeric,reserved numeric,pending numeric,actual_qty numeric)
  where r.ordinality>offset_row and r.ordinality<=offset_row+4000;
  offset_row:=offset_row+4000;
 end loop;
 if exists(select 1 from pg_temp.batch_ledger_api_stage where branch_name is distinct from 'STORE' or coalesce(item_code,'')='' or coalesce(item_name,'')='' or qty is null or reserved is null or pending is null or actual_qty is null
 or qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) or reserved in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)
 or pending in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) or actual_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)) then
  raise sqlstate '22023' using message='Invalid APG/STORE source values.';end if;
 select count(*),jsonb_build_array(sum(qty)::text,sum(reserved)::text,sum(pending)::text,sum(actual_qty)::text) into n,actual_totals from pg_temp.batch_ledger_api_stage;
 if n<>p_expected_rows or exists(select 1 from generate_series(0,3)i where (actual_totals->>i)::numeric is distinct from (p_totals->>i)::numeric) then
  raise sqlstate '22023' using message='Source row count or exact quantity totals differ.';end if;
 select count(*) into difference from(
  (select * from pg_temp.batch_ledger_api_stage except select branch_name,item_code,bar_code,bar_code2,item_name,batch_no,expiry_date,category,sub_category,qty,reserved,pending,actual_qty,report_date,company,report_branch_id,source_row_no,source_file_sha256 from public.stk_ledger_batch where report_date=p_date and company='APG' and report_branch_id=68)
  union all
  (select branch_name,item_code,bar_code,bar_code2,item_name,batch_no,expiry_date,category,sub_category,qty,reserved,pending,actual_qty,report_date,company,report_branch_id,source_row_no,source_file_sha256 from public.stk_ledger_batch where report_date=p_date and company='APG' and report_branch_id=68 except select * from pg_temp.batch_ledger_api_stage)
 )x;
 identical:=difference=0;
 if not identical then
  delete from public.stk_ledger_batch where report_date=p_date and company='APG' and report_branch_id=68;
  insert into public.stk_ledger_batch(branch_name,item_code,bar_code,bar_code2,item_name,batch_no,expiry_date,category,sub_category,qty,reserved,pending,actual_qty,report_date,company,report_branch_id,source_row_no,source_file_sha256)
  select * from pg_temp.batch_ledger_api_stage order by source_row_no;
 end if;
 -- Source ordinals make EXCEPT safe even for genuine repeated source rows.
 select count(*) into difference from(
  (select * from pg_temp.batch_ledger_api_stage except select branch_name,item_code,bar_code,bar_code2,item_name,batch_no,expiry_date,category,sub_category,qty,reserved,pending,actual_qty,report_date,company,report_branch_id,source_row_no,source_file_sha256 from public.stk_ledger_batch where report_date=p_date and company='APG' and report_branch_id=68)
  union all
  (select branch_name,item_code,bar_code,bar_code2,item_name,batch_no,expiry_date,category,sub_category,qty,reserved,pending,actual_qty,report_date,company,report_branch_id,source_row_no,source_file_sha256 from public.stk_ledger_batch where report_date=p_date and company='APG' and report_branch_id=68 except select * from pg_temp.batch_ledger_api_stage)
 )x;
 if difference<>0 or (select count(*) from public.stk_ledger_batch where report_date=p_date and company='APG' and report_branch_id=68)<>p_expected_rows then raise exception 'Stored report cells/count differ; rolling back.';end if;
 perform mobile_picking_private.publish_reservation_ledger(p_date,p_source_hash,p_expected_rows);
 result:=jsonb_build_object('status',case when identical then 'already_identical' else 'published' end,'rows',n,'report_date',p_date,'source_sha256',p_source_hash,'request_id',p_request_id,'committed',true);
 insert into mobile_picking_private.ledger_api_receipts(request_id,payload_hash,response) values(p_request_id,fingerprint,result);
 return result;
end $$;
revoke all on function public.publish_stk_ledger_batch(uuid,date,text,jsonb,integer,jsonb,text,text) from public,anon,authenticated;
grant execute on function public.publish_stk_ledger_batch(uuid,date,text,jsonb,integer,jsonb,text,text) to service_role;
