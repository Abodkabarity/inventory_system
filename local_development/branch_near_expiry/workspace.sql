-- Transactional Near Expiry review workspace. Applied to the linked Inventory
-- System database on 2026-11-05 with the user's explicit authorization.
-- Uses the existing APG scanner sessions/items. No source data is copied.
begin;
create schema if not exists branch_near_expiry_private;
revoke all on schema branch_near_expiry_private from public, anon;
grant usage on schema branch_near_expiry_private to authenticated;

create table branch_near_expiry_private.months (
  branch_name text not null references public.branches(branch_name),
  month date not null check (extract(day from month) = 1),
  revision bigint not null default 0,
  reviewed jsonb not null default '{}'::jsonb,
  confirmed_at timestamptz,
  confirmed_by uuid,
  primary key (branch_name, month)
);
alter table branch_near_expiry_private.months enable row level security;
create table branch_near_expiry_private.audit (
  id bigint generated always as identity primary key,
  branch_name text not null,
  month date not null,
  actor uuid default auth.uid(),
  action text not null,
  before_data jsonb,
  after_data jsonb,
  created_at timestamptz not null default now()
);
alter table branch_near_expiry_private.audit enable row level security;
revoke all on all tables in schema branch_near_expiry_private from public,anon,authenticated;

create function branch_near_expiry_private.period(p_source timestamptz, p_created timestamptz)
returns date language sql immutable set search_path = '' as $$
  select date_trunc('month', coalesce(p_source,p_created) at time zone 'Asia/Dubai')::date;
$$;
create index branch_near_expiry_session_month_idx on public.stock_take_sessions
  (branch_name, (branch_near_expiry_private.period(source_created_at,created_at)), id)
  where source_kind = 'near_expiry';

-- Every entry point (including the scanner's ordinary table upserts) uses this
-- same lock. Confirmation and incoming scans cannot pass one another.
create function branch_near_expiry_private.lock_month(p_branch text,p_month date)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('branch-near-expiry:' || p_branch || ':' || p_month::text,0));
  insert into branch_near_expiry_private.months(branch_name,month)
    values(p_branch,p_month) on conflict do nothing;
  if exists(select 1 from branch_near_expiry_private.months
    where branch_name=p_branch and month=p_month and confirmed_at is not null) then
    raise exception 'This Near Expiry month is confirmed and permanently locked.' using errcode='55000';
  end if;
end;
$$;

create function branch_near_expiry_private.guard_source()
returns trigger language plpgsql security definer set search_path = '' as $$
declare old_doc jsonb; new_doc jsonb; ctx record; old_session uuid; new_session uuid;
begin
  if TG_OP <> 'INSERT' then old_doc := to_jsonb(old); end if;
  if TG_OP <> 'DELETE' then new_doc := to_jsonb(new); end if;
  if TG_TABLE_NAME = 'stock_take_near_expiry_items' then
    old_session := (old_doc->>'session_id')::uuid;
    new_session := (new_doc->>'session_id')::uuid;
    -- A stale offline scanner must not resurrect a row removed/merged in review.
    if TG_OP='UPDATE' and old.deleted_at is not null
      and old.metadata ? 'branch_review_removed' then
      raise exception 'This entry was removed during branch review. Refresh your scanner.' using errcode='55000';
    end if;
    for ctx in
      select distinct s.branch_name, branch_near_expiry_private.period(s.source_created_at,s.created_at) as month
      from public.stock_take_sessions s where s.id in (old_session,new_session)
      order by 1,2
    loop
      perform branch_near_expiry_private.lock_month(ctx.branch_name,ctx.month);
      update branch_near_expiry_private.months set revision=revision+1
        where branch_name=ctx.branch_name and month=ctx.month;
      insert into branch_near_expiry_private.audit(branch_name,month,action,before_data,after_data)
        values(ctx.branch_name,ctx.month,TG_OP,old_doc,new_doc);
    end loop;
  else
    for ctx in
      select distinct d->>'branch_name' as branch_name,
        branch_near_expiry_private.period((d->>'source_created_at')::timestamptz,(d->>'created_at')::timestamptz) as month
      from (values(old_doc),(new_doc)) docs(d)
      where d->>'source_kind'='near_expiry' and d->>'branch_name' is not null
      order by 1,2
    loop
      perform branch_near_expiry_private.lock_month(ctx.branch_name,ctx.month);
      update branch_near_expiry_private.months set revision=revision+1
        where branch_name=ctx.branch_name and month=ctx.month;
    end loop;
  end if;
  if TG_OP='DELETE' then return old; end if;
  return new;
