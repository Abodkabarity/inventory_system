-- Reclaim must account for the negative balance hidden by the display clamp.
-- Example: actual 10, other automatic holds 18, requested 1 => release 9, not 1.
do $repair$ declare d text;old text;begin
 d:=pg_get_functiondef('mobile_picking_private.export_stock(uuid,text,date)'::regprocedure);
 old:='greatest(0,p.qty-coalesce(h.qty,0))';
 if position(old in d)=0 then raise exception 'Unexpected export stock clamp';end if;
 d:=replace(d,'mobile_picking_private.export_stock(','mobile_picking_private.export_stock_unclamped(');
 execute replace(d,old,'p.qty-coalesce(h.qty,0)');
 d:=pg_get_functiondef('mobile_picking_private.reclaim_export_batch(uuid,text,text,numeric,date,bigint[])'::regprocedure);
 old:='mobile_picking_private.export_stock(p_recipient,p_item,p_report)';
 if position(old in d)=0 then raise exception 'Unexpected reclaim stock read';end if;
 execute replace(d,old,'mobile_picking_private.export_stock_unclamped(p_recipient,p_item,p_report)');
end $repair$;
revoke all on function mobile_picking_private.export_stock_unclamped(uuid,text,date) from public,anon,authenticated;
notify pgrst,'reload schema';
