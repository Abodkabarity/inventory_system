-- Whole BOX takes per batch. Source stock and historical physical evidence remain exact.
set local lock_timeout='5s';set local statement_timeout='30s';

CREATE OR REPLACE FUNCTION mobile_picking_private.stock(p_item text)
 RETURNS TABLE(batch_no text, expiry_date date, available_qty numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with latest as (
    select max(s.report_date) d from public.stk_ledger_batch s
    where s.company='APG' and s.report_branch_id=68 and s.branch_name='STORE'
  ), pools as (
    select coalesce(btrim(s.batch_no),'') batch_no,min(s.expiry_date) filter(where s.actual_qty>0) expiry_date,sum(s.actual_qty) actual_qty
    from public.stk_ledger_batch s,latest
    where s.report_date=latest.d and s.company='APG' and s.report_branch_id=68
      and s.branch_name='STORE' and s.item_code=p_item
    group by coalesce(btrim(s.batch_no),'')
  ), commitments as (
    select a.batch_no,mobile_picking_private.export_original_commitment(a.qty,a.batch_no,ep.original_qty,ep.planned_qty) qty from mobile_picking_private.allocations a
    join mobile_picking_private.lines l on l.id=a.line_id left join mobile_picking_private.export_batch_plans ep on ep.line_id=a.line_id
    where a.item_code=p_item and l.status in ('reserved','confirmed','submitted') and mobile_picking_private.reservation_cycle_active(l.movement_date)
    union all
    select h.batch_no,h.qty from mobile_picking_private.store_retained_allocations h
    where h.item_code=p_item and mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
  
    union all
    select h.batch_no,h.qty from mobile_picking_private.export_batch_holds h
    join mobile_picking_private.lines l on l.id=h.line_id
    where h.item_code=p_item and l.status in ('reserved','confirmed','submitted')
     and mobile_picking_private.reservation_cycle_active(h.held_cycle)
     and mobile_picking_private.reservation_cycle_active(l.movement_date)
  ), held as (
    select c.batch_no,sum(c.qty) qty from commitments c group by c.batch_no
  )
  select p.batch_no,p.expiry_date,trunc(greatest(0,p.actual_qty-coalesce(h.qty,0)))
  from pools p left join held h using(batch_no)
  where p.expiry_date is null or p.expiry_date>=(now() at time zone 'Asia/Dubai')::date
$function$;

CREATE OR REPLACE FUNCTION mobile_picking_private.export_stock(p_line uuid, p_item text, p_report date)
 RETURNS TABLE(batch_no text, expiry_date date, available_qty numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 with pools as (
  select coalesce(btrim(s.batch_no),'') batch_no,s.expiry_date,sum(s.actual_qty) qty,sum(sum(s.actual_qty))over(partition by coalesce(btrim(s.batch_no),'')) total_qty
  from public.stk_ledger_batch s where s.report_date=p_report and s.company='APG'
   and s.report_branch_id=68 and s.branch_name='STORE' and s.item_code=p_item
  group by coalesce(btrim(s.batch_no),''),s.expiry_date
 ), commitments as (
  select a.batch_no,mobile_picking_private.export_original_commitment(a.qty,a.batch_no,ep.original_qty,ep.planned_qty) qty from mobile_picking_private.allocations a
   join mobile_picking_private.lines l on l.id=a.line_id left join mobile_picking_private.export_batch_plans ep on ep.line_id=a.line_id
   where a.item_code=p_item and a.line_id<>p_line and l.status in('confirmed','submitted')
    and mobile_picking_private.reservation_cycle_active(l.movement_date)
  union all
  select h.batch_no,h.qty from mobile_picking_private.store_retained_allocations h
   where h.item_code=p_item and mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
  union all
  select h.batch_no,h.qty from mobile_picking_private.export_batch_holds h
   join mobile_picking_private.lines l on l.id=h.line_id
   where h.item_code=p_item and h.line_id<>p_line and l.status in('reserved','confirmed','submitted')
    and mobile_picking_private.reservation_cycle_active(h.held_cycle)
    and mobile_picking_private.reservation_cycle_active(l.movement_date)
 ), held as(select c.batch_no,sum(c.qty) qty from commitments c group by c.batch_no)
 select distinct on(p.batch_no) p.batch_no,p.expiry_date,trunc(greatest(0,least(p.qty,p.total_qty)-coalesce(h.qty,0)))
 from pools p left join held h using(batch_no)
 where p.qty>0 and (p.expiry_date is null or p.expiry_date>=(now()at time zone 'Asia/Dubai')::date)
 order by p.batch_no,
  (least(p.qty,p.total_qty)-coalesce(h.qty,0)>=coalesce((select l.qty from mobile_picking_private.lines l where l.id=p_line),0))desc,
  case when least(p.qty,p.total_qty)-coalesce(h.qty,0)>=coalesce((select l.qty from mobile_picking_private.lines l where l.id=p_line),0)then p.expiry_date end nulls last,
  least(p.qty,p.total_qty)-coalesce(h.qty,0)desc,p.expiry_date nulls last
$function$;

CREATE OR REPLACE FUNCTION public.store_pick_transfer_export(p_branch text, p_date date, p_category text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '20s'
 SET lock_timeout TO '5s'
AS $function$
declare uid uuid:=mobile_picking_private.assert_picker();base jsonb;result jsonb;ledger record;
 pub mobile_picking_private.ledger_publication;l mobile_picking_private.lines;item record;pool record;
 preferred jsonb;chosen jsonb;free jsonb;expiries jsonb;original_map jsonb;planned_map jsonb;row jsonb;
 remaining numeric;take numeric;needed numeric;original numeric;all_rows jsonb:='[]';
 previous_refresh text:=current_setting('mobile_picking.background_refresh',true);donor_keys bigint[]:='{}';donor_ids uuid[]:='{}';donor record;refill mobile_picking_private.lines;donor_key bigint;wanted numeric;budget_remaining numeric;used numeric;available numeric;categories text[];cycle date:=((now()at time zone 'Asia/Dubai')+interval '3 hours')::date;
begin
 if p_branch is null or p_date is null or p_category is null or p_category not in('Medicine','General','Both') then
  raise sqlstate '22023' using message='Choose a branch, date and section.';end if;
 -- Past-cycle files remain historical; they must not reserve current stock.
 if p_date<cycle then return mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);end if;
 if p_date<>cycle then raise sqlstate 'PT409' using message='Only current-cycle exports can refresh batches.';end if;
 categories:=case when p_category='Both' then array['General','Medicine'] else array[p_category] end;
 -- Category -> ledger SHARE -> sorted SKU locks: same order as existing writes.
 if 'General'=any(categories) then perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':General',0));end if;
 if 'Medicine'=any(categories) then perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':Medicine',0));end if;
 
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
 lock table public.stk_ledger_batch in share mode;
 select * into ledger from mobile_picking_private.require_cycle_ledger();
 select * into pub from mobile_picking_private.ledger_publication where singleton for share;
 if pub.generation is null or pub.report_date is distinct from ledger.report_date
  or pub.source_hash is distinct from ledger.source_hash or pub.imported_at is distinct from ledger.imported_at
  or pub.published_at<pub.imported_at or pub.row_count<=0
  or pub.row_count<>(select count(*) from public.stk_ledger_batch where report_date=pub.report_date and company='APG' and report_branch_id=68 and branch_name='STORE') then
  raise sqlstate 'PT409' using message='Publish a complete verified STORE batch report before exporting.';end if;
 -- This invokes the original approval and source/hash/allocation integrity gates.
 base:=mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);
 for item in select distinct x->>'item_code' code from jsonb_array_elements(base->'rows') x order by code loop
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||item.code,0));
 end loop;
 -- Re-read after lock waits; never validate or export a stale source snapshot.
 base:=mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);
 perform set_config('mobile_picking.background_refresh','deferred',true);
 for item in select x->>'item_code' code,min(x->>'description') description,min((x->>'quantity')::numeric) qty,
  jsonb_agg(x order by (x->>'expiry_date')::date nulls last,x->>'batch_no') original_rows
  from jsonb_array_elements(base->'rows') x group by x->>'item_code' order by x->>'item_code' loop
  select * into strict l from mobile_picking_private.lines where branch=p_branch and movement_date=p_date
   and category=any(categories) and item_code=item.code and status in('submitted','reconciled') for update;
  if l.status='reconciled' then raise sqlstate 'PT409' using message='This section already contains transferred items. Use its historical transfer record.';end if;
  if l.qty<>trunc(l.qty)then raise sqlstate 'PT409' using message='Prepared Qty must be whole BOX units. Review this product before exporting.';end if;
  if l.qty is distinct from item.qty then raise sqlstate 'PT409' using message='Prepared quantities changed. Refresh before exporting.';end if;
  select rows into preferred from mobile_picking_private.export_batch_plans where line_id=l.id;
  preferred:=coalesce(preferred,item.original_rows);
  select coalesce(jsonb_object_agg(s.batch_no,s.available_qty),'{}'),coalesce(jsonb_object_agg(s.batch_no,s.expiry_date),'{}')
   into free,expiries from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date) s;
  
 -- Preserve the prepared branch's batch first, displacing only unused automatic
 -- budgets. The original prepared allocation/verification evidence never changes.
 budget_remaining:=l.qty;
 for row in select x from jsonb_array_elements(preferred)x loop
  exit when budget_remaining<=0;wanted:=trunc(least(budget_remaining,(row->>'batch_qty')::numeric));
  if free ?(row->>'batch_no')and coalesce((free->>(row->>'batch_no'))::numeric,0)<wanted then
   donor_ids:=donor_ids||mobile_picking_private.reclaim_export_batch(l.id,l.item_code,row->>'batch_no',wanted,pub.report_date,donor_keys);
   select coalesce(max(s.available_qty),0)into available from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date)s where s.batch_no=row->>'batch_no';
   free:=jsonb_set(free,array[row->>'batch_no'],to_jsonb(available));
  end if;
  budget_remaining:=budget_remaining-wanted;
 end loop;
 remaining:=l.qty;chosen:='[]';
  -- First preserve each covered batch; no FEFO reshuffle of valid rows.
  for row in select x from jsonb_array_elements(preferred) x loop
   exit when remaining<=0;
   take:=trunc(least(remaining,(row->>'batch_qty')::numeric,coalesce((free->>(row->>'batch_no'))::numeric,0)));
   if take>0 then
    chosen:=chosen||jsonb_build_array(jsonb_build_object('batch_no',row->>'batch_no','expiry_date',expiries->(row->>'batch_no'),'batch_qty',take));
    free:=jsonb_set(free,array[row->>'batch_no'],to_jsonb((free->>(row->>'batch_no'))::numeric-take));remaining:=remaining-take;
   end if;
  end loop;
  -- Only the uncovered remainder is filled in FEFO order, with blank batches
  -- and unknown expiries kept compatible with the original approved template.
  for pool in select e.key batch_no,e.value::numeric available_qty,(expiries->>e.key)::date expiry_date
    
    from jsonb_each_text(free) e order by (expiries->>e.key)::date nulls last,e.key loop
   exit when remaining<=0;
   select coalesce(sum((x->>'batch_qty')::numeric),0)into used from jsonb_array_elements(chosen)x where x->>'batch_no'=pool.batch_no;
   select coalesce(max(s.available_qty),0)into available from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date)s where s.batch_no=pool.batch_no;
   if available-used<remaining then
    donor_ids:=donor_ids||mobile_picking_private.reclaim_export_batch(l.id,l.item_code,pool.batch_no,used+remaining,pub.report_date,donor_keys);
    select coalesce(max(s.available_qty),0)into available from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date)s where s.batch_no=pool.batch_no;
   end if;
   take:=trunc(least(remaining,greatest(0,available-used)));if take<=0 then continue;end if;
   chosen:=chosen||jsonb_build_array(jsonb_build_object('batch_no',pool.batch_no,'expiry_date',pool.expiry_date,'batch_qty',take));
   remaining:=remaining-take;
  end loop;
  if remaining>0 then raise sqlstate 'PT409' using message=format('Export stopped: %s (%s) is short by %s BOX in the latest available batch stock. Refresh stock before exporting.',item.description,item.code,remaining);end if;
  select jsonb_agg(jsonb_build_object('item_code',l.item_code,'description',item.description,'quantity',l.qty,
    'batch_no',q.batch_no,'expiry_date',q.expiry_date,'batch_qty',q.qty) order by q.expiry_date nulls last,q.batch_no)
   into chosen from(select x->>'batch_no' batch_no,min((x->>'expiry_date')::date) expiry_date,sum((x->>'batch_qty')::numeric) qty
    from jsonb_array_elements(chosen)x group by x->>'batch_no')q;
  for row in select x from jsonb_array_elements(chosen)x loop
   select coalesce(sum(a.qty),0) into original from mobile_picking_private.allocations a where a.line_id=l.id and a.batch_no=row->>'batch_no';
   needed:=greatest(0,(row->>'batch_qty')::numeric-original);
   if needed>0 then
    insert into mobile_picking_private.export_batch_holds(line_id,item_code,batch_no,expiry_date,held_cycle,qty)
     values(l.id,l.item_code,row->>'batch_no',(row->>'expiry_date')::date,p_date,needed)
    on conflict(line_id,batch_no,held_cycle) do update set qty=greatest(export_batch_holds.qty,excluded.qty),expiry_date=excluded.expiry_date,
     updated_at=clock_timestamp() where export_batch_holds.qty<excluded.qty or export_batch_holds.expiry_date is distinct from excluded.expiry_date;
   end if;
  end loop;
  select coalesce(jsonb_object_agg(a.batch_no,a.qty),'{}') into original_map from mobile_picking_private.allocations a where a.line_id=l.id;
  select jsonb_object_agg(x->>'batch_no',x->'batch_qty') into planned_map from jsonb_array_elements(chosen)x;
  insert into mobile_picking_private.export_batch_plans(line_id,original_qty,planned_qty,ledger_generation,rows)values(l.id,original_map,planned_map,pub.generation,chosen)
   on conflict(line_id) do update set original_qty=excluded.original_qty,planned_qty=excluded.planned_qty,ledger_generation=excluded.ledger_generation,rows=excluded.rows,updated_at=clock_timestamp()
   where export_batch_plans.rows is distinct from excluded.rows or export_batch_plans.ledger_generation<>excluded.ledger_generation
    or export_batch_plans.original_qty is distinct from excluded.original_qty;
  all_rows:=all_rows||chosen;
 end loop;
 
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
 -- Preserve the existing product order, including Both; sort batches within SKU.
 select coalesce(jsonb_agg(x order by o.position,(x->>'expiry_date')::date nulls last,x->>'batch_no'),'[]') into all_rows
  from jsonb_array_elements(all_rows)x join (
    select value->>'item_code' code,min(ordinality) position from jsonb_array_elements(base->'rows')with ordinality group by value->>'item_code'
  )o on o.code=x->>'item_code';
 result:=base||jsonb_build_object('rows',all_rows);
 insert into mobile_picking_private.export_batch_receipts(branch,movement_date,category,ledger_generation,ledger_source_hash,ledger_report_date,ledger_imported_at,source_hash,plan_hash,actor,response)
 values(p_branch,p_date,p_category,pub.generation,pub.source_hash,pub.report_date,pub.imported_at,md5(base::text),md5(result::text),uid,result) on conflict do nothing;
 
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
end $function$;

