-- Inventory uses the same saved-draft transaction as the assigned branch.
-- Reset remains restricted to the assigned branch account. No data backfill.
begin;
set local lock_timeout='2s';
set local statement_timeout='20s';

create function order_submission_private.authorize_scope(p_date date,p_branch text)
returns void language plpgsql stable security definer set search_path='' as $$
begin
 if p_date is distinct from public.get_operational_date() then
  raise exception 'This order cycle has ended. Refresh the order.' using errcode='PT409';end if;
 if not exists(select 1 from public.branches b where b.branch_name=p_branch and b.is_active
   and btrim(to_char(p_date,'Day'))=any(b.order_days)) then
  raise exception 'This branch has no active order for this date.' using errcode='PT409';end if;
 if lower(btrim(p_branch)) in('tibah upp','tibah regular') then
  raise exception 'Use the dedicated Tibah order workflow.' using errcode='PT409';end if;
end $$;

create or replace function order_submission_private.authorize(p_date date,p_branch text)
returns void language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.app_users u
   where u.user_id=auth.uid() and u.is_active and lower(btrim(u.role))='branch' and u.branch_name=p_branch)
 then raise exception 'Active branch account required' using errcode='42501';end if;
 perform order_submission_private.authorize_scope(p_date,p_branch);
end $$;

create function order_submission_private.authorize_submission_actor(p_branch text)
returns void language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(
  select 1 from public.app_users u
  where u.user_id=auth.uid() and u.is_active
    and (lower(btrim(u.role))='inventory'
      or (lower(btrim(u.role))='branch' and u.branch_name=p_branch))
 ) then
  raise exception 'Active Inventory or assigned branch account required' using errcode='42501';
 end if;
end $$;

