set local lock_timeout='5s';
set local statement_timeout='30s';

create function public.store_pick_issues_report(p_date date)
returns jsonb language plpgsql stable security definer set search_path=''
set statement_timeout='20s' as $$
declare base jsonb; rows jsonb;
begin
 -- Reuse the existing Store/Inventory authorization and displayed-cycle scope.
 base:=public.store_pick_monitor(p_date);
 with candidates as materialized (
  select l.* from mobile_picking_private.lines l
  where l.movement_date=p_date and l.status in('submitted','reconciled')
   and l.result_id is not null and (l.not_found or l.barcode_unreadable or l.qty<l.expected_qty)
   and exists(select 1 from jsonb_array_elements(base->'branches')b where b->>'branch'=l.branch)
 ), orders as (
  select m.branch,m.item_code,sum(greatest(m.qty,0)) expected_qty
  from public.product_movement_history m where m.movement_date=p_date
   and m.movement_type='daily_order'
   and exists(select 1 from candidates l where l.branch=m.branch and l.item_code=m.item_code)
  group by m.branch,m.item_code having sum(greatest(m.qty,0))>0
 )
 select coalesce(jsonb_agg(jsonb_build_object(
  'branch',l.branch,'category',l.category,'item_code',l.item_code,
  'description',coalesce(nullif(r.item_name,''),l.item_code),
  'expected_qty',o.expected_qty,'qty',l.qty,
  'prepared_by',coalesce(nullif(l.prepared_by,''),r.picker_name,''),
  'source_changed',l.expected_qty is distinct from o.expected_qty,
  'issue',case when l.not_found then 'Not found' when l.barcode_unreadable
    then 'Barcode unreadable' else 'Partially prepared'end
 )order by l.branch,l.category,l.item_code),'[]'::jsonb)into rows
 from candidates l join orders o on o.branch=l.branch and o.item_code=l.item_code
 join public.mobile_order_pick_results r on r.id=l.result_id
  and r.branch=l.branch and r.movement_date=l.movement_date
  and r.category=l.category and r.item_code=l.item_code;
 return jsonb_build_object('movement_date',p_date,'server_time',base->'server_time','rows',rows);
end $$;
revoke all on function public.store_pick_issues_report(date)from public,anon;
grant execute on function public.store_pick_issues_report(date)to authenticated;
notify pgrst,'reload schema';
