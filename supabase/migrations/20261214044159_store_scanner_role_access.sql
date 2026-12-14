-- Scanner-only accounts are read from authoritative app_users, not JWT metadata.
-- The API pre-request boundary blocks every route except the four scanner RPCs.
-- Existing Store/Inventory privileges and business rows are preserved.
set local lock_timeout='5s';
set local statement_timeout='30s';

create function mobile_picking_private.is_store_scanner() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.app_users where user_id=(select auth.uid())
  and lower(btrim(role))='store_scanner')
$$;
revoke all on function mobile_picking_private.is_store_scanner() from public,anon,authenticated;
-- Used only as a boolean policy predicate; never returns profile/order data.
grant execute on function mobile_picking_private.is_store_scanner() to authenticated;

create function mobile_picking_private.assert_verifier() returns uuid
language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or not exists(select 1 from public.app_users where user_id=uid and is_active
  and lower(btrim(role)) in('store','inventory','store_scanner')) then
  raise sqlstate '42501' using message='Active verification access required.';end if;
 return uid;
end $$;
revoke all on function mobile_picking_private.assert_verifier() from public,anon,authenticated;

create function public.get_my_app_profile() returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('user_id',user_id,'role',role,'branch_name',branch_name,'zone',zone,'is_active',is_active)
 from public.app_users where user_id=(select auth.uid())
$$;
revoke all on function public.get_my_app_profile() from public,anon;
grant execute on function public.get_my_app_profile() to authenticated;

create function public.store_scanner_branch_metadata() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform mobile_picking_private.assert_verifier();
 return (select coalesce(jsonb_agg(jsonb_build_object('branch_name',b.branch_name,'branch_group',b.branch_group)order by b.branch_name),'[]')
  from public.branches b where b.is_active and exists(select 1 from public.order_submissions s
   where s.branch_name=b.branch_name and s.status='submitted'
   and s.run_date=((now()at time zone 'Asia/Dubai')+interval '3 hours')::date));
end $$;
revoke all on function public.store_scanner_branch_metadata() from public,anon;
grant execute on function public.store_scanner_branch_metadata() to authenticated;

-- Preserve the existing verifier state machine behind an unexposed implementation.
-- Its internal read helpers share assert_picker; authorize them only while inside
-- these two scanner wrappers. Never broaden direct preparation/review/export RPCs.
do $patch$ declare d text;old text;begin
 d:=replace(pg_get_functiondef('mobile_picking_private.assert_picker()'::regprocedure),E'\r\n',E'\n');
 old:='lower(btrim(u.role)) in (''inventory'',''store'')';
 if position(old in d)=0 then raise exception 'Unexpected picker authorization';end if;
 execute replace(d,old,'('||old||' or (lower(btrim(u.role))=''store_scanner'' and current_setting(''mobile_picking.verifier_scope'',true)=''allowed''))');
 d:=pg_get_functiondef('public.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)'::regprocedure);
 execute replace(d,'public.mobile_verify(','mobile_picking_private.verify_before_scanner_role(');
 d:=pg_get_functiondef('public.mobile_verify_directory(date)'::regprocedure);
 execute replace(d,'public.mobile_verify_directory(','mobile_picking_private.verify_directory_before_scanner_role(');
end $patch$;
revoke all on function mobile_picking_private.verify_before_scanner_role(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb),
 mobile_picking_private.verify_directory_before_scanner_role(date) from public,anon,authenticated;

create or replace function public.mobile_verify(p_action text,p_branch text,p_date date,p_category text,p_verifier text,
 p_client uuid,p_claim uuid default null,p_generation bigint default null,p_request uuid default null,p_counts jsonb default '[]')
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_verifier();old_scope text:=current_setting('mobile_picking.verifier_scope',true);result jsonb;
begin
 if mobile_picking_private.is_store_scanner() then
  perform set_config('mobile_picking.verifier_scope','allowed',true);end if;
 result:=mobile_picking_private.verify_before_scanner_role(p_action,p_branch,p_date,p_category,p_verifier,p_client,p_claim,p_generation,p_request,p_counts);
 perform set_config('mobile_picking.verifier_scope',coalesce(old_scope,''),true);
 return result;
exception when others then
 perform set_config('mobile_picking.verifier_scope',coalesce(old_scope,''),true);raise;
end $$;