end;
$$;
create trigger branch_near_expiry_guard_items before insert or update or delete
  on public.stock_take_near_expiry_items for each row
  execute function branch_near_expiry_private.guard_source();
-- Run after stock_take_sessions_prepare_branch so resolved aliases cannot skip a lock.
create trigger z_branch_near_expiry_guard_sessions before insert or update or delete
  on public.stock_take_sessions for each row
  execute function branch_near_expiry_private.guard_source();

create function branch_near_expiry_private.rows(p_branch text,p_month date)
returns table(doc jsonb) language sql stable set search_path = '' as $$
  select to_jsonb(i) || jsonb_build_object('project_name',s.name,
    'duplicate_key',md5(jsonb_build_array(i.item_code,lower(btrim(i.unit_type)),
      date_trunc('month',i.expiry_date)::date)::text))
  from public.stock_take_near_expiry_items i
  join public.stock_take_sessions s on s.id=i.session_id
  where s.branch_name=p_branch and s.source_kind='near_expiry'
    and s.status <> 'archived' and i.deleted_at is null
    and branch_near_expiry_private.period(s.source_created_at,s.created_at)=p_month;
$$;
create function branch_near_expiry_private.duplicates(p_branch text,p_month date)
returns table(key text,fingerprint text,ids uuid[]) language sql stable set search_path = '' as $$
  select doc->>'duplicate_key',md5(jsonb_agg(doc order by doc->>'id')::text),
    array_agg((doc->>'id')::uuid order by doc->>'id')
  from branch_near_expiry_private.rows(p_branch,p_month)
  group by doc->>'duplicate_key' having count(*)>1;
$$;

