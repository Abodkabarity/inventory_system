-- A submitted zero / Not found can retain unused stock for a later correction.
-- Reclaim only the shortfall of an approved export, inside its transaction.
set local lock_timeout = '3s';

create function mobile_picking_private.release_not_found_for_export(
  recipient mobile_picking_private.lines, report_day date, shortage numeric,
  locked_categories bigint[]
) returns boolean
language plpgsql set search_path = '' as $$
declare
  donor record;
  current_batch text;
  to_release numeric;
  take_qty numeric;
  changed boolean := false;
begin
  if shortage <= 0 or coalesce(cardinality(locked_categories), 0) = 0 then
    return false;
  end if;

  -- The caller already owns the ledger, SKU and eligible category locks.
  -- Check the final uploaded result again after acquiring those locks.
  for donor in
    with eligible as materialized (
      select h.*, l.branch, l.category
        from mobile_picking_private.store_retained_allocations h
        join mobile_picking_private.lines l on l.id = h.line_id and l.item_code = h.item_code
        join public.mobile_order_pick_results r on r.id = l.result_id
          and r.branch = l.branch and r.movement_date = l.movement_date
          and r.category = l.category and r.item_code = l.item_code
        join public.mobile_pick_category_status cs on cs.branch = l.branch
          and cs.movement_date = l.movement_date and cs.category = l.category
       where h.item_code = recipient.item_code and h.held_cycle = recipient.movement_date
         and l.movement_date = recipient.movement_date and l.branch <> recipient.branch
         and hashtextextended('mobile-category:' || l.movement_date || ':' ||
                              l.branch || ':' || l.category, 0) = any(locked_categories)
         and l.status = 'reconciled' and l.qty = 0 and l.not_found and not l.barcode_unreadable
         and r.picked_qty = 0 and r.not_found and not r.barcode_unreadable
         and cs.is_completed and l.store_corrected_at is null
         and mobile_picking_private.retained_for_line(h.line_id, h.held_cycle)
         and not exists (select 1 from mobile_picking_private.category_claims c
                          where c.branch = l.branch and c.movement_date = l.movement_date
                            and c.category = l.category and (c.active or c.offline_pinned))
         and not exists (select 1 from mobile_picking_private.verifications v
                          where v.branch = l.branch and v.movement_date = l.movement_date
                            and v.category = l.category and (v.phase = 'working' or exists (
                              select 1 from jsonb_array_elements(v.counts) x
                               where x->>'item_code' = l.item_code and (x->>'qty')::numeric > 0)))
         and not exists (select 1 from mobile_picking_private.allocations a where a.line_id = l.id)
         and not exists (select 1 from mobile_picking_private.export_batch_plans p where p.line_id = l.id)
         and not exists (select 1 from mobile_picking_private.export_batch_holds e where e.line_id = l.id)
       order by h.batch_no, h.line_id
       for update of h
    )
    select d.*, floor(s.available_qty) as balance,
           sum(trunc(d.qty)) over (partition by d.batch_no) as releasable
      from eligible d
      join mobile_picking_private.export_stock_unclamped(
        recipient.id, recipient.item_code, report_day
      ) s on s.batch_no = d.batch_no
     where d.qty >= 1
     order by greatest(0, -floor(s.available_qty)), s.expiry_date nulls last,
              d.batch_no, d.branch, d.line_id
  loop
    if current_batch is distinct from donor.batch_no then
      exit when shortage <= 0;
      current_batch := donor.batch_no;
      -- A negative starting balance must be covered before a whole BOX is usable.
      -- Never release a hold from a batch that cannot supply even one box.
      to_release := least(donor.releasable, shortage - least(0, donor.balance));
      if to_release + least(0, donor.balance) <= 0 then
        to_release := 0;
      else
        shortage := shortage - (to_release + least(0, donor.balance));
      end if;
    end if;
    continue when to_release <= 0;
    take_qty := least(to_release, trunc(donor.qty));
    if take_qty = donor.qty then
      delete from mobile_picking_private.store_retained_allocations
       where line_id = donor.line_id and batch_no = donor.batch_no and held_cycle = donor.held_cycle;
    else
      update mobile_picking_private.store_retained_allocations
         set qty = qty - take_qty, updated_at = clock_timestamp()
       where line_id = donor.line_id and batch_no = donor.batch_no and held_cycle = donor.held_cycle;
    end if;
    insert into mobile_picking_private.events(line_id, actor_id, action, before_state, after_state, note)
    values (donor.line_id, auth.uid(), 'export_not_found_release',
      jsonb_build_object('retained_qty', donor.qty, 'batch_no', donor.batch_no,
                         'expiry_date', donor.expiry_date, 'held_cycle', donor.held_cycle),
      jsonb_build_object('retained_qty', donor.qty - take_qty, 'released_qty', take_qty,
                         'recipient_line', recipient.id, 'recipient_branch', recipient.branch,
                         'report_date', report_day),
      format('Released %s BOX of %s, batch %s, from %s (Not found) for %s / %s.',
             take_qty, recipient.item_code, donor.batch_no, donor.branch, recipient.branch, recipient.category));
    to_release := to_release - take_qty;
    changed := true;
  end loop;
  return changed;
end
$$;
revoke all on function mobile_picking_private.release_not_found_for_export(
  mobile_picking_private.lines, date, numeric, bigint[]
) from public, anon, authenticated, service_role;

-- Extend the existing lock pass and stock lookup. Preserve the approval,
-- historical export, FEFO, whole BOX, replay and transaction failure paths.
do $migration$
declare
  body text := replace(pg_get_functiondef('public.store_pick_transfer_export(text,date,text)'::regprocedure), E'\r\n', E'\n');
  donor_filter text := 'and mobile_picking_private.export_donor_unstarted(z) order by z.branch,z.category loop';
  lookup text := 'into free,expiries from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date) s;';
begin
  if position(donor_filter in body) = 0 or position(lookup in body) = 0
     or position('release_not_found_for_export' in body) > 0 then
    raise exception 'Unexpected transfer export definition';
  end if;
  body := replace(body, donor_filter, $filter$and (
     mobile_picking_private.export_donor_unstarted(z)
     or (z.status='reconciled' and z.qty=0 and z.not_found and not z.barcode_unreadable
         and exists(select 1 from mobile_picking_private.store_retained_allocations h
                     where h.line_id=z.id and h.held_cycle=p_date))
   ) order by z.branch,z.category loop$filter$);
  body := replace(body, lookup, $stock$, coalesce(sum(s.available_qty),0)
   into free,expiries,available from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date) s;
  if available < l.qty then
    if mobile_picking_private.release_not_found_for_export(l, pub.report_date, l.qty - available, donor_keys) then
      select coalesce(jsonb_object_agg(s.batch_no,s.available_qty),'{}'),
             coalesce(jsonb_object_agg(s.batch_no,s.expiry_date),'{}')
        into free,expiries from mobile_picking_private.export_stock(l.id,l.item_code,pub.report_date) s;
    end if;
  end if;$stock$);
  execute body;
end
$migration$;