CREATE OR REPLACE FUNCTION mobile_picking_private.amend_pick(p_branch text, p_date date, p_category text, p_picker text, p_item text, p_qty numeric, p_revision bigint, p_request_id uuid, p_barcode text, p_returned boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=mobile_picking_private.assert_picker();v_line mobile_picking_private.lines;
  v_op mobile_picking_private.operations;v_payload jsonb;v_before jsonb;v_response jsonb;
  v_expected numeric;v_class text;v_delta numeric;v_remaining numeric;v_take numeric;
  v_date date;v_hash text;v_pool record;
begin
  p_picker:=btrim(p_picker);
  if p_branch is null or p_date is null or p_category is null or p_category not in ('Medicine','General')
    or p_item is null or nullif(p_picker,'') is null or length(p_picker)>120
    or p_revision is null or p_request_id is null or p_qty is null or p_qty<=0
    or p_qty<>trunc(p_qty) or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) then
    raise sqlstate '22023' using message='Enter a valid positive total picked Qty.';
  end if;
  perform mobile_picking_private.assert_barcode(p_branch,p_date,p_item,p_barcode);
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array('amend_pick',p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_barcode,p_returned);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then raise sqlstate 'PT409' using message='Request ID already used.';end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines where branch=p_branch and movement_date=p_date
    and category=p_category and item_code=p_item for update;
  if v_line.id is null or v_line.revision<>p_revision or v_line.owner_id<>v_uid or v_line.picker_name<>p_picker then
    raise sqlstate 'PT409' using message='Picking changed. Scan the item again before editing.';
  end if;
  if v_line.status<>'confirmed' or v_line.qty<=0 or v_line.not_found then
    raise sqlstate 'PT409' using message='Only a prepared item that has not been uploaded can be edited.';
  end if;
  -- Keep order authority and barcode checks identical to the allocator.
  perform 1 from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date
    and m.item_code=p_item and m.movement_type='daily_order' for share;
  select sum(greatest(m.qty,0)) into v_expected from public.product_movement_history m
    where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order';
  select d.store_item_classifications into v_class from public.daily_order d
    where d.branch=p_branch and d.run_date=p_date and d.item_code=p_item limit 1;
  if v_class is null then
    select m.store_item_classifications into v_class from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order' limit 1;
  end if;
  if v_expected is distinct from v_line.expected_qty or p_qty>v_expected or
    (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>p_category then
    raise sqlstate 'PT409' using message='Order Qty or category changed. Reload before editing.';
  end if;
  if (select coalesce(sum(qty),0) from mobile_picking_private.allocations where line_id=v_line.id)<>v_line.qty then
    raise sqlstate 'PT409' using message='Reserved batches need Inventory review.';
  end if;
  v_before:=mobile_picking_private.line_json(v_line.id);
  v_delta:=p_qty-v_line.qty;
  if v_delta>0 then
    select s.report_date,s.source_hash into v_date,v_hash from mobile_picking_private.require_cycle_ledger() s;
    v_remaining:=mobile_picking_private.reuse_mobile_batches(v_line.id,p_item,v_delta);
    for v_pool in select * from mobile_picking_private.stock(p_item)
      where available_qty>0 order by expiry_date nulls last,batch_no loop
      exit when v_remaining<=0;
      v_take:=trunc(least(v_pool.available_qty,v_remaining));if v_take<=0 then continue;end if;
      insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
        values(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_take)
      on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then
      -- Raise after tentative inserts: the whole request rolls back on shortage.
      raise sqlstate 'PT409' using message='Not enough unreserved batch Qty for this total. The previous Qty is unchanged.';
    end if;
  elsif v_delta<0 then
    -- Reductions remain committed to this branch.
    v_remaining:=p_qty;
    for v_pool in select * from mobile_picking_private.allocations where line_id=v_line.id
      order by expiry_date nulls last,batch_no loop
      v_take:=trunc(least(v_pool.qty,v_remaining));
      perform mobile_picking_private.hold_mobile_batch(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_pool.qty-v_take);
      if v_take>0 then
        update mobile_picking_private.allocations set qty=v_take where line_id=v_line.id and batch_no=v_pool.batch_no;
      else
        delete from mobile_picking_private.allocations where line_id=v_line.id and batch_no=v_pool.batch_no;
      end if;
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then raise sqlstate 'PT409' using message='Whole BOX batch allocation needs refresh. The previous result is unchanged.';end if;
  end if;
  if v_delta<>0 or v_line.barcode_unreadable then
    update mobile_picking_private.lines set qty=p_qty,scanned_barcode=p_barcode,not_found=false,barcode_unreadable=false,revision=revision+1,updated_at=now(),
      report_date=coalesce(v_date,report_date),source_hash=coalesce(v_hash,source_hash) where id=v_line.id;
    insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
      values(v_line.id,v_uid,'amend_pick',v_before,mobile_picking_private.line_json(v_line.id),
        case when v_delta<0 then 'Difference retained for the same branch' else 'Additional Qty reserved atomically' end);
  end if;
  v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $function$;

CREATE OR REPLACE FUNCTION mobile_picking_private.prepare_unreadable(p_branch text, p_date date, p_category text, p_picker text, p_item text, p_qty numeric, p_revision bigint, p_request_id uuid, p_barcode text, p_returned boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=mobile_picking_private.assert_picker();v_line mobile_picking_private.lines;
  v_op mobile_picking_private.operations;v_payload jsonb;v_before jsonb;v_response jsonb;
  v_expected numeric;v_class text;v_delta numeric;v_remaining numeric;v_take numeric;
  v_date date;v_hash text;v_pool record;
begin
  p_picker:=btrim(p_picker);
  if p_branch is null or p_date is null or p_category is null or p_category not in ('Medicine','General')
    or p_item is null or nullif(p_picker,'') is null or length(p_picker)>120
    or p_revision is null or p_request_id is null or p_qty is null or p_qty<=0
    or p_qty<>trunc(p_qty) or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) then
    raise sqlstate '22023' using message='Enter a valid positive total picked Qty.';
  end if;
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array('barcode_unreadable_qty',p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_barcode,p_returned);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then raise sqlstate 'PT409' using message='Request ID already used.';end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines where branch=p_branch and movement_date=p_date
    and category=p_category and item_code=p_item for update;
  if v_line.id is null or v_line.revision<>p_revision or v_line.owner_id<>v_uid or v_line.picker_name<>p_picker then
    raise sqlstate 'PT409' using message='Picking changed. Scan the item again before editing.';
  end if;
  if v_line.status in ('submitted','reconciled') then
    perform public.store_pick_correct(v_line.id,v_line.revision,p_qty,'barcode_unreadable',false,gen_random_uuid(),
      'Prepared quantity recorded with unreadable barcode by '||p_picker);
    v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
    insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
    return v_response;
  end if;
  if v_line.status not in ('reserved','confirmed') then
    raise sqlstate 'PT409' using message='Only a prepared item that has not been uploaded can be edited.';
  end if;
  -- Keep order authority and barcode checks identical to the allocator.
  perform 1 from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date
    and m.item_code=p_item and m.movement_type='daily_order' for share;
  select sum(greatest(m.qty,0)) into v_expected from public.product_movement_history m
    where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order';
  select d.store_item_classifications into v_class from public.daily_order d
    where d.branch=p_branch and d.run_date=p_date and d.item_code=p_item limit 1;
  if v_class is null then
    select m.store_item_classifications into v_class from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order' limit 1;
  end if;
  if v_expected is distinct from v_line.expected_qty or p_qty>v_expected or
    (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>p_category then
    raise sqlstate 'PT409' using message='Order Qty or category changed. Reload before editing.';
  end if;
  if (select coalesce(sum(qty),0) from mobile_picking_private.allocations where line_id=v_line.id)<>v_line.qty then
    raise sqlstate 'PT409' using message='Reserved batches need Inventory review.';
  end if;
  v_before:=mobile_picking_private.line_json(v_line.id);
  v_delta:=p_qty-v_line.qty;
  if v_delta>0 then
    select s.report_date,s.source_hash into v_date,v_hash from mobile_picking_private.require_cycle_ledger() s;
    v_remaining:=mobile_picking_private.reuse_mobile_batches(v_line.id,p_item,v_delta);
    for v_pool in select * from mobile_picking_private.stock(p_item)
      where available_qty>0 order by expiry_date nulls last,batch_no loop
      exit when v_remaining<=0;
      v_take:=trunc(least(v_pool.available_qty,v_remaining));if v_take<=0 then continue;end if;
      insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
        values(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_take)
      on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then
      -- Raise after tentative inserts: the whole request rolls back on shortage.
      raise sqlstate 'PT409' using message='Not enough unreserved batch Qty for this total. The previous Qty is unchanged.';
    end if;
  elsif v_delta<0 then
    -- Reductions remain committed to this branch.
    v_remaining:=p_qty;
    for v_pool in select * from mobile_picking_private.allocations where line_id=v_line.id
      order by expiry_date nulls last,batch_no loop
      v_take:=trunc(least(v_pool.qty,v_remaining));
      perform mobile_picking_private.hold_mobile_batch(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_pool.qty-v_take);
      if v_take>0 then
        update mobile_picking_private.allocations set qty=v_take where line_id=v_line.id and batch_no=v_pool.batch_no;
      else
        delete from mobile_picking_private.allocations where line_id=v_line.id and batch_no=v_pool.batch_no;
      end if;
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then raise sqlstate 'PT409' using message='Whole BOX batch allocation needs refresh. The previous result is unchanged.';end if;
  end if;
  if v_delta<>0 or not v_line.barcode_unreadable or v_line.status<>'confirmed' then
    update mobile_picking_private.lines set qty=p_qty,scanned_barcode='',status='confirmed',not_found=false,barcode_unreadable=true,revision=revision+1,updated_at=now(),
      report_date=coalesce(v_date,report_date),source_hash=coalesce(v_hash,source_hash) where id=v_line.id;
    insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
      values(v_line.id,v_uid,'barcode_unreadable_qty',v_before,mobile_picking_private.line_json(v_line.id),
        'Prepared with unreadable barcode; quantity retained for Store review. '||case when v_delta<0 then 'Difference retained for the same branch' else 'Batch quantity reserved atomically' end);
  end if;
  v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $function$;

CREATE OR REPLACE FUNCTION mobile_picking_private.batch_action_base(p_action text, p_branch text, p_date date, p_category text, p_picker text, p_item text DEFAULT NULL::text, p_qty numeric DEFAULT NULL::numeric, p_revision bigint DEFAULT 0, p_request_id uuid DEFAULT NULL::uuid, p_barcode text DEFAULT NULL::text, p_returned boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '15s'
 SET lock_timeout TO '5s'
AS $function$
declare
  v_uid uuid := mobile_picking_private.assert_picker();
  v_line mobile_picking_private.lines; v_before jsonb; v_response jsonb;
  v_payload jsonb; v_op mobile_picking_private.operations;
  v_expected numeric; v_class text; v_date date; v_hash text;
  v_remaining numeric; v_take numeric; v_total numeric; v_pool record;
  v_sid uuid; v_result uuid; v_item_name text; v_movement bigint;
begin
  p_picker := btrim(p_picker);
  if p_picker is null or p_picker='' or length(p_picker)>120
     or p_branch is null or p_date is null or p_category is null or p_category not in ('Medicine','General') then
    raise sqlstate '22023' using message='Invalid picking workspace.';
  end if;
  if p_action='restore' then
    return jsonb_build_object('lines',coalesce((select jsonb_agg(mobile_picking_private.line_json(l.id))
      from mobile_picking_private.lines l where l.owner_id=v_uid and l.picker_name=p_picker
      and l.branch=p_branch and l.movement_date=p_date and l.category=p_category
      and l.status in ('reserved','confirmed','submitted','reconciled')),'[]'::jsonb));
  end if;
  if p_action is null or p_action not in ('view','reserve','resize','confirm','release','submit') or p_item is null then
    raise sqlstate '22023' using message='Invalid picking action.';
  end if;
  if p_action='view' then
    return mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  end if;
  if p_request_id is null or p_revision is null then raise sqlstate '22023' using message='Request ID and revision required.'; end if;
  -- SHARE permits concurrent pickers, but excludes the importer's DELETE/INSERT
  -- (ROW EXCLUSIVE). A complete snapshot is held stable through the allocation.
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload := jsonb_build_array(p_action,p_branch,p_date,p_category,p_picker,p_item,
    p_qty,p_revision,p_barcode,p_returned);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then
      raise sqlstate 'PT409' using message='Request ID already used for a different action.';
    end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines l where l.branch=p_branch
    and l.movement_date=p_date and l.category=p_category and l.item_code=p_item for update;
  if found then
    if v_line.revision<>p_revision then raise sqlstate 'PT409' using message='Picking changed. Refresh before continuing.'; end if;
    if v_line.status<>'released' and (v_line.owner_id<>v_uid or v_line.picker_name<>p_picker) then
      raise sqlstate 'PT409' using message='This order item is already held by another picker.';
    end if;
    v_before := mobile_picking_private.line_json(v_line.id);
  elsif p_revision<>0 or p_action<>'reserve' then
    raise sqlstate 'PT409' using message='Reservation not found. Refresh before continuing.';
  end if;
  if p_action in ('reserve','resize') then
    if v_line.status in ('confirmed','submitted','reconciled') then
      raise sqlstate 'PT409' using message='Return the picked stock and release it before changing batches.';
    end if;
    if p_qty is null or p_qty<=0 or p_qty<>trunc(p_qty) or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) then
      raise sqlstate '22023' using message='Qty must be a positive finite number.';
    end if;
    if p_action='resize' and (v_line.status is distinct from 'reserved' or p_qty>v_line.qty) then
      raise sqlstate '22023' using message='Only reduce an existing reservation. Release before increasing.';
    end if;
    -- Lock the authoritative order rows; client quantities and category are untrusted.
    perform 1 from public.product_movement_history m where m.branch=p_branch
      and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order' for share;
    select sum(greatest(m.qty,0)),min(m.item_name),min(m.id) into v_expected,v_item_name,v_movement
      from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date
      and m.item_code=p_item and m.movement_type='daily_order';
    select d.store_item_classifications into v_class from public.daily_order d
      where d.branch=p_branch and d.run_date=p_date and d.item_code=p_item limit 1;
    if v_class is null then
      select m.store_item_classifications into v_class from public.product_movement_history m where m.id=v_movement;
    end if;
    if coalesce(v_expected,0)<=0 or p_qty>v_expected or
      (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>p_category then
      raise sqlstate 'PT409' using message='Order Qty or category changed. Reload the order.';
    end if;
    if exists(select 1 from public.mobile_order_pick_results r where r.branch=p_branch
      and r.movement_date=p_date and r.item_code=p_item and r.picked_qty>0
      and not exists(select 1 from mobile_picking_private.lines l where l.result_id=r.id)) then
      raise sqlstate 'PT409' using message='An older app already uploaded this item. Inventory review is required.';
    end if;
    select s.report_date,s.source_hash into v_date,v_hash from mobile_picking_private.require_cycle_ledger() s;
    if v_line.id is null then
      insert into mobile_picking_private.lines(branch,movement_date,category,item_code,owner_id,
        picker_name,expected_qty,status) values(p_branch,p_date,p_category,p_item,v_uid,p_picker,v_expected,'reserved')
        returning * into v_line;
    end if;
    v_remaining := p_qty;
    if p_action='resize' then
      -- Keep the same physical batches, trimming from the last allocated batch.
      for v_pool in select * from mobile_picking_private.allocations where line_id=v_line.id
        order by expiry_date nulls last,batch_no loop
        v_take := trunc(least(v_pool.qty,v_remaining));
        perform mobile_picking_private.hold_mobile_batch(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_pool.qty-v_take);
        if v_take>0 then update mobile_picking_private.allocations set qty=v_take
          where line_id=v_line.id and batch_no=v_pool.batch_no;
        else delete from mobile_picking_private.allocations where line_id=v_line.id and batch_no=v_pool.batch_no; end if;
        v_remaining := v_remaining-v_take;
      end loop;
    else
      if v_line.status='reserved' and v_line.qty>0 then
        raise sqlstate 'PT409' using message='An existing reservation was found. Resume it or explicitly release it.';
      end if;
      delete from mobile_picking_private.allocations where line_id=v_line.id;
      v_remaining:=mobile_picking_private.reuse_mobile_batches(v_line.id,p_item,v_remaining);
      for v_pool in select * from mobile_picking_private.stock(p_item)
        where available_qty>0 order by expiry_date nulls last,batch_no loop
        exit when v_remaining<=0;
        v_take := trunc(least(v_pool.available_qty,v_remaining));
        insert into mobile_picking_private.allocations values(v_line.id,p_item,v_pool.batch_no,v_pool.expiry_date,v_take);
        v_remaining := v_remaining-v_take;
      end loop;
    end if;
    v_total := p_qty-v_remaining;
    if v_total<=0 then raise sqlstate 'PT409' using message='No unreserved batch Qty is available. Refresh to check again.'; end if;
    update mobile_picking_private.lines set qty=v_total,expected_qty=v_expected,status='reserved',
      owner_id=v_uid,picker_name=p_picker,revision=revision+1,report_date=v_date,source_hash=v_hash,updated_at=now()
      where id=v_line.id;
  elsif p_action='confirm' then
    if v_line.status<>'reserved' or v_line.qty<=0 then
      raise sqlstate 'PT409' using message='Reserve the batch Qty before confirmation.';
    end if;
    if nullif(btrim(p_barcode),'') is null then raise sqlstate '22023' using message='Scan the product before confirmation.'; end if;
    if (select coalesce(sum(greatest(m.qty,0)),0) from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item
      and m.movement_type='daily_order')<>v_line.expected_qty then
      raise sqlstate 'PT409' using message='Order changed. Inventory must review the reserved stock.';
    end if;
    -- Product matching is checked server-side as well as by the scanner UI.
    if mobile_picking_private.scan_key(p_barcode)<>mobile_picking_private.scan_key(p_item) and not exists(
      select 1 from public.item_report i
      cross join lateral jsonb_array_elements_text(case when jsonb_typeof(i.all_barcode)='array'
        then i.all_barcode else jsonb_build_array(i.all_barcode) end) b(barcode)
      where i.item_code=p_item and mobile_picking_private.scan_key(p_barcode)=mobile_picking_private.scan_key(b.barcode)
    ) and not exists(select 1 from public.daily_order d where d.branch=p_branch and d.run_date=p_date
      and d.item_code=p_item and mobile_picking_private.scan_key(d.barcode::text)=mobile_picking_private.scan_key(p_barcode)) then
      raise sqlstate '22023' using message='Scanned barcode does not match the product.';
    end if;
    update mobile_picking_private.lines set status='confirmed',scanned_barcode=p_barcode,
      revision=revision+1,updated_at=now() where id=v_line.id;
  elsif p_action='release' then
    if v_line.status not in ('reserved','confirmed') then
      raise sqlstate 'PT409' using message='Uploaded picks require Inventory transfer reconciliation.';
    end if;
    if p_returned is distinct from true then raise sqlstate '22023' using message='Confirm all stock was returned before releasing.'; end if;
    delete from mobile_picking_private.allocations where line_id=v_line.id;
    update mobile_picking_private.lines set status='released',qty=0,revision=revision+1,updated_at=now() where id=v_line.id;
  elsif p_action='submit' then
    if v_line.status='submitted' then return mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid); end if;
    if v_line.status<>'confirmed' then raise sqlstate 'PT409' using message='Confirm the batch pick before uploading.'; end if;
    if (select coalesce(sum(greatest(m.qty,0)),0) from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item
      and m.movement_type='daily_order')<>v_line.expected_qty then
      raise sqlstate 'PT409' using message='Order changed. Inventory must review the reserved stock.';
    end if;
    -- One session per workspace in the private lines; legacy tables remain report-compatible.
    perform pg_advisory_xact_lock(hashtextextended('mobile_pick_session:'||v_uid||':'||p_branch||':'||p_date||':'||p_picker||':'||p_category,0));
    select r.session_id into v_sid from mobile_picking_private.lines l
      join public.mobile_order_pick_results r on r.id=l.result_id join public.mobile_order_pick_sessions ps on ps.id=r.session_id and ps.picker_name=p_picker
      where l.owner_id=v_uid and l.branch=p_branch and l.movement_date=p_date
      and l.picker_name=p_picker and l.category=p_category limit 1;
    if v_sid is null then
      insert into public.mobile_order_pick_sessions(branch,movement_date,picker_name,category,status)
        values(p_branch,p_date,p_picker,p_category,'in_progress') returning id into v_sid;
    end if;
    select min(m.item_name),min(m.id) into v_item_name,v_movement from public.product_movement_history m
      where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order';
    insert into public.mobile_order_pick_results(session_id,branch,movement_date,category,picker_name,
      item_code,item_name,expected_qty,picked_qty,scanned_barcode,is_matched,product_movement_id,source_id,item_barcode,not_found,barcode_unreadable)
      values(v_sid,p_branch,p_date,p_category,coalesce(v_line.prepared_by,p_picker),p_item,coalesce(v_item_name,p_item),
      v_line.expected_qty,v_line.qty,v_line.scanned_barcode,not (v_line.not_found or v_line.barcode_unreadable),v_movement,
      (select m.source_id::text from public.product_movement_history m where m.id=v_movement),
      (select d.barcode::text from public.daily_order d where d.branch=p_branch
        and d.run_date=p_date and d.item_code=p_item limit 1),v_line.not_found,v_line.barcode_unreadable) returning id into v_result;
    update mobile_picking_private.lines set status=case when qty=0 and (not_found or barcode_unreadable) then 'reconciled' else 'submitted' end,result_id=v_result,
      revision=revision+1,updated_at=now() where id=v_line.id;
    -- Upload does NOT free the stock: the ERP report may still contain it.
  end if;
  v_response := mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state)
    values(v_line.id,v_uid,p_action,v_before,mobile_picking_private.line_json(v_line.id));
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $function$;

CREATE OR REPLACE FUNCTION mobile_picking_private.scan_action(p_action text, p_branch text, p_date date, p_category text, p_picker text, p_item text, p_qty numeric, p_revision bigint, p_request_id uuid, p_barcode text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=mobile_picking_private.assert_picker(); v_line mobile_picking_private.lines;
  v_op mobile_picking_private.operations; v_payload jsonb; v_response jsonb; v_qty numeric;
begin
  p_picker:=btrim(p_picker);
  if p_action not in ('scan_reserve','confirm_pick') or p_branch is null or p_date is null
    or p_category is null or p_category not in ('Medicine','General') or p_item is null
    or nullif(p_picker,'') is null or length(p_picker)>120 or p_request_id is null or p_revision is null then
    raise sqlstate '22023' using message='Invalid scan request.';
  end if;
  perform mobile_picking_private.assert_barcode(p_branch,p_date,p_item,p_barcode);
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0));
  v_payload:=jsonb_build_array(p_action,p_branch,p_date,p_category,p_picker,p_item,p_qty,p_revision,p_barcode);
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>v_uid or v_op.payload<>v_payload then raise sqlstate 'PT409' using message='Request ID already used.'; end if;
    return v_op.response;
  end if;
  select * into v_line from mobile_picking_private.lines where branch=p_branch and movement_date=p_date
    and category=p_category and item_code=p_item for update;
  if found and v_line.status<>'released' and (v_line.owner_id<>v_uid or v_line.picker_name<>p_picker) then
    raise sqlstate 'PT409' using message='This order item is already held by another picker.';
  end if;
  if p_action='scan_reserve' then
    if v_line.status='confirmed' and v_line.qty=0 and (v_line.not_found or v_line.barcode_unreadable) then
      perform mobile_picking_private.batch_action_base('release',p_branch,p_date,p_category,p_picker,
        p_item,null,v_line.revision,gen_random_uuid(),null,true);
      select * into v_line from mobile_picking_private.lines where id=v_line.id;
    end if;
    if v_line.id is null or v_line.status='released' then
      select sum(greatest(qty,0)) into v_qty from public.product_movement_history
        where branch=p_branch and movement_date=p_date and item_code=p_item and movement_type='daily_order';
      v_response:=mobile_picking_private.batch_action_base('reserve',p_branch,p_date,p_category,p_picker,
        p_item,v_qty,coalesce(v_line.revision,0),gen_random_uuid(),null,false);
    else
      v_response:=mobile_picking_private.item_view(p_branch,p_date,p_category,p_picker,p_item,v_uid);
    end if;
  else
    if v_line.id is null or v_line.revision<>p_revision or v_line.status<>'reserved' then
      raise sqlstate 'PT409' using message='Reservation changed. Scan the item again to refresh.';
    end if;
    if p_qty is null or p_qty<=0 or p_qty>v_line.qty or p_qty<>trunc(p_qty) or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) then
      raise sqlstate '22023' using message='Enter a positive Qty up to the reserved Qty.';
    end if;
    if p_qty<v_line.qty then
      v_response:=mobile_picking_private.batch_action_base('resize',p_branch,p_date,p_category,p_picker,
        p_item,p_qty,v_line.revision,gen_random_uuid(),null,false);
      select * into v_line from mobile_picking_private.lines where id=v_line.id;
    end if;
    v_response:=mobile_picking_private.batch_action_base('confirm',p_branch,p_date,p_category,p_picker,
      p_item,null,v_line.revision,gen_random_uuid(),p_barcode,false);
  end if;
  insert into mobile_picking_private.operations values(p_request_id,v_uid,v_payload,v_response,now());
  return v_response;