create or replace function public.mobile_verify_directory(p_date date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=mobile_picking_private.assert_verifier();old_scope text:=current_setting('mobile_picking.verifier_scope',true);result jsonb;
begin
 if mobile_picking_private.is_store_scanner() then
  perform set_config('mobile_picking.verifier_scope','allowed',true);end if;
 result:=mobile_picking_private.verify_directory_before_scanner_role(p_date);
 perform set_config('mobile_picking.verifier_scope',coalesce(old_scope,''),true);
 return result;
exception when others then
 perform set_config('mobile_picking.verifier_scope',coalesce(old_scope,''),true);raise;
end $$;

create function public.store_scanner_request_guard() returns void
language plpgsql stable security definer set search_path='' as $$
declare path text:=btrim(coalesce(current_setting('request.path',true),''),'/');
 method text:=coalesce(current_setting('request.method',true),'');
 headers jsonb:=coalesce(nullif(current_setting('request.headers',true),''),'{}')::jsonb;
begin
 if not mobile_picking_private.is_store_scanner() then return;end if;
 if method not in('GET','HEAD','POST') or path not in(
  'rpc/get_my_app_profile','rpc/mobile_verify','rpc/mobile_verify_directory','rpc/store_scanner_branch_metadata')
  or coalesce(headers->>'accept-profile','public')<>'public'
  or coalesce(headers->>'content-profile','public')<>'public' then
  raise sqlstate '42501' using message='This account can only use Verification Scanning.';end if;
end $$;
revoke all on function public.store_scanner_request_guard() from public;
grant execute on function public.store_scanner_request_guard() to anon,authenticated,service_role;

-- Protect Realtime independently: PostgREST pre-request hooks do not cover it.
-- Tables with no prior RLS keep their old grant-based behavior for every other
-- role. Existing RLS predicates remain unchanged for all preexisting accounts.
do $policies$ declare t record;allowed boolean;pred text;scan_pred text;
begin
 for t in select distinct p.tablename,c.relrowsecurity
  from pg_publication_tables p join pg_namespace n on n.nspname=p.schemaname
  join pg_class c on c.relnamespace=n.oid and c.relname=p.tablename
  where p.pubname='supabase_realtime' and p.schemaname='public' loop
  if not t.relrowsecurity then
   execute format('alter table public.%I enable row level security',t.tablename);
   execute format('create policy store_scanner_legacy_access on public.%I for all to public using(true)with check(true)',t.tablename);
  end if;
  allowed:=t.tablename in('mobile_pick_category_status','mobile_pick_reservation_updates','mobile_pick_verification_status');
  pred:='not (select mobile_picking_private.is_store_scanner())';
  if allowed then
   scan_pred:='(select mobile_picking_private.is_store_scanner()) and movement_date=((now()at time zone ''Asia/Dubai'')+interval ''3 hours'')::date and exists(select 1 from public.app_users u where u.user_id=(select auth.uid())and u.is_active)';
   pred:=pred||' or ('||scan_pred||')';
   execute format('create policy store_scanner_metadata_read on public.%I for select to authenticated using(%s)',t.tablename,scan_pred);
  end if;
  execute format('create policy store_scanner_boundary on public.%I as restrictive for all to authenticated using(%s)with check(not (select mobile_picking_private.is_store_scanner()))',t.tablename,pred);
 end loop;
end $policies$;
create policy store_scanner_observer_read on realtime.messages for select to authenticated using(
 extension='presence' and (select realtime.topic())='mobile-verify-live:'||(((now()at time zone 'Asia/Dubai')+interval '3 hours')::date)::text
 and exists(select 1 from public.app_users u where u.user_id=(select auth.uid())and u.is_active and lower(btrim(u.role))='store_scanner'));
create policy store_scanner_channel_boundary on realtime.messages as restrictive for all to authenticated using(
 not(select mobile_picking_private.is_store_scanner())or(extension='presence'and(select realtime.topic())='mobile-verify-live:'||(((now()at time zone 'Asia/Dubai')+interval '3 hours')::date)::text))
 with check(not(select mobile_picking_private.is_store_scanner()));

-- Refuse to overwrite any independently installed request hook.
do $hook$ begin
 if exists(select 1 from pg_db_role_setting s cross join lateral unnest(s.setconfig)x
  where (s.setrole=0 or s.setrole=(select oid from pg_roles where rolname='authenticator'))
  and x like 'pgrst.db_pre_request=%'and x not in('pgrst.db_pre_request=','pgrst.db_pre_request=public.store_scanner_request_guard'))then
  raise exception 'Existing API pre-request hook must be preserved';end if;
end $hook$;
alter role authenticator set pgrst.db_pre_request='public.store_scanner_request_guard';
notify pgrst,'reload config';
notify pgrst,'reload schema';
