-- Finish acknowledges ERP upload. A newer verified report includes that upload.
set local lock_timeout='5s';
set local statement_timeout='30s';

create function mobile_picking_private.erp_finished_line(p_line uuid)
returns boolean language sql stable set search_path='' as $$
 select exists(
  select 1 from mobile_picking_private.lines l
  join mobile_picking_private.branch_finishes f
   on f.branch=l.branch and f.movement_date=l.movement_date
  join mobile_picking_private.ledger_publication p on p.singleton
  where l.id=p_line and l.updated_at<=f.finished_at
   and not exists(select 1 from mobile_picking_private.lines changed
     where changed.branch=f.branch and changed.movement_date=f.movement_date
      and changed.updated_at>f.finished_at)
   and not exists(select 1 from mobile_picking_private.verifications v
     where v.branch=f.branch and v.movement_date=f.movement_date
      and (v.phase<>'completed' or v.completed_at>f.finished_at or v.approved_at>f.finished_at))
   and p.row_count>0 and p.published_at>=p.imported_at
   and coalesce((select (r.response->>'file_time')::timestamptz
      from mobile_picking_private.ledger_api_receipts r
      where r.response->>'source_sha256'=p.source_hash
       and r.response->>'committed'='true' and r.response?'file_time'
      order by r.created_at limit 1),p.imported_at)>f.finished_at
   and p.imported_at<=now())
$$;
revoke all on function mobile_picking_private.erp_finished_line(uuid)
 from public,anon,authenticated,service_role;

do $migration$
declare name text; d text; old text;
begin
 foreach name in array array['stock(text)','export_stock(uuid,text,date)',
                            'export_stock_unclamped(uuid,text,date)'] loop
  d:=pg_get_functiondef(('mobile_picking_private.'||name)::regprocedure);
  old:='where a.item_code=p_item';
  if position(old in d)=0 or position('where h.item_code=p_item and l.status' in d)=0
     and position('where h.item_code=p_item and h.line_id<>p_line' in d)=0 then
   raise exception 'Unexpected stock reader %',name;
  end if;
  d:=replace(d,old,'where not mobile_picking_private.erp_finished_line(a.line_id) and a.item_code=p_item');
  d:=replace(d,'where h.item_code=p_item and l.status',
   'where not mobile_picking_private.erp_finished_line(h.line_id) and h.item_code=p_item and l.status');
  d:=replace(d,'where h.item_code=p_item and h.line_id<>p_line',
   'where not mobile_picking_private.erp_finished_line(h.line_id) and h.item_code=p_item and h.line_id<>p_line');
  execute d;
 end loop;
 d:=pg_get_functiondef('mobile_picking_private.retained_for_line(uuid,date)'::regprocedure);
 old:='select mobile_picking_private.reservation_cycle_active(p_cycle)';
 if position(old in d)=0 then raise exception 'Unexpected retained guard';end if;
 execute replace(d,old,old||' and not mobile_picking_private.erp_finished_line(p_line)');

 -- Keep all role/review/source gates. A finished file uses its saved final
 -- batch rows without executing the stock planner or creating another hold.
 d:=pg_get_functiondef('public.store_pick_transfer_export(text,date,text)'::regprocedure);
 old:='base:=mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);';
 if position(old in d)=0 then raise exception 'Unexpected transfer export';end if;
 d:=overlay(d placing old||$body$
 if exists(select 1 from mobile_picking_private.branch_finishes f
    cross join lateral jsonb_array_elements(
      mobile_picking_private.monitor_before_branch_finish(p_date)->'branches') b
    where f.branch=p_branch and f.movement_date=p_date and b->>'branch'=p_branch
     and f.source_hash=mobile_picking_private.branch_finish_hash(b)) then
   select coalesce(jsonb_agg(x.row order by o.position,x.position),'[]'::jsonb)
    into all_rows
    from (
      select r->>'item_code' code,min(ordinality) position,jsonb_agg(r order by ordinality) original
      from jsonb_array_elements(base->'rows')with ordinality b(r,ordinality)
      group by r->>'item_code'
    ) o
    join mobile_picking_private.lines z on z.branch=p_branch and z.movement_date=p_date
     and z.category=any(categories) and z.item_code=o.code
    left join mobile_picking_private.export_batch_plans ep on ep.line_id=z.id
    cross join lateral jsonb_array_elements(coalesce(ep.rows,o.original))
       with ordinality x(row,position);
   return base||jsonb_build_object('rows',all_rows);
 end if;
 $body$ from position(old in d) for length(old));
 execute d;
end $migration$;

notify pgrst,'reload schema';
