-- Share only product shortage quantities with existing Overview readers.
-- Existing full Refill APIs, refresh permissions and scoped stock readers are unchanged.
create function public.get_stock_overview_shortages(
 p_generation uuid default null,p_after text default '',p_limit integer default 4000,p_scope text default null)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='30s' as $fn$
declare actor_role text; ctx jsonb; header jsonb; v_scope_key text; scope_version text;
 published_version text; scope_token text := 'all'; zone_only boolean := false;
 g upp_tibah_refill_private.generations; result_rows jsonb; total_rows integer;
begin
 select lower(btrim(u.role::text)) into actor_role from public.app_users u
  where u.user_id=auth.uid() and u.is_active is true;
 if auth.uid() is null or actor_role is null or actor_role not in ('inventory','view','category','zone_manager') then
  raise exception 'Active Overview access required' using errcode='42501';
 end if;
 if actor_role='zone_manager' and not stock_management_private.is_main_zone_stock_reader() then
  ctx := zone_overview_private.scope_for(auth.uid());
  if ctx is null then raise exception 'Assigned zone access required' using errcode='42501'; end if;
  -- Reuse the authoritative readiness, assignments and published-version guard.
  header := zone_overview_private.read('header');
  v_scope_key := ctx->>'key';
  scope_version := header#>>'{meta,catalog_cache_version}';
  if scope_version is null then raise exception 'Reload zone Overview' using errcode='PT409'; end if;
  select v.version into published_version from zone_overview_private.published_generations v where v.scope_key=v_scope_key;
  scope_token := 'zone:'||v_scope_key||':'||scope_version;
  zone_only := true;
 end if;
 if p_scope is not null and p_scope is distinct from scope_token then
  raise exception 'Your Overview scope changed. Reload Overview.' using errcode='PT409';
 end if;
 if p_limit is null or p_limit not between 1 and 4000 or p_after is null then
  raise exception 'Invalid shortage page' using errcode='22023';
 end if;
 if p_generation is null then
  if p_after<>'' or p_scope is not null then raise exception 'Invalid first shortage page' using errcode='22023'; end if;
  select * into g from jsonb_populate_record(null::upp_tibah_refill_private.generations,upp_tibah_refill_private.prepare(false));
 else
  select * into g from upp_tibah_refill_private.generations where id=p_generation and ready;
  if not found then raise exception 'Shortage results expired. Reload Overview.' using errcode='PT409'; end if;
 end if;
 with visible as materialized (
  select r.item_code,r.payload->'shortage_qty' shortage_qty from upp_tibah_refill_private.rows r
  where r.generation=g.id and (
   not zone_only or
   (published_version is not null and exists (
    select 1 from zone_overview_private.generation_items i where i.scope_key=v_scope_key
     and i.version=published_version and i.item_code=r.item_code)) or
   (published_version is null and exists (
    select 1 from zone_overview_private.items i where i.scope_key=v_scope_key and i.item_code=r.item_code))
  )
 ), page as (
  select * from visible where item_code>p_after order by item_code limit p_limit
 )
 select (select count(*) from visible),
  (select coalesce(jsonb_agg(jsonb_build_object('item_code',item_code,'shortage_qty',shortage_qty) order by item_code),'[]'::jsonb) from page)
 into total_rows,result_rows;
 return jsonb_build_object('generation',g.id,'as_of',g.as_of,'scope',scope_token,'total',total_rows,'rows',result_rows);
end $fn$;
revoke all on function public.get_stock_overview_shortages(uuid,text,integer,text) from public,anon,authenticated,service_role;
grant execute on function public.get_stock_overview_shortages(uuid,text,integer,text) to authenticated;
notify pgrst,'reload schema';
