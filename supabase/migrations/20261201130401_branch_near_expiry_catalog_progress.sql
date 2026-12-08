-- Read-only metadata for a real catalogue-loading percentage. Existing scanner
-- RPC signatures, source data, write paths and mobile clients stay unchanged.
create function branch_near_expiry_private.catalog_info()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare eligible_count bigint;
begin
  if auth.uid() is null or coalesce(stock_take_private.current_user_role(), '')
      not in ('branch','store','inventory','zone_manager') then
    raise insufficient_privilege using message = 'An active Inventory Stock Take account is required';
  end if;
  select count(*) into eligible_count from public.item_report_apg r
    where lower(btrim(coalesce(r.status, ''))) = 'active'
      and lower(btrim(coalesce(r.is_block, ''))) = 'unchecked';
  return jsonb_build_object('total', eligible_count,
    'revision', stock_take_private.stock_take_catalog_revision());
end;
$function$;
revoke all on function branch_near_expiry_private.catalog_info() from public, anon;
grant execute on function branch_near_expiry_private.catalog_info() to authenticated;

create function public.branch_near_expiry_catalog_info()
returns jsonb language sql stable security invoker set search_path = ''
as $function$ select branch_near_expiry_private.catalog_info(); $function$;
revoke all on function public.branch_near_expiry_catalog_info() from public, anon;
grant execute on function public.branch_near_expiry_catalog_info() to authenticated;
