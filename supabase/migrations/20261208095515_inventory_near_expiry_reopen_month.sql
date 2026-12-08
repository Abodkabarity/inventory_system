-- Inventory-only cancellation; keep the installed branch workflow unchanged.
do $upgrade$
declare definition text;
begin
  if to_regprocedure('branch_near_expiry_private.workspace_before_inventory_reopen_20261208(text,text,jsonb)') is not null then
    raise exception 'Inventory reopening is already installed';
  end if;
  definition := pg_get_functiondef('branch_near_expiry_private.workspace(text,text,jsonb)'::regprocedure);
  definition := replace(definition, 'FUNCTION branch_near_expiry_private.workspace(',
    'FUNCTION branch_near_expiry_private.workspace_before_inventory_reopen_20261208(');
  execute definition;
end;
$upgrade$;
revoke all on function branch_near_expiry_private.workspace_before_inventory_reopen_20261208(text,text,jsonb)
  from public,anon,authenticated;

create function branch_near_expiry_private.inventory_reopen(p_branch text,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $function$
declare
  actor_id uuid := auth.uid();
  operation uuid := nullif(p_payload->>'operation_id','')::uuid;
  requested_month date := (p_payload->>'month')::date;
  current_month date := date_trunc('month',now() at time zone 'Asia/Dubai')::date;
  expected_revision bigint := (p_payload->>'revision')::bigint;
  expected_confirmation timestamptz := (p_payload->>'expected_confirmed_at')::timestamptz;
  reason text := btrim(p_payload->>'reason');
  state branch_near_expiry_private.months%rowtype;
  receipt branch_near_expiry_private.operations%rowtype;
  before_state jsonb; result jsonb;
begin
  -- Recheck authority even for a receipt replay; branch/store/zone cannot unlock.
  if actor_id is null or stock_take_private.current_user_role() is distinct from 'inventory'
    or stock_take_private.can_access_branch(p_branch) is not true then
    raise insufficient_privilege using message='Only an active Inventory account can cancel confirmation.';
  end if;
  if operation is null then raise exception 'A save number is required.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('near-expiry-operation:' || actor_id::text || ':' || operation::text,0));
  select * into receipt from branch_near_expiry_private.operations
    where actor=actor_id and operation_id=operation;
  if found then
    if receipt.branch_name is distinct from p_branch or receipt.month is distinct from requested_month
      or receipt.action<>'inventory_reopen' or receipt.request is distinct from p_payload then
      raise exception 'This save number belongs to different changes.' using errcode='PT409';
    end if;
    return receipt.result; -- Never cancel a later confirmation on an old retry.
  end if;
  if requested_month is null or requested_month<>current_month then
    raise exception 'Only the current month can be reopened.';
  end if;
  if expected_revision is null or expected_confirmation is null then
    raise exception 'Refresh branch status before cancelling confirmation.' using errcode='PT409';
  end if;
  if reason is null or length(reason) not between 3 and 500 then
    raise exception 'Enter a reason between 3 and 500 characters.';
  end if;
  -- Same lock as every branch/scanner write and confirmation. Do not call
  -- lock_month(), whose job is to reject confirmed months rather than reopen.
  perform pg_advisory_xact_lock(hashtextextended('branch-near-expiry:' || p_branch || ':' || requested_month::text,0));
  select * into state from branch_near_expiry_private.months
    where branch_name=p_branch and month=requested_month for update;
  if not found or state.confirmed_at is null or state.revision<>expected_revision
    or state.confirmed_at is distinct from expected_confirmation then
    raise exception 'The branch status changed. Refresh before cancelling confirmation.' using errcode='PT409';
  end if;
  before_state:=to_jsonb(state);
  update branch_near_expiry_private.months
    set confirmed_at=null,confirmed_by=null,reviewed='{}'::jsonb,revision=revision+1
    where branch_name=p_branch and month=requested_month returning * into state;
  insert into branch_near_expiry_private.audit(branch_name,month,actor,action,before_data,after_data)
    values(p_branch,requested_month,actor_id,'inventory_reopen',before_state,
      jsonb_build_object('reason',reason,'operation_id',operation,'state',to_jsonb(state)));
  result:=jsonb_build_object('ok',true,'branch',p_branch,'month',requested_month,'revision',state.revision,'confirmed_at',null);
  insert into branch_near_expiry_private.operations(actor,operation_id,branch_name,month,action,request,result)
    values(actor_id,operation,p_branch,requested_month,'inventory_reopen',p_payload,result);
  return result;
end;
$function$;
revoke all on function branch_near_expiry_private.inventory_reopen(text,jsonb) from public,anon,authenticated;

create or replace function branch_near_expiry_private.workspace(p_branch text,p_action text,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $function$
declare result jsonb;
begin
  if p_action='inventory_reopen' then
    return branch_near_expiry_private.inventory_reopen(p_branch,p_payload);
  end if;
  result:=branch_near_expiry_private.workspace_before_inventory_reopen_20261208(p_branch,p_action,p_payload);
  if p_action='load' then
    result:=result || jsonb_build_object('inventory_reopen_ready',true);
  end if;
  return result;
end;
$function$;
revoke all on function branch_near_expiry_private.workspace(text,text,jsonb) from public,anon;
grant execute on function branch_near_expiry_private.workspace(text,text,jsonb) to authenticated;