end $function$;

CREATE OR REPLACE FUNCTION public.store_pick_correct(p_line uuid, p_revision bigint, p_qty numeric, p_outcome text, p_returned boolean, p_request_id uuid, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '20s'
 SET lock_timeout TO '5s'
AS $function$
declare uid uuid:=mobile_picking_private.assert_picker();v mobile_picking_private.lines;v_before jsonb;v_payload jsonb;v_op mobile_picking_private.operations;
  v_actor text;v_expected numeric;v_class text;v_delta numeric;v_remaining numeric;v_take numeric;pool record;v_date date;v_hash text;v_response jsonb;
begin
  if p_line is null or p_revision is null or p_request_id is null or p_qty is null or p_qty<0 or p_qty<>trunc(p_qty) or p_qty in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)
    or p_outcome is null or p_outcome not in ('prepared','not_found','barcode_unreadable') or (p_qty=0 and p_outcome='prepared') or (p_qty>0 and p_outcome='not_found') or length(coalesce(p_note,''))>500 then
    raise sqlstate '22023' using message='Enter a valid total Qty and outcome.';
  end if;
  select * into v from mobile_picking_private.lines where id=p_line;
  if not found then raise sqlstate 'PT409' using message='This uploaded item is unavailable.';end if;
  -- Same category/claim fencing and SKU lock order as mobile handoff/allocation.
  perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||v.movement_date||':'||v.branch||':'||v.category,0));
  perform 1 from mobile_picking_private.category_claims where branch=v.branch and movement_date=v.movement_date and category=v.category for share;
  lock table public.stk_ledger_batch in share mode;
  perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||v.item_code,0));
  v_payload:=jsonb_build_array('store_correct',p_line,p_revision,p_qty,p_outcome,p_returned,coalesce(p_note,''));
  select * into v_op from mobile_picking_private.operations where request_id=p_request_id;
  if found then
    if v_op.owner_id<>uid or v_op.payload<>v_payload then raise sqlstate 'PT409' using message='Request ID already used.';end if;
    return v_op.response;
  end if;
  if not mobile_picking_private.reservation_cycle_active(v.movement_date) then
  raise sqlstate 'PT409' using message='This work cycle ended. Historical results cannot reserve current stock.';end if;
 select * into v from mobile_picking_private.lines where id=p_line for update;
  if v.revision<>p_revision or v.result_id is null or not(v.status='submitted' or (v.status='reconciled' and v.qty=0 and (v.not_found or v.barcode_unreadable))) then
    raise sqlstate 'PT409' using message='This item changed or its Transfer was settled. Refresh before editing.';
  end if;
  if not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.branch_name=v.branch and s.run_date=v.movement_date and s.status='submitted' and b.is_active is true) then
    raise sqlstate '42501' using message='This submitted branch order is unavailable.';
  end if;
  perform 1 from public.product_movement_history m where m.branch=v.branch and m.movement_date=v.movement_date
    and m.item_code=v.item_code and m.movement_type='daily_order' for share;
  select sum(greatest(m.qty,0)),min(m.store_item_classifications) into v_expected,v_class from public.product_movement_history m
    where m.branch=v.branch and m.movement_date=v.movement_date and m.item_code=v.item_code and m.movement_type='daily_order';
  select coalesce((select nullif(btrim(d.store_item_classifications),'') from public.daily_order d
    where d.branch=v.branch and d.run_date=v.movement_date and d.item_code=v.item_code),v_class) into v_class;
  if v_expected is distinct from v.expected_qty or p_qty>v_expected or
    (case when lower(coalesce(v_class,'')) like '%general%' then 'General' else 'Medicine' end)<>v.category then
    raise sqlstate 'PT409' using message='Order Qty or section changed. Reload before editing.';
  end if;
  if (select coalesce(sum(qty),0) from mobile_picking_private.allocations where line_id=v.id)<>v.qty then
    raise sqlstate 'PT409' using message='Reserved batches need Inventory review.';
  end if;
  perform 1 from public.mobile_order_pick_results r where r.id=v.result_id and r.branch=v.branch and r.movement_date=v.movement_date
    and r.category=v.category and r.item_code=v.item_code and r.expected_qty=v.expected_qty and r.picked_qty=v.qty for update;
  if not found then raise sqlstate 'PT409' using message='The uploaded result changed. Reload before editing.';end if;
  v_before:=to_jsonb(v)||jsonb_build_object('batches',(select jsonb_agg(to_jsonb(a)) from mobile_picking_private.allocations a where line_id=v.id),
      'retained_batches',(select jsonb_agg(to_jsonb(h)) from mobile_picking_private.store_retained_allocations h where h.line_id=v.id));
  v_delta:=p_qty-v.qty;
  if v_delta>0 then
    select s.report_date,s.source_hash into v_date,v_hash from mobile_picking_private.require_cycle_ledger() s;
    v_remaining:=v_delta;
    -- Reuse only this line's active retained budgets, under the original SKU lock.
    for pool in select * from mobile_picking_private.store_retained_allocations h
      where h.line_id=v.id and h.item_code=v.item_code
        and mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
        and (h.expiry_date is null or h.expiry_date>=(now() at time zone 'Asia/Dubai')::date)
      order by h.expiry_date nulls last,h.batch_no,h.held_cycle for update loop
      exit when v_remaining<=0;
      v_take:=trunc(least(pool.qty,v_remaining));if v_take<=0 then continue;end if;
      insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
        values(v.id,v.item_code,pool.batch_no,pool.expiry_date,v_take)
        on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
      if pool.qty=v_take then
        delete from mobile_picking_private.store_retained_allocations
          where line_id=v.id and batch_no=pool.batch_no and held_cycle=pool.held_cycle;
      else
        update mobile_picking_private.store_retained_allocations set qty=qty-v_take,updated_at=clock_timestamp()
          where line_id=v.id and batch_no=pool.batch_no and held_cycle=pool.held_cycle;
      end if;
      v_remaining:=v_remaining-v_take;
    end loop;
    for pool in select * from mobile_picking_private.stock(v.item_code) where available_qty>0 order by expiry_date nulls last,batch_no loop
      exit when v_remaining<=0;v_take:=trunc(least(pool.available_qty,v_remaining));if v_take<=0 then continue;end if;
      insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty) values(v.id,v.item_code,pool.batch_no,pool.expiry_date,v_take)
        on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
      v_remaining:=v_remaining-v_take;
    end loop;
    
    if v_remaining>0 then
      for pool in with buckets as(
        select coalesce(btrim(s.batch_no),'')batch_no,s.expiry_date,sum(s.actual_qty)qty,
          sum(sum(s.actual_qty))over(partition by coalesce(btrim(s.batch_no),''))signed_qty
        from public.stk_ledger_batch s where s.report_date=v_date and s.company='APG'
          and s.report_branch_id=68 and s.branch_name='STORE'and s.item_code=v.item_code
        group by coalesce(btrim(s.batch_no),''),s.expiry_date
      )select distinct on(batch_no)batch_no,expiry_date,trunc(least(qty,signed_qty))qty from buckets
        where qty>=1 and signed_qty>=1 and(expiry_date is null or expiry_date>=(now()at time zone 'Asia/Dubai')::date)
        order by batch_no,expiry_date nulls last loop
       exit when v_remaining<=0;
       select trunc(greatest(0,pool.qty-coalesce(sum(a.qty),0)))into v_take
        from mobile_picking_private.allocations a where a.line_id=v.id and a.batch_no=pool.batch_no;
       v_take:=least(v_take,v_remaining);if v_take<=0 then continue;end if;
       insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
        values(v.id,v.item_code,pool.batch_no,pool.expiry_date,v_take)
        on conflict(line_id,batch_no)do update set qty=allocations.qty+excluded.qty;
       v_remaining:=v_remaining-v_take;
      end loop;
    end if;
    if v_remaining>0 then raise sqlstate 'PT409' using message='No positive batch stock is available in the latest report. The previous result is unchanged.';end if;

  elsif v_delta<0 then
    -- Keep p_returned in frozen receipts, but all new Store reductions retain their difference.
    v_remaining:=p_qty;
    for pool in select * from mobile_picking_private.allocations where line_id=v.id order by expiry_date nulls last,batch_no loop
      v_take:=trunc(least(pool.qty,v_remaining));
      if pool.qty>v_take then
        insert into mobile_picking_private.store_retained_allocations(line_id,item_code,batch_no,expiry_date,held_cycle,qty)
          values(v.id,v.item_code,pool.batch_no,pool.expiry_date,
            ((now() at time zone 'Asia/Dubai')+interval '3 hours')::date,pool.qty-v_take)
          on conflict(line_id,batch_no,held_cycle) do update
            set qty=store_retained_allocations.qty+excluded.qty,updated_at=clock_timestamp();
      end if;
      if v_take>0 then update mobile_picking_private.allocations set qty=v_take where line_id=v.id and batch_no=pool.batch_no;
      else delete from mobile_picking_private.allocations where line_id=v.id and batch_no=pool.batch_no;end if;
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then raise sqlstate 'PT409' using message='Whole BOX batch allocation needs refresh. The previous result is unchanged.';end if;
  end if;
  select coalesce(nullif(btrim(user_name),''),'Store team') into v_actor from public.app_users where user_id=uid;
  update mobile_picking_private.lines set qty=p_qty,not_found=p_outcome='not_found',barcode_unreadable=p_outcome='barcode_unreadable',
    status=case when p_qty>0 then 'submitted' else 'reconciled' end,revision=revision+1,updated_at=clock_timestamp(),
    store_corrected_by=v_actor,store_corrected_at=clock_timestamp(),report_date=coalesce(v_date,report_date),source_hash=coalesce(v_hash,source_hash)
    where id=v.id returning * into v;
  update public.mobile_order_pick_results set picked_qty=p_qty,not_found=v.not_found,barcode_unreadable=v.barcode_unreadable,is_matched=false where id=v.result_id;
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
    values(v.id,uid,'store_correct',v_before,to_jsonb(v)||jsonb_build_object('batches',(select jsonb_agg(to_jsonb(a)) from mobile_picking_private.allocations a where line_id=v.id),
      'retained_batches',(select jsonb_agg(to_jsonb(h)) from mobile_picking_private.store_retained_allocations h where h.line_id=v.id)),
      v_actor||': '||coalesce(p_note,'')||case when v_delta<0 then
      ' [Difference retained for this branch until a verified later work cycle]' else '' end);
  perform mobile_picking_private.refresh_completion(v.branch,v.movement_date,'');
  perform mobile_picking_private.refresh_monitor(v.branch,v.movement_date);
  v_response:=jsonb_build_object('line_id',v.id,'revision',v.revision,'qty',v.qty,'corrected_by',v_actor,
    'batches',coalesce((select jsonb_agg(jsonb_build_object('batch_no',a.batch_no,'qty',a.qty) order by a.expiry_date nulls last,a.batch_no)
    from mobile_picking_private.allocations a where line_id=v.id),'[]'::jsonb));
  v_response:=v_response||jsonb_build_object('retained_qty',
    (select coalesce(sum(h.qty),0) from mobile_picking_private.store_retained_allocations h
      where h.line_id=v.id and mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)));
  insert into mobile_picking_private.operations values(p_request_id,uid,v_payload,v_response,now());
  return v_response;
