-- User-approved export priority over untouched automatic order reservations.
-- Never displace a downloaded/offline, claimed, scanned or prepared workspace.
create function mobile_picking_private.export_donor_unstarted(l mobile_picking_private.lines)
returns boolean language sql stable set search_path='' as $$
 select (l).status='reserved' and (l).offline_prefetched
  and (l).owner_id='00000000-0000-0000-0000-000000000000'::uuid
  and (l).movement_date=((now()at time zone 'Asia/Dubai')+interval '3 hours')::date
  and (l).result_id is null and (l).handled_at is null and (l).prepared_by is null
  and (l).store_corrected_at is null and nullif(btrim((l).scanned_barcode),'')is null
  and not (l).not_found and not (l).barcode_unreadable
  and not exists(select 1 from mobile_picking_private.category_claims c
   where c.branch=(l).branch and c.movement_date=(l).movement_date and c.category=(l).category and(c.active or c.offline_pinned))
  and not exists(select 1 from mobile_picking_private.verifications v
   where v.branch=(l).branch and v.movement_date=(l).movement_date and v.category=(l).category
    and(v.phase='working' or exists(select 1 from jsonb_array_elements(v.counts)x where x->>'item_code'=(l).item_code and(x->>'qty')::numeric>0)))
  and not exists(select 1 from mobile_picking_private.export_batch_plans p where p.line_id=(l).id)
  and not exists(select 1 from mobile_picking_private.export_batch_holds h where h.line_id=(l).id)
  and not exists(select 1 from mobile_picking_private.store_retained_allocations h where h.line_id=(l).id)
$$;
revoke all on function mobile_picking_private.export_donor_unstarted(mobile_picking_private.lines) from public,anon,authenticated;

create function mobile_picking_private.reclaim_export_batch(p_recipient uuid,p_item text,p_batch text,p_wanted numeric,p_report date,p_keys bigint[])
returns uuid[] language plpgsql set search_path='' as $$
declare d record;l mobile_picking_private.lines;free numeric;take numeric;batch_qty numeric;
 changed uuid[]:='{}';before_state jsonb;recipient mobile_picking_private.lines;
begin
 if coalesce(cardinality(p_keys),0)=0 or p_wanted<=0 then return changed;end if;
 select * into recipient from mobile_picking_private.lines where id=p_recipient;
 -- A missing/expired/depleted report batch cannot be made available by releasing
 -- a reservation. Caller holds ledger SHARE and the original SKU advisory lock.
 if not exists(select 1 from public.stk_ledger_batch s where s.company='APG'and s.report_branch_id=68
  and s.branch_name='STORE'and s.report_date=p_report and s.item_code=p_item and coalesce(btrim(s.batch_no),'')=p_batch
  group by s.item_code having sum(s.actual_qty)>0 and(min(s.expiry_date)is null or min(s.expiry_date)>=(now()at time zone 'Asia/Dubai')::date))then return changed;end if;
 for d in select a.line_id from mobile_picking_private.allocations a join mobile_picking_private.lines z on z.id=a.line_id
  where a.item_code=p_item and a.batch_no=p_batch and a.line_id<>p_recipient and z.branch<>recipient.branch
   and hashtextextended('mobile-category:'||z.movement_date||':'||z.branch||':'||z.category,0)=any(p_keys)
   and mobile_picking_private.export_donor_unstarted(z) order by z.branch,z.category,z.id loop
  select coalesce(max(s.available_qty),0)into free from mobile_picking_private.export_stock(p_recipient,p_item,p_report)s where s.batch_no=p_batch;
  exit when free>=p_wanted;
  select *into l from mobile_picking_private.lines where id=d.line_id for update;
  if not mobile_picking_private.export_donor_unstarted(l)then continue;end if;
  select qty into batch_qty from mobile_picking_private.allocations where line_id=l.id and batch_no=p_batch for update;
  if batch_qty is null then continue;end if;
  take:=least(batch_qty,p_wanted-free);before_state:=mobile_picking_private.line_json(l.id);
  if take=batch_qty then delete from mobile_picking_private.allocations where line_id=l.id and batch_no=p_batch;
  else update mobile_picking_private.allocations set qty=qty-take where line_id=l.id and batch_no=p_batch;end if;
  update mobile_picking_private.lines set qty=(select coalesce(sum(a.qty),0)from mobile_picking_private.allocations a where a.line_id=l.id),
   revision=revision+1,updated_at=clock_timestamp()where id=l.id;
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
   values(l.id,auth.uid(),'export_priority_release',before_state,mobile_picking_private.line_json(l.id),
    format('Untouched order reservation: %s BOX of batch %s prioritized for export to %s / %s.',take,p_batch,recipient.branch,recipient.category));
  changed:=array_append(changed,l.id);
 end loop;
 return changed;
end $$;
revoke all on function mobile_picking_private.reclaim_export_batch(uuid,text,text,numeric,date,bigint[]) from public,anon,authenticated;

