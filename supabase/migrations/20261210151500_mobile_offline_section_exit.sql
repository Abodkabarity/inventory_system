-- Intentional exit is distinct from a disconnected or actively working device.
-- No batch, picking line or physical preparation is released here.
create function public.mobile_pick_pause(p_branch text,p_date date,p_category text,p_picker text,
 p_client_id uuid,p_claim_id uuid,p_request_id uuid,p_keep_workspace boolean) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();c mobile_picking_private.category_claims;
 op mobile_picking_private.operations;payload jsonb;result jsonb;keep boolean;
begin
 if p_request_id is null or p_keep_workspace is null then raise sqlstate '22023' using message='Invalid section exit.';end if;
 payload:=jsonb_build_array('offline_pause',p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id,p_keep_workspace);
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 select * into op from mobile_picking_private.operations where request_id=p_request_id;
 if found then
  if op.owner_id<>uid or op.payload<>payload then raise sqlstate 'PT409' using message='Exit request ID already used.';end if;
  return op.response;
 end if;
 perform mobile_picking_private.assert_category(p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id);
 select * into c from mobile_picking_private.category_claims where claim_id=p_claim_id for update;
 keep:=p_keep_workspace or exists(select 1 from mobile_picking_private.lines l where l.branch=p_branch
  and l.movement_date=p_date and l.category=p_category and (l.handled_at is not null or l.status in ('confirmed','submitted','reconciled')));
 if keep and c.offline_pinned then
  update mobile_picking_private.category_claims set lease_until=clock_timestamp() where claim_id=p_claim_id;
 else
  update mobile_picking_private.category_claims set active=false,offline_pinned=false,
   offline_generation=offline_generation+1,claim_id=gen_random_uuid(),lease_until=clock_timestamp() where claim_id=p_claim_id;
  keep:=false;
 end if;
 -- Intentional exit immediately stops In progress; private pin still excludes other devices.
 perform mobile_picking_private.category_status(p_branch,p_date,p_category,'available','');
 perform mobile_picking_private.refresh_monitor(p_branch,p_date);
 result:=jsonb_build_object('released',not keep);
 insert into mobile_picking_private.operations values(p_request_id,uid,payload,result,clock_timestamp());
 return result;
end $$;
revoke all on function public.mobile_pick_pause(text,date,text,text,uuid,uuid,uuid,boolean) from public,anon;
grant execute on function public.mobile_pick_pause(text,date,text,text,uuid,uuid,uuid,boolean) to authenticated;

-- Reopening a paused owned pin publishes one semantic transition, not heartbeats.
do $resume$ declare d text;needle text;begin
 select pg_get_functiondef('public.mobile_pick_category(text,text,date,text,text,uuid,uuid)'::regprocedure) into d;
 needle:='return mobile_picking_private.category_online(p_action,p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id);';
 if position(needle in d)=0 then raise exception 'Unexpected offline claim wrapper';end if;
 execute replace(d,needle,$replacement$
 if p_action='resume' then
  -- The heartbeat path verifies the exact original claim, including after Store handoff.
  perform mobile_picking_private.assert_category(p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id);
  perform mobile_picking_private.category_status(p_branch,p_date,p_category,'in_process',p_picker);
  return mobile_picking_private.category_online('heartbeat',p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id);
 end if;
 return mobile_picking_private.category_online(p_action,p_branch,p_date,p_category,p_picker,p_client_id,p_claim_id);
 $replacement$);
end $resume$;

-- Extend the existing bounded directory without a second directory or per-item RPC.
do $patch$ declare d text;needle text;begin
 select pg_get_functiondef('public.mobile_pick_directory(date)'::regprocedure) into d;
 needle:='categories:=categories||jsonb_build_array(c||jsonb_build_object(''reservation_state'',state));';
 if position(needle in d)=0 then raise exception 'Unexpected readiness directory';end if;
 execute replace(d,needle,$replacement$
   c:=c||jsonb_build_object('offline_reserved',pinned);
   if pinned and c->>'status'<>'completed' and not exists(select 1 from mobile_picking_private.category_claims cl
    where cl.branch=b->>'name' and cl.movement_date=p_date and cl.category=cat and cl.active and cl.lease_until>now()) then
    c:=c||jsonb_build_object('status','reserved_offline','picker_name',(select cl.picker_name from mobile_picking_private.category_claims cl
     where cl.branch=b->>'name' and cl.movement_date=p_date and cl.category=cat));
   end if;
   categories:=categories||jsonb_build_array(c||jsonb_build_object('reservation_state',state));
 $replacement$);
end $patch$;
