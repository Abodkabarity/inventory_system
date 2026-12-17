-- Share one exact-decimal, transactional importer with the scheduled job.
-- Never grant the automation endpoint or table writes to a browser.
set local lock_timeout='3s';
do $migration$
declare
 d text:=replace(pg_get_functiondef('public.publish_stk_ledger_batch(uuid,date,text,jsonb,integer,jsonb,text,text)'::regprocedure),E'\r\n',E'\n');
 gate text:=$gate$if (select auth.role()) is distinct from 'service_role' then raise sqlstate '42501' using message='Trusted automation access required.';end if;$gate$;
begin
 if position(gate in d)=0 or position('batch_ledger_api_stage' in d)=0 then raise exception 'Unexpected publication API'; end if;
 execute replace(replace(replace(d,gate,''),'SECURITY DEFINER','SECURITY INVOKER'),
   'public.publish_stk_ledger_batch(', 'mobile_picking_private.apply_verified_stock(');
end
$migration$;
revoke all on function mobile_picking_private.apply_verified_stock(uuid,date,text,jsonb,integer,jsonb,text,text)
 from public,anon,authenticated,service_role;

create or replace function public.publish_stk_ledger_batch(
 p_request_id uuid default null,p_date date default null,p_source_hash text default null,
 p_rows jsonb default '[]',p_expected_rows integer default null,p_totals jsonb default null,
 p_action text default 'publish',p_expected_revision text default null
) returns jsonb language plpgsql security definer set search_path=''
set statement_timeout='55s' set lock_timeout='15s' as $$
begin
 if (select auth.role()) is distinct from 'service_role' then
  raise sqlstate '42501' using message='Trusted automation access required.';
 end if;
 return mobile_picking_private.apply_verified_stock(p_request_id,p_date,p_source_hash,p_rows,
    p_expected_rows,p_totals,p_action,p_expected_revision);
end $$;

create function public.store_pick_stock_import(p_action text, p_request_id uuid default null,
 p_date date default null, p_file_time timestamptz default null,p_source_hash text default null,
 p_data text default null,p_expected_rows integer default null,p_totals jsonb default null,
 p_expected_revision text default null)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' set statement_timeout='20s' as $$
declare
 actor uuid:=auth.uid();
 day_uae date:=(now() at time zone 'Asia/Dubai')::date;
 pub mobile_picking_private.ledger_publication;
 answer jsonb;
 cells jsonb;
 p_rows jsonb;
