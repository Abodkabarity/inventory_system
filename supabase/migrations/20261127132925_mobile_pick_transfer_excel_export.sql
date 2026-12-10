-- Read-only ERP template export. One stable snapshot; no stock/claim changes.
create function public.mobile_pick_transfer_export(p_branch text,p_date date,p_category text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare required_count integer;invalid_count integer;v_rows jsonb;
begin
  perform mobile_picking_private.assert_picker();
  if p_branch is null or p_date is null or p_category is null or p_category not in ('Medicine','General') then
    raise sqlstate '22023' using message='Select a branch, date and section.';
  end if;
  if not exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name
    where s.branch_name=p_branch and s.run_date=p_date and s.status='submitted' and b.is_active is true) then
    raise sqlstate '42501' using message='This submitted branch order is unavailable.';
  end if;
  with orders as (
    select m.item_code,sum(greatest(m.qty,0)) expected_qty,min(m.item_name) item_name,min(m.store_item_classifications) classification
    from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order'
    group by m.item_code having sum(greatest(m.qty,0))>0
  ), scoped as (
    select o.*,coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,'') sort_class,
      coalesce(d.category,'') sort_category,coalesce(d.supplier,'') sort_supplier,
      coalesce(nullif(btrim(d.item_name),''),o.item_name,o.item_code) description
    from orders o left join public.daily_order d on d.branch=p_branch and d.run_date=p_date and d.item_code=o.item_code
    where case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,'')) like '%general%'
      then 'General' else 'Medicine' end=p_category
  ), checked as (
    select o.*,l.id line_id,l.qty,
      coalesce(l.status in ('submitted','reconciled') and l.expected_qty=o.expected_qty
        and r.id is not null and r.branch=p_branch and r.movement_date=p_date and r.category=p_category
        and r.item_code=o.item_code and r.picked_qty=l.qty and r.expected_qty=o.expected_qty
        and l.qty>=0 and l.qty<=o.expected_qty
        and (select coalesce(sum(a.qty),0) from mobile_picking_private.allocations a where a.line_id=l.id)=l.qty,false) valid
    from scoped o left join mobile_picking_private.lines l on l.branch=p_branch and l.movement_date=p_date
      and l.category=p_category and l.item_code=o.item_code
    left join public.mobile_order_pick_results r on r.id=l.result_id
  ) select (select count(*) from checked),(select count(*) from checked where not valid),
    coalesce((select jsonb_agg(jsonb_build_object('item_code',c.item_code,'quantity',c.qty,'description',c.description,
      'batch_no',a.batch_no,'expiry_date',a.expiry_date,'batch_qty',a.qty)
      order by lower(btrim(case when p_category='General' then c.sort_category else c.sort_class end)),
        lower(btrim(c.sort_supplier)),lower(btrim(c.description)),c.item_code,a.expiry_date nulls last,a.batch_no)
      from checked c join mobile_picking_private.allocations a on a.line_id=c.line_id where c.valid and c.qty>0),'[]'::jsonb)
    into required_count,invalid_count,v_rows;
  if required_count=0 or invalid_count>0 then
    raise sqlstate 'PT409' using message='Finish and upload every item in this section before exporting. The order may have changed.';
  end if;
  return jsonb_build_object('branch',p_branch,'movement_date',p_date,'category',p_category,'rows',v_rows);
end $$;
revoke all on function public.mobile_pick_transfer_export(text,date,text) from public,anon;
grant execute on function public.mobile_pick_transfer_export(text,date,text) to authenticated;