do $patch$ declare d text;old text;begin
 d:=pg_get_functiondef('public.store_pick_transfer_export(text,date,text)'::regprocedure);
 old:='categories text[];cycle date:=';
 if position(old in d)=0 then raise exception 'Unexpected export declaration';end if;
 d:=replace(d,old,'previous_refresh text:=current_setting(''mobile_picking.background_refresh'',true);donor_keys bigint[]:=''{}'';donor_ids uuid[]:=''{}'';donor record;refill mobile_picking_private.lines;donor_key bigint;wanted numeric;budget_remaining numeric;used numeric;available numeric;categories text[];cycle date:=');
 old:='lock table public.stk_ledger_batch in share mode;';
 if position(old in d)=0 then raise exception 'Unexpected export ledger lock';end if;
 d:=replace(d,old,$locks$
 -- Acquire donor category locks nonblocking BEFORE ledger/SKU locks. A busy or
 -- newly claimed section is skipped; never wait in the inverse claim lock order.
 base:=mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);
 for donor in select distinct z.branch,z.movement_date,z.category
  from mobile_picking_private.lines z where z.movement_date=p_date and z.branch<>p_branch
   and exists(select 1 from jsonb_array_elements(base->'rows')x where x->>'item_code'=z.item_code)
   and mobile_picking_private.export_donor_unstarted(z) order by z.branch,z.category loop
  donor_key:=hashtextextended('mobile-category:'||donor.movement_date||':'||donor.branch||':'||donor.category,0);
  if pg_try_advisory_xact_lock(donor_key)then donor_keys:=array_append(donor_keys,donor_key);end if;
 end loop;
 lock table public.stk_ledger_batch in share mode;$locks$);
 old:='for item in select x->>''item_code'' code,min(x->>''description'') description';
 if position(old in d)=0 then raise exception 'Unexpected export item loop';end if;
 d:=replace(d,old,'perform set_config(''mobile_picking.background_refresh'',''deferred'',true);'||E'\n '||old);
 old:='remaining:=l.qty;chosen:=''[]'';';
 if position(old in d)=0 then raise exception 'Unexpected export plan start';end if;
 d:=replace(d,old,$preferred$
 -- Preserve the prepared branch's batch first, displacing only unused automatic
 -- budgets. The original prepared allocation/verification evidence never changes.
 budget_remaining:=l.qty;
 for row in select x from jsonb_array_elements(preferred)x loop
  exit when budget_remaining<=0;wanted:=least(budget_remaining,(row->>'batch_qty')::numeric);
  if free ?(row->>'batch_no')and coalesce((free->>(row->>'batch_no'))::numeric,0)<wanted then
   donor_ids:=donor_ids||mobile_picking_private.reclaim_export_batch(l.id,l.item_code,row->>'batch_no',wanted,pub.report_date,donor_keys);
   select coalesce(max(s.available_qty),0)into available from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date)s where s.batch_no=row->>'batch_no';
   free:=jsonb_set(free,array[row->>'batch_no'],to_jsonb(available));
  end if;
  budget_remaining:=budget_remaining-wanted;
 end loop;
 remaining:=l.qty;chosen:='[]';$preferred$);
 old:=$fallback$from jsonb_each_text(free) e where e.value::numeric>0 order by (expiries->>e.key)::date nulls last,e.key loop
   exit when remaining<=0;take:=least(remaining,pool.available_qty);$fallback$;
 if position(old in d)=0 then raise exception 'Unexpected export deficit loop';end if;
 d:=replace(d,old,$fallback$
    from jsonb_each_text(free) e order by (expiries->>e.key)::date nulls last,e.key loop
   exit when remaining<=0;
   select coalesce(sum((x->>'batch_qty')::numeric),0)into used from jsonb_array_elements(chosen)x where x->>'batch_no'=pool.batch_no;
   select coalesce(max(s.available_qty),0)into available from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date)s where s.batch_no=pool.batch_no;
   if available-used<remaining then
    donor_ids:=donor_ids||mobile_picking_private.reclaim_export_batch(l.id,l.item_code,pool.batch_no,used+remaining,pub.report_date,donor_keys);
    select coalesce(max(s.available_qty),0)into available from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date)s where s.batch_no=pool.batch_no;
   end if;
   take:=least(remaining,greatest(0,available-used));if take<=0 then continue;end if;$fallback$);
 old:='-- Preserve the existing product order, including Both; sort batches within SKU.';
 if position(old in d)=0 then raise exception 'Unexpected export completion';end if;
 d:=replace(d,old,$reassign$
 -- Only AFTER the recipient plans/holds consume stock, refill displaced donors
 -- with the normal FEFO allocator. A shortage stays reserved with lower/zero
 -- downloaded capacity and no fabricated blank-batch allocation.
 for refill in select distinct z.*from mobile_picking_private.lines z where z.id=any(donor_ids)order by z.branch,z.category,z.item_code loop
  if mobile_picking_private.export_donor_unstarted(refill)then
   perform mobile_picking_private.reserve_background_item(refill.branch,refill.movement_date,refill.category,refill.item_code,refill.expected_qty,pub.report_date,pub.source_hash);
  end if;
 end loop;
 perform set_config('mobile_picking.background_refresh',coalesce(previous_refresh,''),true);
 if previous_refresh is distinct from 'deferred'then
  for donor in select distinct z.branch,z.movement_date from mobile_picking_private.lines z where z.id=any(donor_ids)order by z.branch loop
   perform mobile_picking_private.refresh_monitor(donor.branch,donor.movement_date);
  end loop;
 end if;
 -- Preserve the existing product order, including Both; sort batches within SKU.$reassign$);
 old:=E'return result;\nend';
 if position(old in d)=0 then raise exception 'Unexpected export exception boundary';end if;
 d:=replace(d,old,$finish$
 return result;
exception
 when lock_not_available then
  perform set_config('mobile_picking.background_refresh',coalesce(previous_refresh,''),true);
  raise sqlstate 'PT409'using message='Stock is busy. Please retry the export. No partial transfer was saved.';
 when query_canceled then
  perform set_config('mobile_picking.background_refresh',coalesce(previous_refresh,''),true);
  raise sqlstate 'PT409'using message='Export took too long. Please retry. No partial transfer was saved.';
 when others then
  perform set_config('mobile_picking.background_refresh',coalesce(previous_refresh,''),true);raise;
end$finish$);
 execute d;
end $patch$;
notify pgrst,'reload schema';