end $function$;

CREATE OR REPLACE FUNCTION mobile_picking_private.reserve_background_item(p_branch text, p_date date, p_category text, p_item text, p_expected numeric, p_report date, p_hash text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare l mobile_picking_private.lines;pool record;remaining numeric;before_qty numeric;previous_write text:=current_setting('mobile_picking.offline_write',true);
begin
 if not pg_try_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||p_item,0)) then raise lock_not_available using message='SKU busy';end if;
 -- Optimistic source reads: never hold branch source-row locks during allocation.
 if (select sum(greatest(m.qty,0)) from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order') is distinct from p_expected then return false;end if;
 if (select case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),(select min(m.store_item_classifications) from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.item_code=p_item and m.movement_type='daily_order'),'')) like '%general%' then 'General' else 'Medicine' end from (select 1) seed left join public.daily_order d on d.branch=p_branch and d.run_date=p_date and d.item_code=p_item) is distinct from p_category then return false;end if;
 -- Caller already holds category -> ledger SHARE. Match the allocator's SKU lock.

 if exists(select 1 from mobile_picking_private.lines x where x.branch=p_branch and x.movement_date=p_date and x.item_code=p_item and x.category<>p_category and x.status<>'released') then return false;end if;
 select * into l from mobile_picking_private.lines where branch=p_branch and movement_date=p_date and category=p_category and item_code=p_item for update;
 if l.id is not null then
  if l.expected_qty<>p_expected or l.status='released' then return false;end if;
  -- Physical/claimed/confirmed/uploaded reservations are immutable to this worker.
  if l.status<>'reserved' or not l.offline_prefetched then return true;end if;
  if l.expected_qty<>p_expected or l.qty<>(select coalesce(sum(a.qty),0) from mobile_picking_private.allocations a where a.line_id=l.id) then return false;end if;
 else
  -- Respect existing legacy uploads rather than manufacturing another reservation.
  if exists(select 1 from public.mobile_order_pick_results r where r.branch=p_branch and r.movement_date=p_date and r.item_code=p_item and r.picked_qty>0) then return false;end if;
  insert into mobile_picking_private.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty,offline_prefetched,report_date,source_hash)
  values(p_branch,p_date,p_category,p_item,'00000000-0000-0000-0000-000000000000','Order reservation',p_expected,'reserved',0,true,p_report,p_hash) returning * into l;
 end if;
 before_qty:=l.qty;remaining:=trunc(p_expected)-l.qty;
 for pool in select * from mobile_picking_private.stock(p_item) where available_qty>0 order by expiry_date nulls last,batch_no loop
  exit when remaining<=0;
  insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty) values(l.id,p_item,pool.batch_no,pool.expiry_date,trunc(least(pool.available_qty,remaining)))
  on conflict(line_id,batch_no) do update set qty=allocations.qty+excluded.qty;
  remaining:=remaining-trunc(least(pool.available_qty,remaining));
 end loop;
 perform set_config('mobile_picking.offline_write','allowed',true);
 update mobile_picking_private.lines set qty=trunc(p_expected)-remaining,report_date=p_report,source_hash=p_hash,
 revision=revision+case when before_qty<>trunc(p_expected)-remaining and l.owner_id='00000000-0000-0000-0000-000000000000' then 1 else 0 end,updated_at=case when before_qty<>trunc(p_expected)-remaining then clock_timestamp() else updated_at end where id=l.id;
 perform set_config('mobile_picking.offline_write',coalesce(previous_write,''),true);
 if before_qty<>trunc(p_expected)-remaining then
  insert into mobile_picking_private.events(line_id,actor_id,action,after_state,note) values(l.id,'00000000-0000-0000-0000-000000000000','background_reservation',mobile_picking_private.line_json(l.id),'Verified ledger: background FEFO allocation; no physical scan');
 end if;
 return true;
