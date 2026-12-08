-- Preserve the installed workflow and its access/confirmation/scan semantics.
-- The wrapper adds atomic Excel edits and account-scoped operation receipts.
do $upgrade$
declare definition text;
begin
  if to_regprocedure('branch_near_expiry_private.workspace_base_20261130(text,text,jsonb)') is not null then
    raise exception 'Near Expiry recovery upgrade is already installed';
  end if;
  definition := pg_get_functiondef('branch_near_expiry_private.workspace(text,text,jsonb)'::regprocedure);
  definition := replace(definition, 'FUNCTION branch_near_expiry_private.workspace(',
    'FUNCTION branch_near_expiry_private.workspace_base_20261130(');
  definition := regexp_replace(definition,
    '(errcode[[:space:]]*=[[:space:]]*)''40001''', '\1''PT409''', 'gi');
  execute definition;
end;
$upgrade$;
revoke all on function branch_near_expiry_private.workspace_base_20261130(text,text,jsonb)
  from public, anon, authenticated;

create table branch_near_expiry_private.operations (
  actor uuid not null,
  operation_id uuid not null,
  branch_name text not null,
  month date not null,
  action text not null,
  request jsonb not null,
  result jsonb not null,
  committed_at timestamptz not null default now(),
  primary key (actor, operation_id)
);
alter table branch_near_expiry_private.operations enable row level security;
revoke all on branch_near_expiry_private.operations from public, anon, authenticated;