begin
 if actor is null or not exists(select 1 from public.app_users u where u.user_id=actor
     and u.is_active and lower(btrim(u.role)) in ('store','inventory')) then
  raise sqlstate '42501' using message='Store access required.';
 end if;
 if p_action='preview' then
   return mobile_picking_private.apply_verified_stock(p_date=>day_uae,p_action=>'snapshot') ||
    jsonb_build_object('day',day_uae,'server_time',now());
 end if;
 if p_request_id is null or p_action is null or p_action not in ('publish','status') then
   raise sqlstate '22023' using message='Invalid stock request.';
 end if;
 if p_action='status' then
   select response into answer from mobile_picking_private.ledger_api_receipts
    where request_id=p_request_id and response->>'imported_by'=actor::text;
   return coalesce(answer,jsonb_build_object('status','not_found'));
 end if;
 if p_date is distinct from day_uae or p_file_time is null
    or (p_file_time at time zone 'Asia/Dubai')::date<>day_uae
    or p_file_time<mobile_picking_private.work_cycle_start() or p_file_time>now()+interval '1 minute' then
    raise sqlstate '22023' using message='Download a fresh STORE report for today in the current work cycle.';
 end if;
 cells:=p_data::jsonb;
 if p_source_hash is null or p_source_hash !~ '^[0-9a-f]{64}$'
    or p_expected_revision is null or p_expected_rows is null or p_expected_rows not between 1 and 100000
    or jsonb_typeof(cells) is distinct from 'array' or jsonb_array_length(cells)<>p_expected_rows then
   raise sqlstate '22023' using message='Check the report and ERP row count.';
 end if;
 -- The browser sends rows in the exact ERP column order, avoiding repeated keys.
 select jsonb_agg(jsonb_build_object('branch_name',x->0,'item_code',x->1,
   'bar_code',x->2,'bar_code2',x->3,'item_name',x->4,'batch_no',x->5,
   'expiry_date',x->6,'category',x->7,'sub_category',x->8,'qty',x->9,
   'reserved',x->10,'pending',x->11,'actual_qty',x->12) order by n)
 into p_rows from jsonb_array_elements(cells) with ordinality r(x,n)
 where jsonb_typeof(x)='array' and jsonb_array_length(x)=13;
 if jsonb_array_length(p_rows) is distinct from p_expected_rows then
    raise sqlstate '22023' using message='Incorrect batch report columns.';
 end if;
 if not pg_try_advisory_xact_lock(hashtext('stk_ledger_batch:APG:68:'||p_date)) then
   raise sqlstate 'PT409' using message='Another stock update is running. Try again shortly.';
 end if;
 select * into pub from mobile_picking_private.ledger_publication where singleton;
 if exists(select 1 from mobile_picking_private.ledger_api_receipts where request_id=p_request_id) then
   if not exists(select 1 from mobile_picking_private.ledger_api_receipts
       where request_id=p_request_id and response->>'imported_by'=actor::text) then
     raise sqlstate 'PT409' using message='Please start a new import.';
   end if;
   return mobile_picking_private.apply_verified_stock(p_request_id,p_date,p_source_hash,p_rows,
     p_expected_rows,p_totals,'publish',p_expected_revision);
 end if;
 if pub.source_hash=p_source_hash then
   raise sqlstate 'PT409' using message='This report is already in use.';
 end if;
 if pub.imported_at>=p_file_time or exists(select 1 from mobile_picking_private.ledger_api_receipts
         where response->>'source_sha256'=p_source_hash) then
    raise sqlstate 'PT409' using message='This report is outdated. Download a fresh report from ERP.';
 end if;
 if exists(select 1 from jsonb_array_elements(p_rows) r
    where nullif(btrim(r->>'item_code'),'') is null or nullif(btrim(r->>'item_name'),'') is null
      or (r->>'actual_qty')::numeric is distinct from
        ((r->>'qty')::numeric+(r->>'pending')::numeric-(r->>'reserved')::numeric)) then
    raise sqlstate '22023' using message='Check product details and Actual Qty in the ERP file.';
 end if;
 answer:=mobile_picking_private.apply_verified_stock(p_request_id,p_date,p_source_hash,p_rows,
    p_expected_rows,p_totals,'publish',p_expected_revision);
 update mobile_picking_private.ledger_api_receipts
  set response=answer||jsonb_build_object('imported_by',actor,'file_time',p_file_time)
  where request_id=p_request_id returning response into answer;
 return answer;
exception when lock_not_available then
 raise sqlstate 'PT409' using message='Stock is busy. Try again shortly.';
end $$;
revoke all on function public.store_pick_stock_import(text,uuid,date,timestamptz,text,text,integer,jsonb,text)
 from public, anon, authenticated, service_role;
grant execute on function public.store_pick_stock_import(text,uuid,date,timestamptz,text,text,integer,jsonb,text)
 to authenticated;

-- Reuse the monitor's normal snapshot. No polling, no scans of the stock table.
do $migration$
declare d text:=pg_get_functiondef('public.store_pick_monitor(date)'::regprocedure);
 old text:=$old$return base||jsonb_build_object('branches',branches);$old$;
begin
 if position(old in d)=0 then raise exception 'Unexpected monitor response';end if;
 execute replace(d,old,$fn$return base||jsonb_build_object('branches',branches,
    'stock_updated_at',(select published_at from mobile_picking_private.ledger_publication where singleton));$fn$);
end $migration$;
notify pgrst, 'reload schema';