end $function$;

create or replace function mobile_picking_private.reuse_mobile_batches(p_line uuid,p_item text,p_qty numeric)
returns numeric language plpgsql set search_path='' as $$
declare pool record;h record;remaining numeric:=p_qty;take_qty numeric;consume numeric;part numeric;
begin
 for pool in select x.batch_no,min(x.expiry_date)expiry_date,trunc(sum(x.qty))qty
  from mobile_picking_private.store_retained_allocations x where x.line_id=p_line and x.item_code=p_item
   and mobile_picking_private.retained_for_line(x.line_id,x.held_cycle)
   and(x.expiry_date is null or x.expiry_date>=(now()at time zone 'Asia/Dubai')::date)
  group by x.batch_no having sum(x.qty)>=1 order by min(x.expiry_date)nulls last,x.batch_no loop
  exit when remaining<=0;take_qty:=trunc(least(pool.qty,remaining));if take_qty<=0 then continue;end if;
  consume:=take_qty;
  for h in select *from mobile_picking_private.store_retained_allocations x where x.line_id=p_line and x.item_code=p_item
   and x.batch_no=pool.batch_no and mobile_picking_private.retained_for_line(x.line_id,x.held_cycle)
   and(x.expiry_date is null or x.expiry_date>=(now()at time zone 'Asia/Dubai')::date)
   order by x.expiry_date nulls last,x.held_cycle for update loop
   exit when consume<=0;part:=least(h.qty,consume);
   if part=h.qty then delete from mobile_picking_private.store_retained_allocations where line_id=p_line and batch_no=h.batch_no and held_cycle=h.held_cycle;
   else update mobile_picking_private.store_retained_allocations set qty=qty-part,updated_at=clock_timestamp()
    where line_id=p_line and batch_no=h.batch_no and held_cycle=h.held_cycle;end if;
   consume:=consume-part;
  end loop;
  if consume<>0 then raise sqlstate 'PT409'using message='Retained batch changed. Refresh and retry.';end if;
  insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)
   values(p_line,p_item,pool.batch_no,pool.expiry_date,take_qty)
   on conflict(line_id,batch_no)do update set qty=allocations.qty+excluded.qty;
  remaining:=remaining-take_qty;
 end loop;return remaining;
