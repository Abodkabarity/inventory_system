-- Isolated, on-demand trial. The application can only read the prepared report.
create schema if not exists online_master_trial_private;
revoke all on schema online_master_trial_private from public, anon, authenticated, service_role;
create table if not exists online_master_trial_private.report(
  singleton boolean primary key default true check(singleton), meta jsonb not null,
  roster jsonb not null, workbook bytea not null
);
create table if not exists online_master_trial_private.products(
  code text primary key, name text not null, data jsonb not null
);
alter table online_master_trial_private.report enable row level security;
alter table online_master_trial_private.products enable row level security;
revoke all on all tables in schema online_master_trial_private from public,anon,authenticated,service_role;
create or replace function public.get_local_online_master_trial(
 p_action text default 'state',p_generation text default '',p_offset integer default 0,p_search text default ''
) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare m jsonb; roster jsonb; result jsonb; chunk_size constant integer := 262144;
begin
 if auth.uid() is distinct from '94c7aa76-bc23-40e4-8c9a-f2cb9636c821'::uuid
   or auth.role() is distinct from 'authenticated' or not exists
    (select 1 from public.app_users where user_id=auth.uid() and is_active and lower(trim(role::text))='inventory')
 then raise insufficient_privilege using message='This trial is restricted to the approved Inventory account.'; end if;
 select r.meta,r.roster into m,roster from online_master_trial_private.report r where singleton;
 if m is null or roster is distinct from (
  select jsonb_agg(jsonb_build_object('name',branch_name,'group',coalesce(branch_group,''),'type',branch_type)
     order by branch_name collate "C") from public.branches where is_active and lower(trim(branch_type)) in ('online','retail')
     and branch_name not in ('PIXEL - AD','APG – PX'))
 then raise exception 'Prepare the trial with the current branch list.' using errcode='PT409'; end if;
 if p_action='state' then return m; end if;
 if p_generation is distinct from m->>'generation' then raise exception 'Reload the updated trial.' using errcode='PT409'; end if;
 if p_offset is null or p_offset<0 then raise exception 'Invalid offset' using errcode='22023'; end if;
 if p_action='products' then
   select coalesce(jsonb_agg(data order by code),'[]'::jsonb) into result from (
     select code,data from online_master_trial_private.products
     where strpos(lower(name||' '||code), lower(coalesce(p_search,'')))>0 order by code offset p_offset limit 41
   ) p;
   return result;
 elsif p_action='file' and p_offset < (m->>'bytes')::integer and p_offset % chunk_size=0 then
   select to_jsonb(encode(substring(workbook from p_offset+1 for chunk_size),'base64')) into result
     from online_master_trial_private.report where singleton;
   return result;
 end if;
 raise exception 'Invalid trial request' using errcode='22023';
end $$;
revoke all on function public.get_local_online_master_trial(text,text,integer,text) from public,anon,authenticated,service_role;
grant execute on function public.get_local_online_master_trial(text,text,integer,text) to authenticated;
notify pgrst,'reload schema';
