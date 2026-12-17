-- Keep normalized reservation keys, but restore the exact ERP identifier only
-- in the returned workbook rows. Spaces inside or outside a batch are data.
set local lock_timeout='5s';
set local statement_timeout='30s';
create function mobile_picking_private.exact_erp_export_batches(p_result jsonb,p_date date)
returns jsonb language plpgsql stable set search_path='' as $$
declare row jsonb;result jsonb:='[]';variants integer;original text;report date;
begin
 if p_date<>((now()at time zone 'Asia/Dubai')+interval '3 hours')::date then
  return p_result;
 end if;
 select report_date into report from mobile_picking_private.ledger_publication where singleton;
 for row in select value from jsonb_array_elements(p_result->'rows') loop
  select count(distinct coalesce(s.batch_no,'')),min(coalesce(s.batch_no,''))
   into variants,original from public.stk_ledger_batch s
   where s.company='APG'and s.report_branch_id=68 and s.branch_name='STORE'
    and s.report_date=report and s.item_code=row->>'item_code'
    and coalesce(btrim(s.batch_no),'')=coalesce(btrim(row->>'batch_no'),'')
    and s.expiry_date is not distinct from (row->>'expiry_date')::date
    and s.actual_qty>0;
  if variants>1 then
   raise sqlstate 'PT409' using message=format(
    'Item %s has different ERP batch names that differ only by outer spaces. Check the exact batch before exporting.',
    row->>'item_code');
  end if;
  -- A finished historical download may refer to a batch no longer in stock.
  -- Preserve that saved identifier when there is no current source match.
  if variants=1 then row:=jsonb_set(row,'{batch_no}',to_jsonb(original));end if;
  result:=result||jsonb_build_array(row);
 end loop;
 return jsonb_set(p_result,'{rows}',result);
end $$;
revoke all on function mobile_picking_private.exact_erp_export_batches(jsonb,date)
 from public,anon,authenticated,service_role;
do $migration$
declare d text;old text;
begin
 d:=pg_get_functiondef('public.store_pick_transfer_export(text,date,text)'::regprocedure);
 old:='result:=base||jsonb_build_object(''rows'',all_rows);';
 if position(old in d)=0 or position('return base||jsonb_build_object(''rows'',all_rows);'in d)=0 then
  raise exception 'Unexpected final export response';
 end if;
 d:=replace(d,old,'result:=mobile_picking_private.exact_erp_export_batches(base||jsonb_build_object(''rows'',all_rows),p_date);');
 d:=replace(d,'return base||jsonb_build_object(''rows'',all_rows);',
  'return mobile_picking_private.exact_erp_export_batches(base||jsonb_build_object(''rows'',all_rows),p_date);');
 execute d;
end $migration$;
notify pgrst,'reload schema';
