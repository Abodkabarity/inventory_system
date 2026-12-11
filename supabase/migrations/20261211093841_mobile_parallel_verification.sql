-- Blind counting may run alongside preparation. Final comparison still requires
-- the authoritative completed upload, with the existing export/review gates.
set local lock_timeout='5s';
set local statement_timeout='90s';

create function mobile_picking_private.verification_preparation_complete(p_branch text,p_date date,p_category text)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from public.mobile_pick_category_status s
  where s.branch=p_branch and s.movement_date=p_date and s.category=p_category
   and s.is_completed and s.required_items>0)
 and not exists(select 1 from mobile_picking_private.category_claims c
  where c.branch=p_branch and c.movement_date=p_date and c.category=p_category
   and c.active and c.offline_pinned)
$$;

create function mobile_picking_private.verification_scan_ready(p_branch text,p_date date,p_category text)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from jsonb_array_elements(public.mobile_pick_directory(p_date)) b
  cross join lateral jsonb_array_elements(b->'categories') s
  where b->>'name'=p_branch and s->>'category'=p_category and s->>'reservation_state'='ready'
   and exists(select 1 from public.mobile_pick_monitor_status c where c.branch=p_branch
    and c.movement_date=p_date and c.category=p_category and c.required_items>0))
$$;

create function mobile_picking_private.verification_catalog(p_branch text,p_date date,p_category text)
returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('item_code',x->>'item_code','name',x->>'description','barcodes',
  coalesce((select jsonb_agg(distinct alias order by alias) from (
   select d.barcode::text alias from public.daily_order d
    where d.branch=p_branch and d.run_date=p_date and d.item_code=x->>'item_code'
   union all select a from public.item_report r
    cross join lateral jsonb_array_elements_text(case when jsonb_typeof(r.all_barcode)='array'
     then r.all_barcode else jsonb_build_array(r.all_barcode) end) a
    where r.item_code=x->>'item_code'
  ) aliases where nullif(btrim(alias),'') is not null),'[]')) order by x->>'item_code'),'[]')
 from jsonb_array_elements(public.store_pick_items(p_branch,p_date)) x where x->>'category'=p_category
$$;

create or replace function mobile_picking_private.verification_blind(v mobile_picking_private.verifications)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('branch',v.branch,'movement_date',v.movement_date,'category',v.category,'phase',v.phase,
  'verifier',v.verifier,'claim_id',v.claim_id,'generation',v.generation,'revision',v.revision,
  'catalog',v.catalog,'counts',v.counts,'preparation_complete',
  mobile_picking_private.verification_preparation_complete(v.branch,v.movement_date,v.category))
$$;

