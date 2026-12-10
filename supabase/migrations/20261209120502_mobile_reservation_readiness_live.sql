-- Display-only invalidations. Submit/import transactions and stock allocation
-- remain unchanged; clients never receive private job errors, budgets or proofs.
create table public.mobile_pick_reservation_updates(
 movement_date date not null,branch text not null,category text not null check(category in ('Medicine','General')),
 revision bigint not null default 1,primary key(movement_date,branch,category)
);
alter table public.mobile_pick_reservation_updates enable row level security;
revoke all on public.mobile_pick_reservation_updates from public,anon,authenticated;
grant select on public.mobile_pick_reservation_updates to authenticated;
create policy mobile_pick_reservation_updates_read on public.mobile_pick_reservation_updates for select to authenticated using(
 exists(select 1 from public.app_users where user_id=(select auth.uid()) and is_active is true and lower(btrim(role)) in ('inventory','store'))
);
create function mobile_picking_private.notify_reservation_readiness() returns trigger
language plpgsql security definer set search_path='' as $$
declare old_state text;new_state text;
begin
 new_state:=case when new.status='done' then 'ready' when new.status in ('review','failed','skipped') then 'attention' else 'reserving' end;
 if tg_op='UPDATE' then
  old_state:=case when old.status='done' then 'ready' when old.status in ('review','failed','skipped') then 'attention' else 'reserving' end;
  if old_state=new_state and old.generation=new.generation then return new;end if;
 end if;
 insert into public.mobile_pick_reservation_updates as metadata(movement_date,branch,category)
 values(new.movement_date,new.branch,new.category)
 on conflict(movement_date,branch,category) do update set revision=metadata.revision+1;
 return new;
end $$;
revoke all on function mobile_picking_private.notify_reservation_readiness() from public,anon,authenticated;
create trigger mobile_pick_reservation_readiness after insert or update of status,generation on mobile_picking_private.reservation_jobs
for each row execute function mobile_picking_private.notify_reservation_readiness();
insert into public.mobile_pick_reservation_updates(movement_date,branch,category)
select movement_date,branch,category from mobile_picking_private.reservation_jobs;

-- Preserve every existing directory/claim/completion guard and response field.
do $base$ declare d text;begin
 select pg_get_functiondef('public.mobile_pick_directory(date)'::regprocedure) into d;
 if position('mobile_picking_private.category_claims' in d)=0 then raise exception 'Directory claim guards changed';end if;
 execute replace(d,'public.mobile_pick_directory(','mobile_picking_private.directory_before_reservation_status(');
end $base$;
revoke all on function mobile_picking_private.directory_before_reservation_status(date) from public,anon,authenticated;

create or replace function public.mobile_pick_directory(p_date date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare original jsonb;result jsonb:='[]';b jsonb;c jsonb;categories jsonb;cat text;state text;
 pub mobile_picking_private.ledger_publication;ledger record;j mobile_picking_private.reservation_jobs;
 ledger_valid boolean;global_pending boolean;required integer;pinned boolean;
begin
 original:=mobile_picking_private.directory_before_reservation_status(p_date);
 select * into pub from mobile_picking_private.ledger_publication where singleton;
 select * into ledger from mobile_picking_private.cycle_ledger();
 ledger_valid:=coalesce(ledger.report_date=pub.report_date and ledger.source_hash=pub.source_hash and ledger.imported_at=pub.imported_at,false);
 select exists(select 1 from mobile_picking_private.reservation_signals where branch is null) into global_pending;
 for b in select value from jsonb_array_elements(original) loop
  categories:='[]';
  foreach cat in array array['Medicine','General'] loop
   select value into c from jsonb_array_elements(b->'categories') where value->>'category'=cat;
   c:=coalesce(c,jsonb_build_object('category',cat,'status','available','picker_name',''));
   select required_items into required from public.mobile_pick_monitor_status where branch=b->>'name' and movement_date=p_date and category=cat;
   select * into j from mobile_picking_private.reservation_jobs where branch=b->>'name' and movement_date=p_date and category=cat;
   select exists(select 1 from mobile_picking_private.category_claims cl where cl.branch=b->>'name' and cl.movement_date=p_date and cl.category=cat and cl.active and cl.offline_pinned) into pinned;
   state:=case
    when required=0 then 'not_required'
    when pinned then 'ready' -- The downloaded budget survives ledger/cycle changes.
    when global_pending or exists(select 1 from mobile_picking_private.reservation_signals q where q.branch=b->>'name' and q.movement_date=p_date) then 'reserving'
    when j.status in ('review','failed','skipped') then 'attention'
    when ledger_valid and j.generation=pub.generation and j.status='done' then 'ready'
    else 'reserving' end;
   categories:=categories||jsonb_build_array(c||jsonb_build_object('reservation_state',state));
  end loop;
  result:=result||jsonb_build_array(b||jsonb_build_object('categories',categories));
 end loop;
 return result;
end $$;
revoke all on function public.mobile_pick_directory(date) from public,anon;
grant execute on function public.mobile_pick_directory(date) to authenticated;

-- Reuse the existing date-scoped WebSocket and coalesced directory refresh.
do $publication$ begin
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mobile_pick_reservation_updates') then
  alter publication supabase_realtime add table public.mobile_pick_reservation_updates;
 end if;
end $publication$;
