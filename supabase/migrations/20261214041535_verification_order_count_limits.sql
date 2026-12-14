-- Order ceilings are used only for validation, never displayed to verifiers.
-- Prepared quantities, comparison, stock allocations and exact receipts stay intact.
set local lock_timeout='5s';
set local statement_timeout='30s';

create function mobile_picking_private.verification_count_limits(p_branch text,p_date date,p_category text)
returns jsonb language sql stable set search_path='' as $$
 with scoped as (
  select m.item_code,sum(greatest(m.qty,0)) qty
  from public.product_movement_history m
  left join public.daily_order d on d.branch=m.branch and d.run_date=m.movement_date and d.item_code=m.item_code
  where m.branch=p_branch and m.movement_date=p_date and m.movement_type='daily_order'
  group by m.item_code,d.store_item_classifications
  having (case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),min(m.store_item_classifications),''))
    like '%general%' then 'General' else 'Medicine' end)=p_category
 ) select coalesce(jsonb_object_agg(item_code,qty),'{}'::jsonb) from scoped
$$;
revoke all on function mobile_picking_private.verification_count_limits(text,date,text) from public,anon,authenticated;

do $patch$
declare d text;old text;
begin
 d:=replace(pg_get_functiondef('mobile_picking_private.verification_blind(mobile_picking_private.verifications)'::regprocedure),E'\r\n',E'\n');
 old:='''catalog'',v.catalog,''counts'',v.counts,';
 if position(old in d)=0 then raise exception 'Unexpected blind response';end if;
 execute replace(d,old,old||E'\n  ''count_limits'',mobile_picking_private.verification_count_limits(v.branch,v.movement_date,v.category),');

 d:=replace(pg_get_functiondef('public.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)'::regprocedure),E'\r\n',E'\n');
 old:='(''claim'',''heartbeat'',''finish'',''leave'',''status'')';
 if position(old in d)=0 then raise exception 'Unexpected verifier actions';end if;
 d:=replace(d,old,'(''claim'',''heartbeat'',''finish'',''leave'',''status'',''limits'')');
 old:='has_diff boolean;';
 if position(old in d)=0 then raise exception 'Unexpected verifier declarations';end if;
 d:=replace(d,old,'has_diff boolean;count_limits jsonb;');
 old:='if p_action=''heartbeat'' then';
 if position(old in d)=0 then raise exception 'Unexpected heartbeat guard';end if;
 d:=replace(d,old,$limits$if p_action='limits' then
  if p_date<>((now() at time zone 'Asia/Dubai')+interval '3 hours')::date then
   raise sqlstate 'PT409' using message='This work cycle ended. Open the current work cycle.';end if;
  return jsonb_build_object('count_limits',mobile_picking_private.verification_count_limits(p_branch,p_date,p_category));
 end if;
 if p_action='heartbeat' then$limits$);
 old:='for j in select * from jsonb_array_elements(p_counts) loop';
 if position(old in d)=0 then raise exception 'Unexpected count validation loop';end if;
 d:=replace(d,old,'count_limits:=mobile_picking_private.verification_count_limits(p_branch,p_date,p_category);'||E'\n '||old);
 old:='end loop;'||E'\n'||' if p_action=''finish'' then';
 if position(old in d)=0 then raise exception 'Unexpected count/finish boundary';end if;
 d:=replace(d,old,$check$ if q>coalesce((count_limits->>code)::numeric,0) then
   raise sqlstate 'PT422' using message='The entered quantity is invalid. Please check and try again.';end if;
 end loop;
 if p_action='finish' then$check$);
 execute d;
end $patch$;