end $$;

-- Companion plans preserve old single-batch proposal/history and frozen receipts.
-- Multiple real batch capacities may supply one whole-box request.
create table mobile_picking_private.whole_shared_batches(
 line_id uuid not null references mobile_picking_private.lines(id),claim_id uuid not null,
 batch_no text not null,expiry_date date,report_date date not null,source_hash text not null,
 qty numeric not null check(qty>=1 and qty=trunc(qty)),
 used_qty numeric not null default 0 check(used_qty>=0 and used_qty<=qty and used_qty=trunc(used_qty)),
 created_at timestamptz not null default clock_timestamp(),primary key(line_id,claim_id,batch_no)
);
alter table mobile_picking_private.whole_shared_batches enable row level security;
revoke all on mobile_picking_private.whole_shared_batches from public,anon,authenticated;

create function mobile_picking_private.whole_line_budget(p_line uuid)
returns numeric language sql stable set search_path='' as $$
 select coalesce(sum(trunc(qty)),0)from(
  select batch_no,sum(qty)qty from(
   select batch_no,qty from mobile_picking_private.allocations where line_id=p_line
   union all select h.batch_no,h.qty from mobile_picking_private.store_retained_allocations h
    where h.line_id=p_line and mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
     and(h.expiry_date is null or h.expiry_date>=(now()at time zone 'Asia/Dubai')::date)
  )x group by batch_no
 )p