create or replace function public.get_order_submission_drafts(p_run_date date,p_branch text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform order_submission_private.authorize_submission_actor(p_branch);
 perform order_submission_private.authorize_scope(p_run_date,p_branch);
 return order_submission_private.snapshot(p_run_date,p_branch);
end $$;

create or replace function public.submit_order_saved_drafts(p_run_date date,p_branch text,p_review_token text,p_request_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare v_actor uuid:=auth.uid();v_payload jsonb;v_prior order_submission_private.receipts;
 v_snapshot jsonb;v_response jsonb;v_zone text;v_row record;v_max public.max_adj;
begin
 -- A committed receipt is readable even after cycle rollover; it cannot write again.
 perform order_submission_private.authorize_submission_actor(p_branch);
 if p_request_id is null or p_review_token is null then
  raise exception 'Submission request and review are required.' using errcode='22023';end if;
 v_payload:=jsonb_build_object('run_date',p_run_date,'branch',p_branch,'review_token',p_review_token);
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('order-submit-request:'||p_request_id::text,0));
 select * into v_prior from order_submission_private.receipts where request_id=p_request_id;
 if found then
  if v_prior.actor<>v_actor or v_prior.payload<>v_payload then
   raise exception 'Submission request does not match its original payload.' using errcode='PT409';end if;
  return v_prior.response;
 end if;
 perform order_submission_private.authorize_scope(p_run_date,p_branch);
 perform order_submission_private.lock_scope(p_run_date,p_branch);
 if not exists(select 1 from public.daily_order_job_state where run_date=p_run_date and phase='done') then
  raise exception 'Order generation is not finished. Refresh and retry.' using errcode='PT409';end if;
 if not exists(select 1 from public.daily_order where run_date=p_run_date and branch=p_branch) then
  raise exception 'The branch order is missing. Refresh and retry.' using errcode='PT409';end if;
 -- Keep affected source rows stable until edits, Max and the original Submit triggers commit.
 perform 1 from public.daily_order o join public.order_edits_draft d
  on d.run_date=o.run_date and d.branch_name=o.branch and d.item_code=o.item_code
  where d.run_date=p_run_date and d.branch_name=p_branch and d.status='draft' order by o.item_code for update of o;
 v_snapshot:=order_submission_private.snapshot(p_run_date,p_branch);
 if v_snapshot->>'status'='submitted' then
  raise exception 'Order already submitted. Refresh the order.' using errcode='PT409';end if;
 if v_snapshot->>'review_token' is distinct from p_review_token then
  raise exception 'Saved changes have changed. Review them again before submitting.' using errcode='PT409';end if;
 if exists(select 1 from public.order_edits_draft d where d.run_date=p_run_date and d.branch_name=p_branch and d.status='draft'
  and (d.old_qty is null or d.new_qty is null or d.old_qty<0 or d.new_qty<0
   or d.old_qty<>trunc(d.old_qty) or d.new_qty<>trunc(d.new_qty) or d.old_qty>2147483647 or d.new_qty>2147483647
   or nullif(btrim(d.reason),'') is null or not exists(select 1 from public.daily_order o
    where o.run_date=d.run_date and o.branch=d.branch_name and o.item_code=d.item_code))) then
  raise exception 'A saved change is invalid or its product is missing. No changes were submitted.' using errcode='22023';end if;
 select zone into strict v_zone from public.branches where branch_name=p_branch;
 insert into public.order_edits(run_date,zone,branch_name,item_code,item_name,old_qty,new_qty,reason,created_at,updated_at,updated_by)
 select d.run_date,v_zone,d.branch_name,d.item_code,d.item_name,d.old_qty::int,d.new_qty::int,d.reason,now(),now(),v_actor
 from public.order_edits_draft d where d.run_date=p_run_date and d.branch_name=p_branch and d.status='draft'
 on conflict(run_date,branch_name,item_code) do update set old_qty=excluded.old_qty,new_qty=excluded.new_qty,
  item_name=excluded.item_name,reason=excluded.reason,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
 -- Reuse the existing branch Max semantics inside the same transaction.
 for v_row in select d.*,o.demand_for_30_days from public.order_edits_draft d join public.daily_order o
  on o.run_date=d.run_date and o.branch=d.branch_name and o.item_code=d.item_code
  where d.run_date=p_run_date and d.branch_name=p_branch and d.status='draft' and d.apply_max_adj and d.new_qty<d.old_qty order by d.item_code
 loop
  select * into v_max from public.max_adj where branch_name=p_branch and item_code=v_row.item_code for update;
  if found then
   insert into public.max_adj_log(branch_name,item_code,item_name,current_demand_30d,max_adjustment_30d,qty,
    adjustment_type,reason,added_by,update_date,action_type,original_id,moved_at)
   values(v_max.branch_name,v_max.item_code,v_max.item_name,v_max.current_demand_30d,v_max.max_adjustment_30d,v_max.qty,
    v_max.adjustment_type,v_max.reason,v_max.added_by,v_max.update_date,'update_by_branch',v_max.id,now());
   update public.max_adj set current_demand_30d=v_row.demand_for_30_days,max_adjustment_30d=v_row.new_qty,
    qty=v_row.new_qty,adjustment_type='DECREASE',reason=v_row.reason,added_by='branch',
    update_date=(now() at time zone 'Asia/Dubai')::date,created_at=now() where id=v_max.id;
  else
   insert into public.max_adj(branch_name,item_code,item_name,current_demand_30d,max_adjustment_30d,adjustment_type,qty,reason,added_by,update_date,created_at)
   values(p_branch,v_row.item_code,v_row.item_name,v_row.demand_for_30_days,v_row.new_qty,'DECREASE',v_row.new_qty,v_row.reason,'branch',(now() at time zone 'Asia/Dubai')::date,now());
  end if;
 end loop;
 -- The BEFORE guard verifies every saved row and its actual applied daily-order Qty.
 insert into public.order_submissions(run_date,zone,branch_name,status,submitted_at,updated_at,submitted_by)
 values(p_run_date,v_zone,p_branch,'submitted',now(),now(),v_actor)
 on conflict(run_date,branch_name) do update set status='submitted',submitted_at=excluded.submitted_at,
  updated_at=excluded.updated_at,submitted_by=excluded.submitted_by;
 v_response:=jsonb_build_object('request_id',p_request_id,'run_date',p_run_date,'branch',p_branch,
  'status','submitted','applied_count',(v_snapshot->>'draft_count')::int,
  'applied_draft_ids',coalesce((select jsonb_agg(d.id order by d.id) from public.order_edits_draft d
   where d.run_date=p_run_date and d.branch_name=p_branch and d.status='draft'),'[]'::jsonb));
 insert into order_submission_private.receipts(request_id,actor,payload,response) values(p_request_id,v_actor,v_payload,v_response);
 -- Historical evidence is retained, never deleted. The receipt authorizes only
 -- finalizing these exact rows; the write fence remains enabled throughout.
 update public.order_edits_draft set status='submitted' where run_date=p_run_date and branch_name=p_branch and status='draft';
 return v_response;
end $$;

revoke all on function order_submission_private.authorize_scope(date,text),
 order_submission_private.authorize_submission_actor(text) from public,anon,authenticated,service_role;

notify pgrst,'reload schema';
commit;