create or replace function public.mobile_verify_directory(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_date date:=((now() at time zone 'Asia/Dubai')+interval '3 hours')::date;rows jsonb;
begin
 perform mobile_picking_private.assert_picker();
 select coalesce(jsonb_agg(jsonb_build_object('branch',b->>'name','sections',(
  select jsonb_agg(jsonb_build_object('category',s->>'category',
   'ready',coalesce(s->>'reservation_state'='ready',false) or coalesce(c.is_completed,false),
   'preparation_complete',mobile_picking_private.verification_preparation_complete(b->>'name',v_date,s->>'category'),
   'phase',coalesce(v.phase,'available'),'verifier',coalesce(v.verifier,'')) order by s->>'category')
  from jsonb_array_elements(b->'categories') s
  join public.mobile_pick_monitor_status m on m.branch=b->>'name' and m.movement_date=v_date and m.category=s->>'category'
  left join public.mobile_pick_category_status c on c.branch=m.branch and c.movement_date=m.movement_date and c.category=m.category
  left join mobile_picking_private.verifications v on v.branch=m.branch and v.movement_date=m.movement_date and v.category=m.category
  where m.required_items>0)) order by lower(b->>'name')),'[]') into rows
 from jsonb_array_elements(public.mobile_pick_directory(v_date)) b
 where exists(select 1 from jsonb_array_elements(b->'categories') s
  join public.mobile_pick_monitor_status m on m.branch=b->>'name' and m.movement_date=v_date and m.category=s->>'category'
  left join public.mobile_pick_category_status c on c.branch=m.branch and c.movement_date=m.movement_date and c.category=m.category
  where m.required_items>0 and (s->>'reservation_state'='ready' or c.is_completed));
 return jsonb_build_object('movement_date',v_date,'branches',rows);
end $$;

create or replace function public.mobile_verify(p_action text,p_branch text,p_date date,p_category text,p_verifier text,
 p_client uuid,p_claim uuid default null,p_generation bigint default null,p_request uuid default null,p_counts jsonb default '[]')
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();v mobile_picking_private.verifications;op mobile_picking_private.verification_operations;
 snap jsonb;payload jsonb;response jsonb;v_catalog jsonb;j jsonb;code text;q numeric;has_diff boolean;
begin
 if p_action not in ('claim','heartbeat','finish','leave','status') or p_action is null or p_branch is null or p_date is null
  or p_category not in ('Medicine','General') or p_category is null or p_client is null then
  raise sqlstate '22023' using message='Select a valid verification section.';end if;
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 -- Original actor/payload receipts replay before current ownership/source checks.
 payload:=jsonb_build_array(p_action,p_branch,p_date,p_category,p_verifier,p_client,p_claim,p_generation,p_counts);
 if p_request is not null then
  select * into op from mobile_picking_private.verification_operations where request_id=p_request;
  if found then
   if op.owner_id<>uid or op.payload<>payload then raise sqlstate 'PT409' using message='Request ID already used.';end if;
   return op.response;
  end if;
 end if;
 if p_action='status' then return jsonb_build_object('received',false);end if;
 select * into v from mobile_picking_private.verifications where branch=p_branch and movement_date=p_date and category=p_category for update;
 if p_action='claim' then
  if length(btrim(coalesce(p_verifier,''))) not between 2 and 80 then raise sqlstate '22023' using message='Enter your verifier name.';end if;
  if p_date<>((now() at time zone 'Asia/Dubai')+interval '3 hours')::date then
   raise sqlstate 'PT409' using message='Only current-cycle sections can start verification.';end if;
  if exists(select 1 from mobile_picking_private.category_claims c where c.branch=p_branch and c.movement_date=p_date and c.category=p_category
    and lower(btrim(c.picker_name))=lower(btrim(p_verifier)))
   or exists(select 1 from mobile_picking_private.lines l where l.branch=p_branch and l.movement_date=p_date and l.category=p_category
    and lower(btrim(l.prepared_by))=lower(btrim(p_verifier))) then
   raise sqlstate 'PT409' using message='A different person must verify this section.';end if;
  if v.phase='working' then
   if v.owner_id=uid and v.client_id=p_client and lower(btrim(v.verifier))=lower(btrim(p_verifier)) then
    update mobile_picking_private.verifications set last_seen=now() where branch=p_branch and movement_date=p_date and category=p_category;
    return mobile_picking_private.verification_blind(v);end if;
   raise sqlstate 'PT409' using message='This section is reserved by another verifier.';
  end if;
  if v.phase='completed' then raise sqlstate 'PT409' using message='Scanning is already completed for this section.';end if;
  if not mobile_picking_private.verification_scan_ready(p_branch,p_date,p_category) then
   raise sqlstate 'PT409' using message='Batch reservation is not ready for this section.';end if;
  v_catalog:=mobile_picking_private.verification_catalog(p_branch,p_date,p_category);
  if jsonb_array_length(v_catalog)=0 then raise sqlstate 'PT409' using message='This section has no products to scan.';end if;
  insert into mobile_picking_private.verifications as old(branch,movement_date,category,phase,owner_id,client_id,claim_id,verifier,generation,last_seen,source_hash,snapshot,catalog)
   values(p_branch,p_date,p_category,'working',uid,p_client,gen_random_uuid(),btrim(p_verifier),1,now(),null,'[]',v_catalog)
   on conflict(branch,movement_date,category) do update set phase='working',owner_id=uid,client_id=p_client,claim_id=gen_random_uuid(),
    verifier=btrim(p_verifier),generation=old.generation+1,revision=old.revision+1,last_seen=now(),completed_at=null,
    source_hash=null,snapshot='[]',catalog=v_catalog,
    counts=case when old.catalog @> v_catalog and v_catalog @> old.catalog then old.counts else '[]'::jsonb end,review='pending',approved_hash=null,
    approved_by=null,approved_at=null,review_note=null
   returning * into v;
  return mobile_picking_private.verification_blind(v);
 end if;
 if v.phase is distinct from 'working' or v.owner_id is distinct from uid or v.client_id is distinct from p_client
  or v.claim_id is distinct from p_claim or v.generation is distinct from p_generation then
  raise sqlstate 'PT409' using message='Verification ownership changed. Keep local work and contact Store.';end if;
 if p_action='heartbeat' then
  update mobile_picking_private.verifications set last_seen=now() where branch=p_branch and movement_date=p_date and category=p_category;
  return jsonb_build_object('phase','working','preparation_complete',mobile_picking_private.verification_preparation_complete(p_branch,p_date,p_category));
 end if;
 if p_request is null or jsonb_typeof(p_counts) is distinct from 'array' or jsonb_array_length(p_counts)>4000 then
  raise sqlstate '22023' using message='A saved request and valid counted items are required.';end if;
 if (select count(*) from jsonb_array_elements(p_counts))<>(select count(distinct x->>'item_code') from jsonb_array_elements(p_counts) x) then
  raise sqlstate '22023' using message='Duplicate counted item.';end if;
 for j in select * from jsonb_array_elements(p_counts) loop
  code:=j->>'item_code';q:=(j->>'qty')::numeric;
  if q is null or q<0 or q>10000000 or q in ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)
   or not exists(select 1 from jsonb_array_elements(v.catalog) x where x->>'item_code'=code
    and exists(select 1 from jsonb_array_elements_text((x->'barcodes')||jsonb_build_array(code)) a
     where lower(regexp_replace(regexp_replace(btrim(a),'\.0$',''),'\s','','g'))=lower(regexp_replace(regexp_replace(btrim(j->>'barcode'),'\.0$',''),'\s','','g')))) then
   raise sqlstate '22023' using message='A counted item or scanned barcode is invalid.';end if;
 end loop;
 if p_action='finish' then
  if p_date<>((now() at time zone 'Asia/Dubai')+interval '3 hours')::date then
   raise sqlstate 'PT409' using message='Only current-cycle sections can finish scanning.';end if;
  if not mobile_picking_private.verification_preparation_complete(p_branch,p_date,p_category) then
   raise sqlstate 'PT425' using message='Preparation is still in progress. Finish unlocks after the full preparation upload.';end if;
  v_catalog:=mobile_picking_private.verification_catalog(p_branch,p_date,p_category);
  if not (v.catalog @> v_catalog and v_catalog @> v.catalog) then
   raise sqlstate 'PT409' using message='Order products changed. Keep saved counts and contact Store.';end if;
  snap:=mobile_picking_private.verification_snapshot(p_branch,p_date,p_category);
  has_diff:=exists(select 1 from jsonb_array_elements(snap->'items') x where (x->>'qty')::numeric<>
   coalesce((select (c->>'qty')::numeric from jsonb_array_elements(p_counts) c where c->>'item_code'=x->>'item_code'),0));
 else
  snap:=jsonb_build_object('hash',null,'items','[]'::jsonb);has_diff:=true;
 end if;
 insert into mobile_picking_private.verification_audit(branch,movement_date,category,actor,action,evidence)
  values(p_branch,p_date,p_category,uid,p_action,jsonb_build_object('generation',v.generation,'verifier',v.verifier,'snapshot',snap->'items','counts',p_counts));
 update mobile_picking_private.verifications set counts=p_counts,phase=case when p_action='finish' then 'completed' else 'available' end,
  completed_at=case when p_action='finish' then now() end,review=case when p_action='finish' and not has_diff then 'matched' else 'pending' end,
  source_hash=snap->>'hash',snapshot=snap->'items',
  approved_hash=case when p_action='finish' and not has_diff then snap->>'hash' end,claim_id=null,revision=revision+1
  where branch=p_branch and movement_date=p_date and category=p_category;
 response:=jsonb_build_object('received',true,'phase',case when p_action='finish' then 'completed' else 'available' end);
 insert into mobile_picking_private.verification_operations values(p_request,uid,payload,response,now());
 return response;