$$;

create or replace function mobile_picking_private.plan_shared_preparation(p_branch text,p_date date,p_category text,p_claim uuid)
returns void language plpgsql set search_path='' as $$
declare pub record;
begin
 select *into pub from mobile_picking_private.require_cycle_ledger();
 insert into mobile_picking_private.whole_shared_batches(line_id,claim_id,batch_no,expiry_date,report_date,source_hash,qty)
 with pools as materialized(
  select s.item_code,coalesce(btrim(s.batch_no),'')batch_no,s.expiry_date,sum(s.actual_qty)qty,
   sum(sum(s.actual_qty))over(partition by s.item_code,coalesce(btrim(s.batch_no),''))signed_qty
  from public.stk_ledger_batch s where s.company='APG'and s.report_branch_id=68 and s.branch_name='STORE'
   and s.report_date=pub.report_date and exists(select 1 from mobile_picking_private.lines l
    where l.branch=p_branch and l.movement_date=p_date and l.category=p_category and l.item_code=s.item_code)
  group by s.item_code,coalesce(btrim(s.batch_no),''),s.expiry_date
 ),chosen as(select distinct on(item_code,batch_no)item_code,batch_no,expiry_date,trunc(least(qty,signed_qty))capacity
  from pools where qty>=1 and signed_qty>=1 and(expiry_date is null or expiry_date>=(now()at time zone 'Asia/Dubai')::date)
  order by item_code,batch_no,expiry_date nulls last
 ),own as(select line_id,batch_no,sum(qty)qty from(
  select a.line_id,a.batch_no,a.qty from mobile_picking_private.allocations a
  union all select h.line_id,h.batch_no,h.qty from mobile_picking_private.store_retained_allocations h
   where mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)
    and(h.expiry_date is null or h.expiry_date>=(now()at time zone 'Asia/Dubai')::date)
 )x group by line_id,batch_no),candidates as(
  select l.id,p.*,trunc(greatest(0,p.capacity-coalesce(o.qty,0)))available,
   greatest(0,trunc(l.expected_qty)-mobile_picking_private.whole_line_budget(l.id))needed
  from mobile_picking_private.lines l join chosen p on p.item_code=l.item_code
   left join own o on o.line_id=l.id and o.batch_no=p.batch_no
  where l.branch=p_branch and l.movement_date=p_date and l.category=p_category
   and l.status in('reserved','confirmed','submitted','reconciled')and not(l.status='reconciled'and l.qty>0)
   and not exists(select 1 from mobile_picking_private.whole_shared_batches w where w.line_id=l.id and w.claim_id=p_claim)
 ),ordered as(select *,coalesce(sum(available)over(partition by id order by expiry_date nulls last,batch_no rows between unbounded preceding and 1 preceding),0)prior from candidates)
 select id,p_claim,batch_no,expiry_date,pub.report_date,pub.source_hash,least(available,needed-prior)
 from ordered where available>=1 and needed>prior on conflict do nothing;
