-- Fix inherited empty search_path when the atomic Submit RPC invokes legacy
-- quantity, Max-limit and movement functions. No data rewrite or trigger change.
begin;
set local lock_timeout='2s';
set local statement_timeout='20s';

-- Keep pg_catalog first and pg_temp last so neither caller paths nor temporary
-- objects can redirect the legacy unqualified table references. Client roles
-- have no CREATE privilege on public. Function bodies, owners and grants stay.
alter function public.sync_order_edit_to_daily_order()
  set search_path=pg_catalog,public,pg_temp;
alter function public.check_max_limit()
  set search_path=pg_catalog,public,pg_temp;
alter function public.sync_product_movement_for_branch(date,text)
  set search_path=pg_catalog,public,pg_temp;

commit;