create or replace function branch_near_expiry_private.workspace(p_branch text,p_action text,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  -- TEMPORARY local trial. Restore false with the Dart edit config after testing.
  allow_history_editing_for_testing constant boolean := true;
  month_start date := date_trunc('month',now() at time zone 'Asia/Dubai')::date;
  requested_month date := coalesce((p_payload->>'month')::date,month_start);
  state branch_near_expiry_private.months%rowtype;
  entry public.stock_take_near_expiry_items%rowtype;
  dup record; product jsonb; result jsonb; page_rows jsonb; projects jsonb;
  total bigint; unresolved bigint; off integer := coalesce((p_payload->>'offset')::integer,0);
  lim integer := coalesce((p_payload->>'limit')::integer,5000);
  target_session_id uuid; qty numeric; unit_name text; expiry date; survivor uuid;
  selected_ids uuid[]; affected integer := 0; compatible integer;
  change_count integer; invalid_excel_row integer;
begin
  if auth.uid() is null or not stock_take_private.can_access_branch(p_branch)
     or coalesce(stock_take_private.current_user_role(),'') not in ('branch','store','inventory','zone_manager') then
    raise insufficient_privilege using message='Near Expiry branch access denied';
  end if;
  if requested_month <> date_trunc('month',requested_month)::date or requested_month > month_start then
    raise exception 'Invalid review month';
  end if;
  if p_action <> 'load' then
    if requested_month <> month_start and (not allow_history_editing_for_testing or p_action in ('create_project','confirm')) then
      raise exception 'Only the current month can be reviewed.';
    end if;
    perform branch_near_expiry_private.lock_month(p_branch,requested_month);
    select * into state from branch_near_expiry_private.months where branch_name=p_branch and month=requested_month;
    if (p_payload->>'revision')::bigint is distinct from state.revision then
      raise exception 'The count changed on another device. Refresh and review the latest entries.' using errcode='PT409';
    end if;
    if p_action='import_excel' then
      if jsonb_typeof(p_payload->'changes') is distinct from 'array' then
        raise exception 'Choose a Near Expiry edit workbook with changes.';
      end if;
      change_count := jsonb_array_length(p_payload->'changes');
      if change_count not between 1 and 5000 then
        raise exception 'Apply between 1 and 5,000 Excel changes at a time.';
      end if;
      with edits as (
        select * from jsonb_to_recordset(p_payload->'changes')
          as c(id uuid, excel_row integer, remove boolean, quantity numeric, expiry_date date)
      ), invalid as (
        select min(c.excel_row) as excel_row
        from edits c
        left join public.stock_take_near_expiry_items i on i.id=c.id and i.deleted_at is null
        left join public.stock_take_sessions s on s.id=i.session_id
          and s.branch_name=p_branch and s.source_kind='near_expiry' and s.status<>'archived'
          and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month
        where s.id is null or c.remove is null or c.excel_row is null or c.excel_row<6
          or (not c.remove and (c.quantity is null or c.quantity<=0
            or c.quantity::text in ('NaN','Infinity','-Infinity') or c.expiry_date is null
            or c.expiry_date not between date '1900-01-01' and date '9999-12-31'))
        having count(*)>0
        union all
        select min(excel_row) from edits group by id having count(*)>1
      )
      select min(coalesce(excel_row,0)) into invalid_excel_row from invalid;
      if invalid_excel_row is not null then
        raise exception 'Excel row % is invalid or no longer available. Download a fresh workbook and check the row.', invalid_excel_row;
      end if;
      update public.stock_take_near_expiry_items i
      set quantity=case when c.remove then i.quantity else c.quantity end,
          expiry_date=case when c.remove or c.expiry_date=i.expiry_date then i.expiry_date
            else date_trunc('month',c.expiry_date)::date end,
          deleted_at=case when c.remove then now() else i.deleted_at end,
          metadata=case when c.remove then i.metadata || jsonb_build_object('branch_review_removed','deleted')
            else i.metadata end
      from jsonb_to_recordset(p_payload->'changes')
        as c(id uuid, excel_row integer, remove boolean, quantity numeric, expiry_date date)
      where i.id=c.id;
      get diagnostics affected = row_count;
      if affected<>change_count then
        raise exception 'The count changed. Download a fresh workbook and try again.' using errcode='PT409';
      end if;
    elsif p_action in ('delete_selected','merge_selected') then
      if jsonb_typeof(p_payload->'ids') is distinct from 'array'
        or jsonb_array_length(p_payload->'ids') < (case when p_action='merge_selected' then 2 else 1 end)
        or jsonb_array_length(p_payload->'ids') > 5000 then
        raise exception 'Select valid entries (up to 5000 per action).';
      end if;
      select array_agg(id order by id) into selected_ids from
        (select distinct value::uuid as id from jsonb_array_elements_text(p_payload->'ids')) ids;
      if cardinality(selected_ids) <> jsonb_array_length(p_payload->'ids') then
        raise exception 'Selected entry IDs must be unique.';
      end if;
      select count(*) into affected from branch_near_expiry_private.rows(p_branch,requested_month)
        where (doc->>'id')::uuid=any(selected_ids);
      if affected <> cardinality(selected_ids) then
        raise exception 'Selected entries changed or are outside this branch/month. Refresh.' using errcode='PT409';
      end if;
      if p_action='delete_selected' then
        update public.stock_take_near_expiry_items set deleted_at=now(),
          metadata=metadata || jsonb_build_object('branch_review_removed','deleted')
          where id=any(selected_ids);
      else
        select count(distinct doc->>'duplicate_key') into compatible
          from branch_near_expiry_private.rows(p_branch,requested_month)
          where (doc->>'id')::uuid=any(selected_ids);
        if compatible <> 1 then raise exception 'Merge requires the same product, unit and expiry month.'; end if;
        if exists(select 1 from public.stock_take_near_expiry_items where id=any(selected_ids)
          and (quantity<=0 or quantity::text in ('NaN','Infinity','-Infinity'))) then
          raise exception 'Correct invalid quantities before merging.';
        end if;
        survivor := selected_ids[1];
        select sum(quantity) into qty from public.stock_take_near_expiry_items where id=any(selected_ids);
        update public.stock_take_near_expiry_items set quantity=qty,
          metadata=metadata || jsonb_build_object('branch_review_merged_ids',to_jsonb(selected_ids)) where id=survivor;
        update public.stock_take_near_expiry_items set deleted_at=now(),
          metadata=metadata || jsonb_build_object('branch_review_removed','merged','merged_into',survivor)
          where id=any(selected_ids) and id<>survivor;
      end if;
    elsif p_action='remove_exact_duplicates' then
      -- The month lock/revision guard cover all projects, independent of filters.
      -- Keep one unchanged quantity per exact match. Never sum here.
      with ranked as (
        select i.id,
          first_value(i.id) over exact_match as keep_id,
          row_number() over exact_match as row_no
        from public.stock_take_near_expiry_items i
        join public.stock_take_sessions s on s.id=i.session_id
        where s.branch_name=p_branch and s.source_kind='near_expiry' and s.status<>'archived'
          and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month
          and i.deleted_at is null and i.quantity>0 and i.quantity::text not in ('NaN','Infinity','-Infinity')
        window exact_match as (partition by i.item_code,btrim(coalesce(i.item_name,'')),
          btrim(coalesce(i.barcode,'')),lower(btrim(i.unit_type)),date_trunc('month',i.expiry_date),i.quantity order by i.id)
      )
      update public.stock_take_near_expiry_items i set deleted_at=now(),
        metadata=i.metadata || jsonb_build_object('branch_review_removed','duplicate','duplicate_of',r.keep_id)
        from ranked r where i.id=r.id and r.row_no>1;
      get diagnostics affected = row_count;
    elsif p_action in ('update','delete') then
      select i.* into entry from public.stock_take_near_expiry_items i
        join public.stock_take_sessions s on s.id=i.session_id
        where i.id=(p_payload->>'id')::uuid and i.deleted_at is null
          and s.branch_name=p_branch and s.source_kind='near_expiry' and s.status<>'archived'
          and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month;
      if not found then raise exception 'Entry is no longer available. Refresh.'; end if;
      if (p_payload ? 'expected_updated_at' and entry.updated_at is distinct from (p_payload->>'expected_updated_at')::timestamptz)
        or (p_payload ? 'expected_quantity' and entry.quantity is distinct from (p_payload->>'expected_quantity')::numeric)
        or (p_payload ? 'expected_expiry_date' and entry.expiry_date is distinct from (p_payload->>'expected_expiry_date')::date) then
        raise exception 'This entry changed on another device. Refresh before saving.' using errcode='PT409';
      end if;
      if p_action='delete' then
        update public.stock_take_near_expiry_items set deleted_at=now(),
          metadata=metadata || jsonb_build_object('branch_review_removed','deleted') where id=entry.id;
      else
        qty := (p_payload->>'quantity')::numeric;
        expiry := (p_payload->>'expiry_date')::date;
        if qty is null or qty <= 0 or qty::text in ('NaN','Infinity','-Infinity') or expiry is null then
          raise exception 'A positive finite quantity and expiry month are required.';
        end if;
        update public.stock_take_near_expiry_items set quantity=qty,
          expiry_date=case when expiry=entry.expiry_date then expiry else date_trunc('month',expiry)::date end
          where id=entry.id;
      end if;
    elsif p_action in ('review','merge') then
      select * into dup from branch_near_expiry_private.duplicates(p_branch,requested_month)
        where key=p_payload->>'key';
      if not found then raise exception 'Duplicate group changed. Refresh.'; end if;
      if p_action='review' then
        update branch_near_expiry_private.months set reviewed=reviewed || jsonb_build_object(dup.key,dup.fingerprint),
          revision=revision+1 where branch_name=p_branch and month=requested_month;
      else
        survivor := dup.ids[1];
        select sum(quantity) into qty from public.stock_take_near_expiry_items where id=any(dup.ids);
        update public.stock_take_near_expiry_items set quantity=qty,
          metadata=metadata || jsonb_build_object('branch_review_merged_ids',to_jsonb(dup.ids)) where id=survivor;
        update public.stock_take_near_expiry_items set deleted_at=now(),
          metadata=metadata || jsonb_build_object('branch_review_removed','merged','merged_into',survivor)
          where id=any(dup.ids) and id<>survivor;
      end if;
    elsif p_action='add' then
      target_session_id := (p_payload->>'session_id')::uuid;
      if not exists(select 1 from public.stock_take_sessions s where s.id=target_session_id
        and s.branch_name=p_branch and s.source_kind='near_expiry' and s.status in ('draft','imported')
        and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month) then
        raise exception 'Choose an open project for this month.';
      end if;
      select to_jsonb(r) into product from public.item_report_apg r
        where r.item_code=p_payload->>'item_code' and lower(btrim(r.status))='active'
          and lower(btrim(r.is_block))='unchecked';
      if product is null then raise exception 'Product is no longer active and unblocked.'; end if;
      unit_name := btrim(p_payload->>'unit_type');
      if lower(unit_name) not in (lower(coalesce(nullif(btrim(product->>'unit'),''),
        nullif(upper(split_part(btrim(product->>'unit_type'),' ',1)),''),'BOX')),
        lower(case when coalesce((product->>'subunit_count')::numeric,0)>0 then nullif(btrim(product->>'subunit'),'') end))
        or unit_name is null or unit_name='' then
        raise exception 'Select a valid product unit.';
      end if;
      -- SQL NOT IN with a null subunit must not accept an arbitrary unit.
      if lower(unit_name) is distinct from lower(coalesce(nullif(btrim(product->>'unit'),''),
        nullif(upper(split_part(btrim(product->>'unit_type'),' ',1)),''),'BOX'))
        and (lower(unit_name) is distinct from lower(nullif(btrim(product->>'subunit'),''))
          or coalesce((product->>'subunit_count')::numeric,0)<=0) then
        raise exception 'Select a valid product unit.';
      end if;
      qty := (p_payload->>'quantity')::numeric; expiry := (p_payload->>'expiry_date')::date;
      if qty is null or qty<=0 or qty::text in ('NaN','Infinity','-Infinity') or expiry is null then
        raise exception 'A positive finite quantity and expiry month are required.';
      end if;
      -- Same scanner behavior: repeated scans in one project add to that unit/month.
      select * into entry from public.stock_take_near_expiry_items i where i.session_id=target_session_id
        and i.item_code=p_payload->>'item_code' and lower(btrim(i.unit_type))=lower(unit_name)
        and date_trunc('month',i.expiry_date)=date_trunc('month',expiry) and i.deleted_at is null
        order by i.id limit 1;
      if found then
        if coalesce((p_payload->>'require_new_unit')::boolean,false) then
          raise exception 'This unit already has a count. Refresh before editing.';
        end if;
        update public.stock_take_near_expiry_items set quantity=quantity+qty where id=entry.id;
      else
        insert into public.stock_take_near_expiry_items(session_id,item_code,item_name,barcode,unit_type,quantity,expiry_date)
          values(target_session_id,product->>'item_code',product->>'item_name',nullif(p_payload->>'barcode',''),unit_name,qty,date_trunc('month',expiry)::date);
      end if;
    elsif p_action='create_project' then
      if nullif(btrim(p_payload->>'name'),'') is null then raise exception 'Project name is required.'; end if;
      insert into public.stock_take_sessions(name,branch_name,source_branch_name,source_kind,created_by)
        values(btrim(p_payload->>'name'),p_branch,p_branch,'near_expiry',auth.uid());
    elsif p_action='confirm' then
      if not exists(select 1 from branch_near_expiry_private.rows(p_branch,requested_month)) then
        raise exception 'There are no entries to confirm.';
      end if;
      if exists(select 1 from branch_near_expiry_private.rows(p_branch,requested_month)
        where (doc->>'quantity')::numeric<=0 or (doc->>'quantity') in ('NaN','Infinity','-Infinity')) then
        raise exception 'Remove or correct entries with invalid quantities before confirmation.';
      end if;
      if exists(select 1 from branch_near_expiry_private.duplicates(p_branch,requested_month) d
        where (state.reviewed->>d.key) is distinct from d.fingerprint) then
        raise exception 'Review every duplicate group before confirming.';
      end if;
      update branch_near_expiry_private.months set confirmed_at=now(),confirmed_by=auth.uid(),revision=revision+1
        where branch_name=p_branch and month=requested_month;
    else raise exception 'Unknown Near Expiry action';
    end if;
    insert into branch_near_expiry_private.audit(branch_name,month,action,after_data)
      values(p_branch,requested_month,p_action,p_payload);
    return jsonb_build_object('ok',true,'affected',affected);
  end if;

  if off<0 or lim<1 or lim>5000 then raise exception 'Invalid page size'; end if;
  perform pg_advisory_xact_lock_shared(hashtextextended('branch-near-expiry:' || p_branch || ':' || requested_month::text,0));
  select * into state from branch_near_expiry_private.months where branch_name=p_branch and month=requested_month;
  -- Hold a shared lock throughout the read so rows/projects/revision agree.
  select count(*) into total from branch_near_expiry_private.rows(p_branch,requested_month);
  select coalesce(jsonb_agg(doc order by doc->>'id'),'[]'::jsonb) into page_rows from
    (select doc from branch_near_expiry_private.rows(p_branch,requested_month) order by doc->>'id' offset off limit lim) p;
  select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'status',s.status) order by s.name,s.id),'[]'::jsonb)
    into projects from public.stock_take_sessions s where s.branch_name=p_branch and s.source_kind='near_expiry'
      and s.status<>'archived' and branch_near_expiry_private.period(s.source_created_at,s.created_at)=requested_month;
  select count(*) into unresolved from branch_near_expiry_private.duplicates(p_branch,requested_month) d
    where (state.reviewed->>d.key) is distinct from d.fingerprint;
  select jsonb_build_object('month',requested_month,'revision',coalesce(state.revision,0),'total',total,
    'excel_import_ready',true,
    'confirmed_at',state.confirmed_at,'confirmed_by',state.confirmed_by,'projects',projects,'rows',page_rows,
    'unresolved_duplicates',unresolved,'reviewed_keys',coalesce((select jsonb_agg(d.key)
      from branch_near_expiry_private.duplicates(p_branch,requested_month) d
      where state.reviewed->>d.key=d.fingerprint),'[]'::jsonb)) into result;
  return result;
end;
$$;

revoke all on all functions in schema branch_near_expiry_private from public,anon,authenticated;
grant execute on function branch_near_expiry_private.workspace(text,text,jsonb) to authenticated;
create function public.branch_near_expiry_workspace(p_branch text,p_action text default 'load',p_payload jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path = '' as $$
  select branch_near_expiry_private.workspace(p_branch,p_action,p_payload);
$$;
revoke all on function public.branch_near_expiry_workspace(text,text,jsonb) from public,anon;
grant execute on function public.branch_near_expiry_workspace(text,text,jsonb) to authenticated;
commit;
