set local lock_timeout='5s';
set local statement_timeout='30s';
create function mobile_picking_private.exclude_transfer_products(p_export jsonb,p_excluded text[])
returns jsonb language plpgsql immutable set search_path='' as $$
declare selected jsonb;
begin
 if p_excluded is null or cardinality(p_excluded)=0 or cardinality(p_excluded)>1000
  or exists(select 1 from unnest(p_excluded)x where x is null or btrim(x)='')
  or exists(select 1 from unnest(p_excluded)x where not exists(
   select 1 from jsonb_array_elements(p_export->'rows')r where r->>'item_code'=x)) then
  raise sqlstate 'PT409' using message='The products changed. Close this message and export again.';
 end if;
 select coalesce(jsonb_agg(r order by n),'[]') into selected
  from jsonb_array_elements(p_export->'rows')with ordinality x(r,n)
  where not(r->>'item_code'=any(p_excluded));
 if jsonb_array_length(selected)=0 then
  raise sqlstate 'PT409' using message='No products remain to export after excluding these products.';
 end if;
 return p_export||jsonb_build_object('rows',selected,'excluded_products',to_jsonb(p_excluded));
end $$;
revoke all on function mobile_picking_private.exclude_transfer_products(jsonb,text[])
 from public,anon,authenticated,service_role;

-- Reuse the installed planner and all role/source/review/whole BOX/stock gates.
-- Excluded lines keep their preparation, counts, allocations and saved plans.
do $migration$
declare d text;old text;
begin
 d:=pg_get_functiondef('public.store_pick_transfer_export(text,date,text)'::regprocedure);
 old:='public.store_pick_transfer_export(p_branch text, p_date date, p_category text)';
 if position(old in d)=0 or position('exact_erp_export_batches' in d)=0 then
  raise exception 'Unexpected export planner';
 end if;
 d:=replace(d,old,'public.store_pick_transfer_export_excluding(p_branch text, p_date date, p_category text, p_excluded text[])');
 old:='base:=mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);';
 if (length(d)-length(replace(d,old,'')))/length(old)<>3 then
  raise exception 'Expected three authoritative export reads';
 end if;
 d:=replace(d,old,'base:=mobile_picking_private.exclude_transfer_products(mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category),p_excluded);');
 d:=replace(d,'return mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category);',
  'return mobile_picking_private.exclude_transfer_products(mobile_picking_private.export_before_batch_refresh(p_branch,p_date,p_category),p_excluded);');
 execute d;
end $migration$;
revoke all on function public.store_pick_transfer_export_excluding(text,date,text,text[])
 from public,anon,authenticated,service_role;
grant execute on function public.store_pick_transfer_export_excluding(text,date,text,text[])
 to authenticated;
notify pgrst,'reload schema';