end $$;

-- Uploads/corrections during an active scan do not revoke its independent claim.
-- Its comparison is built from the final protected preparation snapshot instead.
create or replace function mobile_picking_private.verification_invalidate()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 update mobile_picking_private.verifications set phase='stale',review='pending',approved_hash=null,claim_id=null,revision=revision+1
  where branch=new.branch and movement_date=new.movement_date and category=new.category and phase not in ('stale','working');
 return new;
end $$;

do $guards$ declare d text;old text;begin
 d:=pg_get_functiondef('mobile_picking_private.verification_snapshot(text,date,text)'::regprocedure);
 old:='e:=mobile_picking_private.transfer_before_verification(p_branch,p_date,p_category);';
 if position(old in d)=0 then raise exception 'Unexpected final snapshot guard';end if;
 execute replace(d,old,$gate$
 if not mobile_picking_private.verification_preparation_complete(p_branch,p_date,p_category) then
  raise sqlstate 'PT409' using message='Complete the full preparation upload before comparison or export.';end if;
 e:=mobile_picking_private.transfer_before_verification(p_branch,p_date,p_category);
 $gate$);
 d:=pg_get_functiondef('mobile_picking_private.reopen_mobile_updates(text,date,text,text,uuid,uuid,uuid,jsonb)'::regprocedure);
 old:=$block$if exists(select 1 from mobile_picking_private.verifications v where v.branch=p_branch and v.movement_date=p_date and v.category=p_category and v.phase='working') then
  raise sqlstate 'PT409' using message='Verification scanning is in progress. Ask Store to arrange the update.';end if;$block$;
 if position(old in d)=0 then raise exception 'Unexpected preparation reopen guard';end if;
 d:=replace(d,old,$person$if exists(select 1 from mobile_picking_private.verifications v where v.branch=p_branch and v.movement_date=p_date and v.category=p_category
  and v.phase='working' and lower(btrim(v.verifier))=lower(btrim(p_picker))) then
  raise sqlstate 'PT409' using message='A different person must prepare and verify this section.';end if;$person$);
 old:='and category=p_category and phase<>''stale'';';
 if position(old in d)=0 then raise exception 'Unexpected preparation invalidation';end if;
 execute replace(d,old,'and category=p_category and phase not in (''stale'',''working'');');
 d:=pg_get_functiondef('public.mobile_pick_category(text,text,date,text,text,uuid,uuid)'::regprocedure);
 old:='select * into c from mobile_picking_private.category_claims';
 if position(old in d)=0 then raise exception 'Unexpected preparation claim guard';end if;
 execute replace(d,old,$independent$
 if p_action in ('acquire','resume') and exists(select 1 from mobile_picking_private.verifications v
  where v.branch=p_branch and v.movement_date=p_date and v.category=p_category and v.phase='working'
   and lower(btrim(v.verifier))=lower(btrim(p_picker))) then
  raise sqlstate 'PT409' using message='A different person must prepare and verify this section.';end if;
 select * into c from mobile_picking_private.category_claims$independent$);
end $guards$;

revoke all on function mobile_picking_private.verification_preparation_complete(text,date,text),
 mobile_picking_private.verification_scan_ready(text,date,text),mobile_picking_private.verification_catalog(text,date,text),
 mobile_picking_private.verification_blind(mobile_picking_private.verifications),mobile_picking_private.verification_invalidate()
 from public,anon,authenticated;
revoke all on function public.mobile_verify_directory(date),public.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)
 from public,anon;
grant execute on function public.mobile_verify_directory(date),public.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb) to authenticated;
