-- Dates must belong to actual positive stock. Distinct expiry buckets may not
-- be added together and emitted as if they all belonged to the earliest date.
do $repair$ declare sig text;d text;old text;begin
 d:=pg_get_functiondef('mobile_picking_private.stock(text)'::regprocedure);
 old:='min(s.expiry_date)';
 if position(old in d)=0 then raise exception 'Unexpected stock expiry reader';end if;
 execute replace(d,old,'min(s.expiry_date) filter(where s.actual_qty>0)');
 foreach sig in array array['mobile_picking_private.export_stock(uuid,text,date)',
  'mobile_picking_private.export_stock_unclamped(uuid,text,date)']loop
  d:=pg_get_functiondef(sig::regprocedure);
  old:='min(s.expiry_date) expiry_date';
  if position(old in d)=0 then raise exception 'Unexpected export expiry reader: %',sig;end if;
  d:=replace(d,old,'s.expiry_date');
  old:='group by coalesce(btrim(s.batch_no),'''')';
  if position(old in d)=0 then raise exception 'Unexpected batch grouping: %',sig;end if;
  d:=replace(d,old,old||',s.expiry_date');
  old:='sum(s.actual_qty) qty';
  if position(old in d)=0 then raise exception 'Unexpected quantity grouping: %',sig;end if;
  d:=replace(d,old,'sum(s.actual_qty) qty,sum(sum(s.actual_qty))over(partition by coalesce(btrim(s.batch_no),'''')) total_qty');
  d:=replace(d,'p.qty-coalesce(h.qty,0)','least(p.qty,p.total_qty)-coalesce(h.qty,0)');
  old:='select p.batch_no,p.expiry_date,';
  if position(old in d)=0 then raise exception 'Unexpected batch output: %',sig;end if;
  d:=replace(d,old,'select distinct on(p.batch_no) p.batch_no,p.expiry_date,');
  old:='where p.expiry_date is null or p.expiry_date>=(now()at time zone ''Asia/Dubai'')::date';
  if position(old in d)=0 then raise exception 'Unexpected expiry validity: %',sig;end if;
  execute replace(d,old,'where p.qty>0 and ('||substr(old,7)||')'||$order$
 order by p.batch_no,
  (least(p.qty,p.total_qty)-coalesce(h.qty,0)>=coalesce((select l.qty from mobile_picking_private.lines l where l.id=p_line),0))desc,
  case when least(p.qty,p.total_qty)-coalesce(h.qty,0)>=coalesce((select l.qty from mobile_picking_private.lines l where l.id=p_line),0)then p.expiry_date end nulls last,
  least(p.qty,p.total_qty)-coalesce(h.qty,0)desc,p.expiry_date nulls last$order$);
 end loop;
 d:=pg_get_functiondef('mobile_picking_private.reclaim_export_batch(uuid,text,text,numeric,date,bigint[])'::regprocedure);
 old:='group by s.item_code having sum(s.actual_qty)>0 and(min(s.expiry_date)is null or min(s.expiry_date)>=(now()at time zone ''Asia/Dubai'')::date)';
 if position(old in d)=0 then raise exception 'Unexpected reclaim expiry validity';end if;
 execute replace(d,old,'group by s.item_code,s.expiry_date having sum(s.actual_qty)>0 and(s.expiry_date is null or s.expiry_date>=(now()at time zone ''Asia/Dubai'')::date)');
end $repair$;
notify pgrst,'reload schema';
