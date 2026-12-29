-- Keep the public unblocked snapshot for Online, MRN CD and supply jobs.
-- The Overview-only extension shares the same rebuild, clock and cache revision.
set local lock_timeout = '4s';

create table stock_management_private.blocked_catalog_snapshot (
  like public.stock_catalog_snapshot including defaults including constraints including indexes,
  constraint only_blocked check (lower(btrim(payload->>'is_block')) is not distinct from 'checked')
);
alter table stock_management_private.blocked_catalog_snapshot enable row level security;
revoke all on stock_management_private.blocked_catalog_snapshot from public, anon, authenticated, service_role;
grant select on stock_management_private.blocked_catalog_snapshot to authenticated, service_role;
create policy overview_read on stock_management_private.blocked_catalog_snapshot
  for select to authenticated using (
    (select public.item_tracker_my_role()) = 'inventory'
    or (select stock_management_private.is_view_user())
  );

create view stock_management_private.overview_catalog with (security_invoker = true) as
  select * from public.stock_catalog_snapshot
  union all
  select * from stock_management_private.blocked_catalog_snapshot;
revoke all on stock_management_private.overview_catalog from public, anon, authenticated, service_role;
grant select on stock_management_private.overview_catalog to authenticated, service_role;

-- Expand eligibility only after the existing latest-import and tie resolution.
-- Split the computed rows within one statement. An empty normal snapshot
-- still triggers the original rollback guard.
do $migration$
declare
  definition text;
  columns_sql constant text := '(item_code,item_name,category,supplier,total_stock,days_on_hand,sales_2026,demand_surge,payload)';
  target record;
  original constant text := 'public.stock_catalog_snapshot';
  combined constant text := 'stock_management_private.overview_catalog';
begin
  definition := pg_get_functiondef('stock_management_private.refresh_catalog()'::regprocedure);
  if md5(definition) <> '555fe7a5367ade27d7f0a1c786bc5ec6' then
    raise exception 'Review stock catalog builder before applying this migration';
  end if;
  definition := replace(definition,
    'insert into public.stock_catalog_snapshot' || columns_sql,
    'delete from stock_management_private.blocked_catalog_snapshot;');
  definition := replace(definition,
    $old$from latest_catalog i
    where lower(btrim(i.status))='active'
      and lower(btrim(i.is_block))='unchecked'$old$,
    $new$from latest_catalog i
    where lower(btrim(i.status))='active'
      and lower(btrim(i.is_block)) in ('unchecked','checked')$new$);
  definition := replace(definition,
    '  select item_code,item_name,category,supplier,total_stock,days_on_hand,coalesce(',
    ', overview_rows' || columns_sql || E' as materialized (\n  select item_code,item_name,category,supplier,total_stock,days_on_hand,coalesce(');
  definition := replace(definition,
    'left join current_branch_sales cm using(item_code);',
    'left join current_branch_sales cm using(item_code)
  ), blocked as (
    insert into stock_management_private.blocked_catalog_snapshot' || columns_sql || $split$
    select * from overview_rows where lower(btrim(payload->>'is_block'))='checked'
  )
  insert into public.stock_catalog_snapshot$split$ || columns_sql || $split$
  select * from overview_rows where lower(btrim(payload->>'is_block'))='unchecked';$split$);
  if position('delete from stock_management_private.blocked_catalog_snapshot' in definition)=0
      or position('in (''unchecked'',''checked'')' in definition)=0
      or position('overview_rows(' in definition)=0
      or position('insert into stock_management_private.blocked_catalog_snapshot' in definition)=0 then
    raise exception 'Unexpected stock catalog builder';
  end if;
  execute definition;

  -- Retain the existing ACLs, version checks, analytics and zone membership
  -- checks. All scoped history and publication steps use the same product set.
  for target in select * from (values
    ('public.get_stock_catalog_page(text,text,text,text,text,integer,integer)', '9a433da3ec32470163f664286a562510', 4),
    ('public.get_stock_catalog_item_if_changed(text,text)', 'e8eca78fd89bce07402acfbae2e0bccc', 1),
    ('zone_overview_private.cleanup_products(integer)', '8535e55fa595afd7519aa1f5ee3c075a', 1),
    ('public.get_stock_catalog_item(text)', '4772dc3999eb25557c12fce899af91b5', 1),
    ('public.get_stock_catalog_register_batch(integer,integer)', '101ea61fe4578d2dbff44f25566eb28c', 3),
    ('zone_overview_private.prepare()', 'd53462db9850906a9c9b1fe0a9f8b296', 5),
    ('zone_overview_private.history_version()', 'b39ac563cdcf723c2ca211a98211c052', 2),
    ('zone_overview_private.seed_history(integer)', 'dc1b4110779b1e108dcb88c48ecfbcf4', 6)
  ) as reviewed(signature, fingerprint, expected_refs)
  loop
    definition := pg_get_functiondef(target.signature::regprocedure);
    if md5(definition) <> target.fingerprint or
        length(definition) - length(replace(definition,original,'')) <>
          length(original) * target.expected_refs then
      raise exception 'Review % before applying this migration', target.signature;
    end if;
    execute replace(definition,original,combined);
  end loop;
  -- MRN screens call the same detail helper. Preserve their previous fallback
  -- for codes outside the ordinary register, including newly visible blocks.
  for target in select * from (values
    ('public.get_stock_management_product_details(text)', 'f34b2ae20a7989e9bf5c1c6a3a90dca1'),
    ('public.get_stock_mrn_cd_item(text,text)', '011b4c4ffcc560538daf081272119a53')
  ) as reviewed(signature, fingerprint)
  loop
    definition := pg_get_functiondef(target.signature::regprocedure);
    if md5(definition) <> target.fingerprint or
        position('public.get_stock_catalog_item(p_item_code)' in definition)=0 then
      raise exception 'Review % before applying this migration', target.signature;
    end if;
    execute replace(definition,'public.get_stock_catalog_item(p_item_code)',
      '(case when exists (select 1 from public.stock_catalog_snapshot where item_code=p_item_code)
        then public.get_stock_catalog_item(p_item_code) end)');
  end loop;
end $migration$;