create or replace function branch_near_expiry_private.workspace(
  p_branch text, p_action text, p_payload jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  actor_id uuid := auth.uid();
  operation uuid := nullif(p_payload->>'operation_id','')::uuid;
  requested_month date := coalesce((p_payload->>'month')::date,
    date_trunc('month',now() at time zone 'Asia/Dubai')::date);
  receipt branch_near_expiry_private.operations%rowtype;
  result jsonb; change jsonb; target public.stock_take_near_expiry_items%rowtype;
  current_revision bigint; row_number integer; row_action text;
  seen_ids uuid[] := '{}'; target_id uuid; change_count integer;
  valid_project boolean;
  product jsonb; unit_name text; base_unit text;
begin
  if actor_id is null or stock_take_private.can_access_branch(p_branch) is not true
    or coalesce(stock_take_private.current_user_role(),'') not in ('branch','store','inventory','zone_manager') then
    raise insufficient_privilege using message='Near Expiry branch access denied';
  end if;
  if operation is not null then
    perform pg_advisory_xact_lock(hashtextextended(
      'near-expiry-operation:' || actor_id::text || ':' || operation::text,0));
    select * into receipt from branch_near_expiry_private.operations
      where actor=actor_id and operation_id=operation;
    if found then
      if receipt.branch_name<>p_branch or receipt.month<>requested_month then
        raise exception 'This save belongs to another branch or month.' using errcode='PT409';
      end if;
      if p_action='operation_status' then
        return jsonb_build_object('committed',true,'result',receipt.result);
      end if;
      if receipt.action<>p_action or receipt.request is distinct from p_payload then
        raise exception 'This save number was already used for different changes.' using errcode='PT409';
      end if;
      return receipt.result;
    end if;
  end if;
  if p_action='operation_status' then
    if operation is null then raise exception 'A save number is required.'; end if;
    return jsonb_build_object('committed',false);
  end if;
  if p_action='load' then
    return branch_near_expiry_private.workspace_base_20261130(p_branch,p_action,p_payload)
      || jsonb_build_object('excel_import_ready',true,'excel_add_ready',true,'save_recovery_ready',true);
  end if;

  if p_action='import_excel' then
    if requested_month<>date_trunc('month',requested_month)::date
      or requested_month>date_trunc('month',now() at time zone 'Asia/Dubai')::date then
      raise exception 'Select a valid review month.';
    end if;
    perform branch_near_expiry_private.lock_month(p_branch,requested_month);
    select revision into current_revision from branch_near_expiry_private.months
      where branch_name=p_branch and month=requested_month;
    if current_revision is distinct from (p_payload->>'revision')::bigint then
      raise exception 'The count changed on another device. Refresh and review the latest entries.' using errcode='PT409';
    end if;
    if jsonb_typeof(p_payload->'changes') is distinct from 'array' then
      raise exception 'Choose a Near Expiry workbook with changes.';
    end if;
    change_count := jsonb_array_length(p_payload->'changes');
    if change_count not between 1 and 4000 then
      raise exception 'Apply between 1 and 4,000 Excel changes at a time.';
    end if;
    with changes as materialized (
      select * from jsonb_to_recordset(p_payload->'changes')
        as c(id uuid,action text,excel_row integer,session_id uuid,item_code text,unit_type text,expiry_date date)
    ), edited as (
      select i.* from changes c join public.stock_take_near_expiry_items i on i.id=c.id
      where coalesce(c.action,'update')<>'add'
    )
    select min(c.excel_row) into row_number from changes c join edited i
      on i.session_id=c.session_id and i.item_code=c.item_code
        and lower(btrim(i.unit_type))=lower(btrim(c.unit_type))
      where c.action='add';
    if row_number is not null then
      raise exception 'Excel row % adds to an entry also edited in this file. Keep one change for that entry.',row_number;
    end if;
    -- Validate every input before writing. Any later constraint failure rolls
    -- the complete transaction back, including all receipts and audit events.
    for change in select value from jsonb_array_elements(p_payload->'changes') loop
      row_number := coalesce((change->>'excel_row')::integer,0);
      row_action := coalesce(change->>'action',
        case when (change->>'remove')::boolean then 'delete' else 'update' end);
      if row_number<6 or row_action not in ('add','update','delete') then
        raise exception 'Excel row % has an invalid action. Choose Add, Keep or Delete.',row_number;
      end if;
      if row_action<>'delete' and (
        nullif(change->>'quantity','') is null or (change->>'quantity')::numeric<=0
        or change->>'quantity' in ('NaN','Infinity','-Infinity')
        or nullif(change->>'expiry_date','') is null
        or (change->>'expiry_date')::date not between date '1900-01-01' and date '9999-12-31'
      ) then
        raise exception 'Excel row % needs a quantity greater than zero and a valid expiry month.',row_number;
      end if;
      if row_action='add' then
        select exists(select 1 from public.stock_take_sessions s
          where s.id=(change->>'session_id')::uuid and s.branch_name=p_branch
          and s.source_kind='near_expiry' and s.status in ('draft','imported')
          and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month)
          into valid_project;
        if not valid_project then
          raise exception 'Excel row % needs an open project for this branch and month.',row_number;
        end if;
        select to_jsonb(r) into product from public.item_report_apg r
          where r.item_code=change->>'item_code' and lower(btrim(r.status))='active'
            and lower(btrim(r.is_block))='unchecked';
        if product is null then
          raise exception 'Excel row % needs a valid active item code.',row_number;
        end if;
        unit_name := lower(btrim(change->>'unit_type'));
        base_unit := lower(coalesce(nullif(btrim(product->>'unit'),''),
          nullif(upper(split_part(btrim(product->>'unit_type'),' ',1)),''),'BOX'));
        if coalesce(unit_name,'')='' or (unit_name is distinct from base_unit
          and (unit_name is distinct from lower(nullif(btrim(product->>'subunit'),''))
            or coalesce((product->>'subunit_count')::numeric,0)<=0)) then
          raise exception 'Excel row % needs a valid product unit.',row_number;
        end if;
      else
        target_id := (change->>'id')::uuid;
        if target_id is null or target_id=any(seen_ids) then
          raise exception 'Excel row % repeats an entry. Keep one Excel row for each saved entry.',row_number;
        end if;
        seen_ids := array_append(seen_ids,target_id);
        select i.* into target from public.stock_take_near_expiry_items i
          join public.stock_take_sessions s on s.id=i.session_id
          where i.id=target_id and i.deleted_at is null and s.branch_name=p_branch
          and s.source_kind='near_expiry' and s.status<>'archived'
          and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month;
        if not found then
          raise exception 'Excel row % is no longer available. Download a fresh workbook.',row_number;
        end if;
        if not (change ?& array['expected_quantity','expected_expiry_date','expected_updated_at'])
          or target.quantity is distinct from (change->>'expected_quantity')::numeric
          or target.expiry_date is distinct from (change->>'expected_expiry_date')::date
          or target.updated_at is distinct from (change->>'expected_updated_at')::timestamptz then
          raise exception 'Excel row % changed on another device. Download a fresh workbook before editing it.',row_number using errcode='PT409';
        end if;
      end if;
    end loop;
    update public.stock_take_near_expiry_items i
      set quantity=case when coalesce(c.action,case when c.remove then 'delete' else 'update' end)='delete'
            then i.quantity else c.quantity end,
          expiry_date=case when coalesce(c.action,case when c.remove then 'delete' else 'update' end)='delete'
              or c.expiry_date=i.expiry_date then i.expiry_date
            else date_trunc('month',c.expiry_date)::date end,
          deleted_at=case when coalesce(c.action,case when c.remove then 'delete' else 'update' end)='delete'
            then now() else i.deleted_at end,
          metadata=case when coalesce(c.action,case when c.remove then 'delete' else 'update' end)='delete'
            then i.metadata || jsonb_build_object('branch_review_removed','deleted') else i.metadata end
      from jsonb_to_recordset(p_payload->'changes')
        as c(id uuid,action text,remove boolean,quantity numeric,expiry_date date)
      where i.id=c.id and coalesce(c.action,'update')<>'add';
    with additions as (
      select c.session_id,c.item_code,lower(btrim(c.unit_type)) as unit,
        date_trunc('month',c.expiry_date)::date as expiry,sum(c.quantity) as quantity
      from jsonb_to_recordset(p_payload->'changes')
        as c(action text,session_id uuid,item_code text,unit_type text,quantity numeric,expiry_date date)
      where c.action='add' group by 1,2,3,4
    ), targets as (
      select a.*, (select i.id from public.stock_take_near_expiry_items i
        where i.session_id=a.session_id and i.item_code=a.item_code
          and lower(btrim(i.unit_type))=a.unit and date_trunc('month',i.expiry_date)=a.expiry
          and i.deleted_at is null order by i.id limit 1) as id from additions a
    )
    update public.stock_take_near_expiry_items i set quantity=i.quantity+t.quantity
      from targets t where i.id=t.id;
    insert into public.stock_take_near_expiry_items(session_id,item_code,item_name,barcode,unit_type,quantity,expiry_date)
      select c.session_id,c.item_code,max(r.item_name),max(c.barcode),
        min(btrim(c.unit_type)),sum(c.quantity),date_trunc('month',c.expiry_date)::date
      from jsonb_to_recordset(p_payload->'changes')
        as c(action text,session_id uuid,item_code text,barcode text,unit_type text,quantity numeric,expiry_date date)
      join public.item_report_apg r on r.item_code=c.item_code
      where c.action='add' and not exists(
        select 1 from public.stock_take_near_expiry_items i
        where i.session_id=c.session_id and i.item_code=c.item_code
          and lower(btrim(i.unit_type))=lower(btrim(c.unit_type))
          and date_trunc('month',i.expiry_date)=date_trunc('month',c.expiry_date)
          and i.deleted_at is null)
      group by c.session_id,c.item_code,lower(btrim(c.unit_type)),date_trunc('month',c.expiry_date);
    insert into branch_near_expiry_private.audit(branch_name,month,action,after_data)
      values(p_branch,requested_month,'import_excel',p_payload);
    result := jsonb_build_object('ok',true,'affected',change_count);
  else
    result := branch_near_expiry_private.workspace_base_20261130(p_branch,p_action,p_payload);
  end if;
  if operation is not null then
    insert into branch_near_expiry_private.operations(actor,operation_id,branch_name,month,action,request,result)
      values(actor_id,operation,p_branch,requested_month,p_action,p_payload,result);
  end if;
  return result;
end;
$function$;
revoke all on function branch_near_expiry_private.workspace(text,text,jsonb) from public, anon;
grant execute on function branch_near_expiry_private.workspace(text,text,jsonb) to authenticated;
