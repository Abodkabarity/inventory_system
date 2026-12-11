-- A verified later-cycle stock snapshot supersedes every earlier-cycle budget.
-- Keep original allocations/results/receipts as history; they no longer consume
-- the new physical snapshot. Same-cycle replacement and midnight do not retire.
set local lock_timeout='5s';
set local statement_timeout='60s';

create function mobile_picking_private.reservation_cycle_active(p_cycle date)
returns boolean language sql stable set search_path='' as $$
 select not exists(select 1 from mobile_picking_private.ledger_publication p
  where p.singleton and p.row_count>0 and nullif(btrim(p.source_hash),'') is not null
   and p.imported_at<=now() and p.published_at>=p.imported_at
   and ((p.imported_at at time zone 'Asia/Dubai')+interval '3 hours')::date>p_cycle)
$$;

create or replace function mobile_picking_private.retained_for_line(p_line uuid,p_cycle date)
returns boolean language sql stable set search_path='' as $$
 select mobile_picking_private.reservation_cycle_active(p_cycle)
  and exists(select 1 from mobile_picking_private.lines l where l.id=p_line
   and mobile_picking_private.reservation_cycle_active(l.movement_date))
$$;

do $repair$ declare d text;old text;begin
 d:=replace(pg_get_functiondef('mobile_picking_private.stock(text)'::regprocedure),E'\r\n',E'\n');
 old:='where a.item_code=p_item and l.status in (''reserved'',''confirmed'',''submitted'')';
 if position(old in d)=0 then raise exception 'Unexpected stock commitment guard';end if;
 execute replace(d,old,old||' and mobile_picking_private.reservation_cycle_active(l.movement_date)');

 d:=replace(pg_get_functiondef('mobile_picking_private.assert_category(text,date,text,text,uuid,uuid)'::regprocedure),E'\r\n',E'\n');
 old:='perform 1 from mobile_picking_private.category_claims';
 if position(old in d)=0 then raise exception 'Unexpected category authorization';end if;
 execute replace(d,old,$gate$if not mobile_picking_private.reservation_cycle_active(p_date) then
  raise sqlstate 'PT409' using message='This work cycle ended. Its reservations are closed. Open the current work cycle.';end if;
 perform 1 from mobile_picking_private.category_claims$gate$);

 d:=replace(pg_get_functiondef('public.mobile_pick_category(text,text,date,text,text,uuid,uuid)'::regprocedure),E'\r\n',E'\n');
 old:='select * into c from mobile_picking_private.category_claims';
 if position(old in d)=0 then raise exception 'Unexpected category dispatcher';end if;
 execute replace(d,old,$gate$if not mobile_picking_private.reservation_cycle_active(p_date) and p_action in ('acquire','resume','heartbeat') then
  raise sqlstate 'PT409' using message='This work cycle ended. Open the current work cycle.';end if;
 select * into c from mobile_picking_private.category_claims$gate$);

 -- Exact immutable old opening receipts still replay, but no new old-cycle edit.
 d:=replace(pg_get_functiondef('mobile_picking_private.reopen_mobile_updates(text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure),E'\r\n',E'\n');
 old:='r:=p_rows->0;';
 if position(old in d)=0 then raise exception 'Unexpected reopen dispatcher';end if;
 execute replace(d,old,$gate$if not mobile_picking_private.reservation_cycle_active(p_date) then
  raise sqlstate 'PT409' using message='This work cycle ended. Its reservations are closed.';end if;
 r:=p_rows->0;$gate$);

 d:=replace(pg_get_functiondef('public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'::regprocedure),E'\r\n',E'\n');
 old:='select * into v from mobile_picking_private.lines where id=p_line for update;';
 if position(old in d)=0 then raise exception 'Unexpected correction receipt guard';end if;
 execute replace(d,old,$gate$if not mobile_picking_private.reservation_cycle_active(v.movement_date) then
  raise sqlstate 'PT409' using message='This work cycle ended. Historical results cannot reserve current stock.';end if;
 select * into v from mobile_picking_private.lines where id=p_line for update;$gate$);

 -- An active downloaded budget may only grow, never shrink or switch batches.
 -- No revision bump for this pure capacity increase: frozen offline quantities
 -- remain valid under their exact original actor/payload/revision receipt.
 d:=replace(pg_get_functiondef('mobile_picking_private.reserve_background_item(text,date,text,text,numeric,date,text)'::regprocedure),E'\r\n',E'\n');
 old:='if l.status<>''reserved'' or not l.offline_prefetched or l.owner_id<>''00000000-0000-0000-0000-000000000000'' then return true;end if;';
 if position(old in d)=0 then raise exception 'Unexpected background physical guard';end if;
 d:=replace(d,old,'if l.status<>''reserved'' or not l.offline_prefetched then return true;end if;');
 old:='revision=revision+case when before_qty<>p_expected-remaining then 1 else 0 end';
 if position(old in d)=0 then raise exception 'Unexpected background revision guard';end if;
 d:=replace(d,old,'revision=revision+case when before_qty<>p_expected-remaining and l.owner_id=''00000000-0000-0000-0000-000000000000'' then 1 else 0 end');
 old:='before_qty numeric;';
 if position(old in d)=0 then raise exception 'Unexpected background declaration';end if;
 d:=replace(d,old,'before_qty numeric;previous_write text:=current_setting(''mobile_picking.offline_write'',true);');
 old:='update mobile_picking_private.lines set qty=p_expected-remaining';
 if position(old in d)=0 then raise exception 'Unexpected background write';end if;
 d:=replace(d,old,'perform set_config(''mobile_picking.offline_write'',''allowed'',true);'||E'\n '||old);
 old:='if before_qty<>p_expected-remaining then';
 if position(old in d)=0 then raise exception 'Unexpected background event';end if;
 execute replace(d,old,'perform set_config(''mobile_picking.offline_write'',coalesce(previous_write,''''),true);'||E'\n '||old);

 d:=replace(pg_get_functiondef('mobile_picking_private.work_reservations(integer)'::regprocedure),E'\r\n',E'\n');
 old:=$pin$if exists(select 1 from mobile_picking_private.category_claims c where c.branch=j.branch and c.movement_date=j.movement_date and c.category=j.category and c.active and c.offline_pinned) then
   update mobile_picking_private.reservation_jobs set status='waiting',next_attempt_at=clock_timestamp()+interval '1 minute',last_error='Device workspace is active; downloaded budgets remain unchanged.',updated_at=clock_timestamp() where branch=j.branch and movement_date=j.movement_date and category=j.category;
   return jsonb_build_object('state','waiting_for_device');end if;$pin$;
 if position(old in d)=0 then raise exception 'Unexpected worker downloaded budget guard';end if;
 execute replace(d,old,'-- Current-cycle pinned capacity can only increase; physical results remain immutable.');
end $repair$;

revoke all on function mobile_picking_private.reservation_cycle_active(date) from public,anon,authenticated;

-- Repair existing current-cycle short reservations in bounded background pages.
-- This does not republish stock or run allocation inside this transaction.
insert into mobile_picking_private.reservation_signals(branch,movement_date)
select null,null where exists(select 1 from mobile_picking_private.ledger_publication p where p.singleton
 and ((p.imported_at at time zone 'Asia/Dubai')+interval '3 hours')::date=((now() at time zone 'Asia/Dubai')+interval '3 hours')::date);
