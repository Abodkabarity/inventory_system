-- The user approved ledger validity for the same Dubai 21:00–21:00 cycle.
-- Existing stock commitments, FEFO expiry dates and Transfer roles stay intact.
set local lock_timeout='5s';
set local statement_timeout='60s';
create function mobile_picking_private.work_cycle_start(p_at timestamptz default now()) returns timestamptz
language sql stable set search_path='' as $$
  select ((((p_at at time zone 'Asia/Dubai')-interval '21 hours')::date+time '21:00') at time zone 'Asia/Dubai')
$$;

create function mobile_picking_private.cycle_ledger(p_at timestamptz default now())
returns table(report_date date,source_hash text,imported_at timestamptz)
language sql stable set search_path='' as $$
  with latest as (
    select max(s.report_date) d from public.stk_ledger_batch s
    where s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE'
  ) select s.report_date,min(s.source_file_sha256),min(s.imported_at)
    from public.stk_ledger_batch s join latest on s.report_date=latest.d
    where s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE'
    group by s.report_date
    having s.report_date>=(mobile_picking_private.work_cycle_start(p_at) at time zone 'Asia/Dubai')::date
      and s.report_date<=(p_at at time zone 'Asia/Dubai')::date
      and count(s.imported_at)=count(*) and min(s.imported_at)>=mobile_picking_private.work_cycle_start(p_at)
      and max(s.imported_at)<=p_at
      and count(s.source_file_sha256)=count(*) and count(distinct s.source_file_sha256)=1
      and nullif(btrim(min(s.source_file_sha256)),'') is not null
$$;

create function mobile_picking_private.require_cycle_ledger()
returns table(report_date date,source_hash text,imported_at timestamptz)
language plpgsql stable set search_path='' as $$
begin
  return query select * from mobile_picking_private.cycle_ledger();
  if not found then
    raise sqlstate 'PT409' using message='Refresh the STORE batch ledger for this work cycle (9 PM to 9 PM UAE) before reserving Qty.';
  end if;
end $$;

-- Read metadata for the same APG/STORE snapshot used by stock allocation and
-- reconciliation. Keep the old JSON shape and all authorization fields.
do $metadata$
declare d text;old_date text:='select max(report_date) into v_date from public.stk_ledger_batch;';
  old_hash text:='(select min(source_file_sha256) from public.stk_ledger_batch where report_date=v_date)';
begin
  select pg_get_functiondef('mobile_picking_private.item_view(text,date,text,text,text,uuid)'::regprocedure) into d;
  if position(old_date in d)=0 or position(old_hash in d)=0 then raise exception 'Unexpected ledger metadata reader';end if;
  d:=replace(d,old_date,'select max(report_date) into v_date from public.stk_ledger_batch where company=''APG'' and report_branch_id=68 and branch_name=''STORE'';');
  d:=replace(d,old_hash,'(select min(source_file_sha256) from public.stk_ledger_batch where report_date=v_date and company=''APG'' and report_branch_id=68 and branch_name=''STORE'')');
  execute d;
end $metadata$;

-- Replace only the freshness/hash lookup. Keep original allocator, quantity,
-- owner/revision/category checks, locks, idempotency and physical batch evidence.
do $freshness$
declare signature text;d text;first_pos int;last_pos int;segment text;
  tail text:='select min(source_file_sha256) into v_hash from public.stk_ledger_batch where report_date=v_date;';
begin
  foreach signature in array array[
    'mobile_picking_private.batch_action_base(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)',
    'mobile_picking_private.amend_pick(text,date,text,text,text,numeric,bigint,uuid,text,boolean)',
    'public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'
  ] loop
    select replace(pg_get_functiondef(signature::regprocedure),E'\r\n',E'\n') into d;
    first_pos:=position('select max(report_date) into v_date from public.stk_ledger_batch;' in d);
    if first_pos=0 then first_pos:=position('select max(s.report_date) into v_date from public.stk_ledger_batch s;' in d);end if;
    last_pos:=position(tail in d);
    if first_pos=0 or last_pos<first_pos then raise exception 'Unexpected ledger guard in %',signature;end if;
    segment:=substring(d from first_pos for last_pos+length(tail)-first_pos);
    if position('if v_date is distinct from (now() at time zone ''Asia/Dubai'')::date then' in segment)=0
      or position('raise sqlstate ''PT409''' in segment)=0 then raise exception 'Unexpected freshness predicate in %',signature;end if;
    execute replace(d,segment,'select s.report_date,s.source_hash into v_date,v_hash from mobile_picking_private.require_cycle_ledger() s;');
  end loop;
end $freshness$;

-- Reconciliation still needs Inventory, a Transfer reference, matching latest
-- hash, a submitted revision, and a verified snapshot newer than the pick.
do $reconcile$
declare d text;old_guard text:= $old$or p_ledger_hash is null or not exists(select 1 from public.stk_ledger_batch
      where report_date=(now() at time zone 'Asia/Dubai')::date
      and source_file_sha256=p_ledger_hash and imported_at>v_line.updated_at)
    or p_ledger_hash is distinct from (select min(source_file_sha256) from public.stk_ledger_batch
      where report_date=(select max(report_date) from public.stk_ledger_batch))$old$;
begin
  select replace(pg_get_functiondef('mobile_picking_private.reconcile(uuid,bigint,text,text)'::regprocedure),E'\r\n',E'\n') into d;
  if position(old_guard in d)=0 then raise exception 'Unexpected reconciliation freshness guard';end if;
  execute replace(d,old_guard,$new$or p_ledger_hash is null or not exists(select 1 from mobile_picking_private.cycle_ledger() s
      where s.source_hash=p_ledger_hash and s.imported_at>v_line.updated_at)$new$);
end $reconcile$;
revoke all on function mobile_picking_private.work_cycle_start(timestamptz),mobile_picking_private.cycle_ledger(timestamptz),
  mobile_picking_private.require_cycle_ledger() from public,anon,authenticated;