end $$;

create or replace function mobile_picking_private.shared_preparation_remaining(p_line uuid,p_claim uuid)
returns numeric language sql stable set search_path='' as $$
 select coalesce(sum(qty-used_qty),0)from mobile_picking_private.whole_shared_batches where line_id=p_line and claim_id=p_claim
$$;

create or replace function mobile_picking_private.use_shared_preparation(p_line uuid,p_claim uuid,p_amount numeric)
returns void language plpgsql set search_path='' as $$
declare l mobile_picking_private.lines;s record;needed numeric;take_qty numeric;before_state jsonb;
begin
 select *into l from mobile_picking_private.lines where id=p_line;
 perform pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:'||l.item_code,0));
 select *into l from mobile_picking_private.lines where id=p_line for update;
 if p_amount<>trunc(p_amount)then raise sqlstate '22023'using message='Enter whole BOX units only.';end if;
 -- Only untouched planning tails are normalized; physical saved work remains evidence.
 if l.status='reserved'and l.handled_at is null and exists(select 1 from mobile_picking_private.allocations where line_id=p_line and qty<>trunc(qty))then
  before_state:=mobile_picking_private.line_json(l.id);
  delete from mobile_picking_private.allocations where line_id=p_line and qty<1;
  update mobile_picking_private.allocations set qty=trunc(qty)where line_id=p_line and qty<>trunc(qty);
  update mobile_picking_private.lines set qty=(select coalesce(sum(qty),0)from mobile_picking_private.allocations where line_id=p_line)where id=p_line returning *into l;
  insert into mobile_picking_private.events(line_id,actor_id,action,before_state,after_state,note)
   values(l.id,auth.uid(),'whole_box_plan',before_state,mobile_picking_private.line_json(l.id),'Untouched planning fractions removed; physical saved results unchanged.');
 end if;
 needed:=greatest(0,p_amount-mobile_picking_private.whole_line_budget(p_line));
 if needed>mobile_picking_private.shared_preparation_remaining(p_line,p_claim)or p_amount>l.expected_qty then
  raise sqlstate '22023'using message='Not enough whole BOX capacity. Refresh the section and check this product.';end if;
 if l.status='reserved'then
  perform mobile_picking_private.reuse_mobile_batches(l.id,l.item_code,greatest(0,p_amount-l.qty));
 end if;
 for s in select *from mobile_picking_private.whole_shared_batches where line_id=p_line and claim_id=p_claim and qty>used_qty order by expiry_date nulls last,batch_no for update loop
  exit when needed<=0;take_qty:=least(needed,s.qty-s.used_qty);
  if l.status='reserved'then
   insert into mobile_picking_private.allocations(line_id,item_code,batch_no,expiry_date,qty)values(l.id,l.item_code,s.batch_no,s.expiry_date,take_qty)
    on conflict(line_id,batch_no)do update set qty=allocations.qty+excluded.qty;
  else perform mobile_picking_private.hold_mobile_batch(l.id,l.item_code,s.batch_no,s.expiry_date,take_qty);end if;
  update mobile_picking_private.whole_shared_batches set used_qty=used_qty+take_qty where line_id=p_line and claim_id=p_claim and batch_no=s.batch_no;
  insert into mobile_picking_private.events(line_id,actor_id,action,after_state,note)
   values(l.id,auth.uid(),'shared_preparation_used',jsonb_build_object('additional_qty',take_qty,'batch_no',s.batch_no,'report_date',s.report_date,'source_hash',s.source_hash),'Whole-box nonexclusive preparation; final export revalidates real stock.');
  needed:=needed-take_qty;
 end loop;
 if l.status='reserved'then update mobile_picking_private.lines set qty=(select coalesce(sum(qty),0)from mobile_picking_private.allocations where line_id=p_line)where id=p_line;end if;
end $$;

create or replace function mobile_picking_private.offline_update_payload(p_branch text,p_date date,p_category text)
returns jsonb language sql stable set search_path='' as $$
 with lines as(select *from mobile_picking_private.lines where branch=p_branch and movement_date=p_date and category=p_category),own as(
  select a.line_id,a.batch_no,a.expiry_date,a.qty from mobile_picking_private.allocations a join lines l on l.id=a.line_id
  union all select h.line_id,h.batch_no,h.expiry_date,h.qty from mobile_picking_private.store_retained_allocations h join lines l on l.id=h.line_id
   where mobile_picking_private.retained_for_line(h.line_id,h.held_cycle)and(h.expiry_date is null or h.expiry_date>=(now()at time zone 'Asia/Dubai')::date)
 ),commitments as(select line_id,batch_no,min(expiry_date)expiry_date,trunc(sum(qty))qty from own group by line_id,batch_no
  union all select s.line_id,s.batch_no,s.expiry_date,s.qty-s.used_qty from mobile_picking_private.whole_shared_batches s join lines l on l.id=s.line_id
   join mobile_picking_private.category_claims c on c.claim_id=s.claim_id where c.active and c.offline_pinned and s.qty>s.used_qty
 ),grouped as(select line_id,batch_no,min(expiry_date)expiry_date,sum(qty)qty from commitments group by line_id,batch_no having sum(qty)>=1),
 ordered as(select a.*,l.expected_qty,coalesce(sum(a.qty)over(partition by a.line_id order by a.expiry_date nulls last,a.batch_no rows between unbounded preceding and 1 preceding),0)prior
  from grouped a join lines l on l.id=a.line_id),batches as(select *,least(qty,greatest(0,trunc(expected_qty)-prior))take from ordered),
 budgets as(select l.item_code,coalesce(sum(a.take),0)qty,coalesce(jsonb_agg(jsonb_build_object('batch_no',a.batch_no,'qty',a.take)order by a.expiry_date nulls last,a.batch_no)filter(where a.take>0),'[]')allocations
  from lines l left join batches a on a.line_id=l.id group by l.item_code)
 select jsonb_build_object('batch_unit','whole_box_v1','lines',coalesce((select jsonb_agg(case when l.status='reserved'then
  mobile_picking_private.line_json(l.id)||jsonb_build_object('qty',(select b.qty from budgets b where b.item_code=l.item_code),'allocations',(select b.allocations from budgets b where b.item_code=l.item_code))
  else mobile_picking_private.line_json(l.id)end order by l.item_code)from lines l),'[]'),
  'budgets',coalesce((select jsonb_object_agg(item_code,jsonb_build_object('qty',qty,'allocations',allocations))from budgets),'{}'))
$$;

revoke all on function mobile_picking_private.whole_line_budget(uuid)from public,anon,authenticated;

-- Preserve exact receipt replay before validation; legacy clients cannot persist decimal picks.
do $patch$declare d text;old text;begin
 d:=pg_get_functiondef('public.mobile_pick_offline(text,text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure);
 old:='amount>least(l.expected_qty,greatest(l.qty,mobile_picking_private.mobile_line_budget(l.id))+mobile_picking_private.shared_preparation_remaining(l.id,p_claim_id))';
 if position(old in d)=0 then raise exception 'Offline limit source changed';end if;
 d:=replace(d,old,'amount<>trunc(amount)or amount>least(l.expected_qty,greatest(trunc(l.qty),mobile_picking_private.whole_line_budget(l.id))+mobile_picking_private.shared_preparation_remaining(l.id,p_claim_id))');
 old:='  for row in select x from jsonb_array_elements(p_rows)x order by x->>''item_code'' loop';
 if position(old in d)=0 then raise exception 'Offline materialization source changed';end if;
 d:=replace(d,old,'   perform mobile_picking_private.plan_shared_preparation(p_branch,p_date,p_category,p_claim_id);'||E'
'||old);
 execute d;
end $patch$;
