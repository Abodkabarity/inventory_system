-- Preserve existing result report metadata when uploads move behind the RPC.
-- Only the two INSERT field lists/values are extended; allocation logic is unchanged.
do $migration$
declare v_definition text; v_updated text;
begin
  select pg_get_functiondef('public.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)'::regprocedure)
    into v_definition;
  v_updated := replace(v_definition,
    'scanned_barcode,is_matched,product_movement_id)',
    'scanned_barcode,is_matched,product_movement_id,source_id,item_barcode)');
  v_updated := replace(v_updated,
    'v_line.expected_qty,v_line.qty,v_line.scanned_barcode,true,v_movement)',
    $replace$v_line.expected_qty,v_line.qty,v_line.scanned_barcode,true,v_movement,
      (select m.source_id::text from public.product_movement_history m where m.id=v_movement),
      (select d.barcode::text from public.daily_order d where d.branch=p_branch
        and d.run_date=p_date and d.item_code=p_item limit 1))$replace$);
  if v_updated=v_definition or position('product_movement_id,source_id,item_barcode)' in v_updated)=0
    or position('select m.source_id::text' in v_updated)=0 then
    raise exception 'Unexpected picking RPC definition; metadata patch refused';
  end if;
  execute v_updated;
end $migration$;
