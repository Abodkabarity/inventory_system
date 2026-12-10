-- Independent blind counts. No Submit/import hooks, allocation changes or cron.
set local lock_timeout='5s';
set local statement_timeout='90s';
create table mobile_picking_private.verifications (
 branch text not null,movement_date date not null,category text not null check(category in ('Medicine','General')),
 phase text not null default 'available' check(phase in ('available','working','completed','stale')),
 owner_id uuid,client_id uuid,claim_id uuid,verifier text not null default '',generation bigint not null default 0,
 revision bigint not null default 1,last_seen timestamptz,completed_at timestamptz,
 source_hash text,snapshot jsonb not null default '[]',catalog jsonb not null default '[]',counts jsonb not null default '[]',
 review text not null default 'pending',approved_hash text,approved_by uuid,approved_at timestamptz,review_note text,
 primary key(branch,movement_date,category)
);
create table mobile_picking_private.verification_operations (
 request_id uuid primary key,owner_id uuid not null,payload jsonb not null,response jsonb not null,created_at timestamptz not null default now()
);
create table mobile_picking_private.verification_audit (
 id bigint generated always as identity primary key,branch text,movement_date date,category text,
 actor uuid not null,action text not null,evidence jsonb not null,created_at timestamptz not null default now()
);
revoke all on mobile_picking_private.verifications,mobile_picking_private.verification_operations,mobile_picking_private.verification_audit from public,anon,authenticated;
create table public.mobile_pick_verification_status (
 branch text not null,movement_date date not null,category text not null,
 phase text not null,verifier text not null,revision bigint not null,
 primary key(branch,movement_date,category)
);
alter table public.mobile_pick_verification_status enable row level security;
revoke all on public.mobile_pick_verification_status from public,anon,authenticated;
grant select on public.mobile_pick_verification_status to authenticated;
create policy verification_status_read on public.mobile_pick_verification_status for select to authenticated using(
 exists(select 1 from public.app_users u where u.user_id=(select auth.uid()) and u.is_active is true and lower(btrim(u.role)) in ('inventory','store'))
);
create function mobile_picking_private.verification_notify() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.mobile_pick_verification_status values(new.branch,new.movement_date,new.category,new.phase,new.verifier,new.revision)
 on conflict(branch,movement_date,category) do update set phase=excluded.phase,verifier=excluded.verifier,revision=excluded.revision;
 return new;
end $$;
create trigger verification_semantic_update after insert or update of phase,revision on mobile_picking_private.verifications
 for each row execute function mobile_picking_private.verification_notify();
-- Copy installed guards, including later fixes. Bases remain private and revoked.
do $copy$ declare d text;begin
 d:=pg_get_functiondef('public.mobile_pick_transfer_export(text,date,text)'::regprocedure);
 d:=replace(d,'public.mobile_pick_transfer_export(','mobile_picking_private.transfer_before_verification(');execute d;
 d:=pg_get_functiondef('public.store_pick_monitor(date)'::regprocedure);
 d:=replace(d,'public.store_pick_monitor(','mobile_picking_private.monitor_before_verification(');execute d;
end $copy$;
create function mobile_picking_private.verification_snapshot(p_branch text,p_date date,p_category text)
 returns jsonb language plpgsql stable set search_path='' as $$
declare e jsonb;s jsonb;
begin
 e:=mobile_picking_private.transfer_before_verification(p_branch,p_date,p_category);
 select coalesce(jsonb_agg(jsonb_build_object('item_code',j->>'item_code','description',j->>'description',
   'line_id',j->>'line_id','qty',j->'qty','expected_qty',j->'expected_qty','prepared_by',j->'prepared_by',
   'not_found',j->'not_found','barcode_unreadable',j->'barcode_unreadable','corrected_at',j->'corrected_at','batches',j->'batches') order by j->>'item_code'),'[]')
 into s from jsonb_array_elements(public.store_pick_items(p_branch,p_date)) j where j->>'category'=p_category;
 return jsonb_build_object('hash',md5(s::text),'items',s,'export',e);
end $$;
create function mobile_picking_private.verification_blind(v mobile_picking_private.verifications) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('branch',v.branch,'movement_date',v.movement_date,'category',v.category,'phase',v.phase,
 'verifier',v.verifier,'claim_id',v.claim_id,'generation',v.generation,'revision',v.revision,
 'catalog',v.catalog,'counts',v.counts)
$$;
create function public.mobile_verify_directory(p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_date date:=((now() at time zone 'Asia/Dubai')+interval '3 hours')::date;rows jsonb;
begin
 perform mobile_picking_private.assert_picker();
 rows:=coalesce((select jsonb_agg(jsonb_build_object('branch',s.branch_name,'sections',(
  select jsonb_agg(jsonb_build_object('category',c.category,'ready',c.is_completed,
   'phase',coalesce(v.phase,'available'),'verifier',coalesce(v.verifier,'')) order by c.category)
  from public.mobile_pick_category_status c left join mobile_picking_private.verifications v
   on v.branch=c.branch and v.movement_date=c.movement_date and v.category=c.category
  where c.branch=s.branch_name and c.movement_date=v_date)) order by lower(s.branch_name))
 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name and b.is_active
 where s.run_date=v_date and s.status='submitted' and exists(select 1 from public.mobile_pick_category_status c
  where c.branch=s.branch_name and c.movement_date=v_date and c.is_completed)),'[]');
 return jsonb_build_object('movement_date',v_date,'branches',rows);
end $$;
create function public.mobile_verify(p_action text,p_branch text,p_date date,p_category text,p_verifier text,
 p_client uuid,p_claim uuid default null,p_generation bigint default null,p_request uuid default null,p_counts jsonb default '[]')
 returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();v mobile_picking_private.verifications;op mobile_picking_private.verification_operations;
 snap jsonb;payload jsonb;response jsonb;v_catalog jsonb;j jsonb;code text;q numeric;has_diff boolean;
begin
 if p_action not in ('claim','heartbeat','finish','leave','status') or p_action is null or p_branch is null or p_date is null
  or p_category not in ('Medicine','General') or p_category is null or p_client is null then
  raise sqlstate '22023' using message='Select a valid verification section.';end if;
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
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
  if v.phase='working' then
   if v.owner_id=uid and v.client_id=p_client and lower(btrim(v.verifier))=lower(btrim(p_verifier)) then
    update mobile_picking_private.verifications set last_seen=now() where branch=p_branch and movement_date=p_date and category=p_category;
    return mobile_picking_private.verification_blind(v);end if;
   raise sqlstate 'PT409' using message='This section is reserved by another verifier.';
  end if;
  if v.phase='completed' then raise sqlstate 'PT409' using message='Scanning is already completed for this section.';end if;
  if p_date<>((now() at time zone 'Asia/Dubai')+interval '3 hours')::date then
   raise sqlstate 'PT409' using message='Only current-cycle sections can start verification.';end if;
  snap:=mobile_picking_private.verification_snapshot(p_branch,p_date,p_category);
  if exists(select 1 from jsonb_array_elements(snap->'items') x where lower(btrim(x->>'prepared_by'))=lower(btrim(p_verifier))) then
   raise sqlstate 'PT409' using message='A different person must verify this section.';end if;
  select coalesce(jsonb_agg(jsonb_build_object('item_code',x->>'item_code','name',x->>'description','barcodes',
    coalesce((select jsonb_agg(distinct alias) from (
      select d.barcode::text alias from public.daily_order d where d.branch=p_branch and d.run_date=p_date and d.item_code=x->>'item_code'
      union all select a from public.item_report r cross join lateral jsonb_array_elements_text(case when jsonb_typeof(r.all_barcode)='array' then r.all_barcode else jsonb_build_array(r.all_barcode) end) a where r.item_code=x->>'item_code'
    ) aliases where nullif(btrim(alias),'') is not null),'[]')) order by x->>'item_code'),'[]') into v_catalog from jsonb_array_elements(snap->'items') x;
  insert into mobile_picking_private.verifications as old(branch,movement_date,category,phase,owner_id,client_id,claim_id,verifier,generation,last_seen,source_hash,snapshot,catalog)
   values(p_branch,p_date,p_category,'working',uid,p_client,gen_random_uuid(),btrim(p_verifier),1,now(),snap->>'hash',snap->'items',v_catalog)
   on conflict(branch,movement_date,category) do update set phase='working',owner_id=uid,client_id=p_client,claim_id=gen_random_uuid(),
    verifier=btrim(p_verifier),generation=old.generation+1,revision=old.revision+1,last_seen=now(),completed_at=null,source_hash=snap->>'hash',snapshot=snap->'items',catalog=v_catalog,
    counts=case when old.source_hash=snap->>'hash' then old.counts else '[]'::jsonb end,review='pending',approved_hash=null
   returning * into v;
  return mobile_picking_private.verification_blind(v);
 end if;
 if v.phase is distinct from 'working' or v.owner_id is distinct from uid or v.client_id is distinct from p_client
  or v.claim_id is distinct from p_claim or v.generation is distinct from p_generation then
  raise sqlstate 'PT409' using message='Verification ownership changed. Keep local work and contact Store.';end if;
 if p_action='heartbeat' then
  update mobile_picking_private.verifications set last_seen=now() where branch=p_branch and movement_date=p_date and category=p_category;
  return jsonb_build_object('phase','working');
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
 snap:=mobile_picking_private.verification_snapshot(p_branch,p_date,p_category);
 if snap->>'hash'<>v.source_hash then raise sqlstate 'PT409' using message='Prepared results changed. Contact Store before continuing.';end if;
 has_diff:=exists(select 1 from jsonb_array_elements(v.snapshot) x where (x->>'qty')::numeric<>
  coalesce((select (c->>'qty')::numeric from jsonb_array_elements(p_counts) c where c->>'item_code'=x->>'item_code'),0));
 insert into mobile_picking_private.verification_audit(branch,movement_date,category,actor,action,evidence)
  values(p_branch,p_date,p_category,uid,p_action,jsonb_build_object('generation',v.generation,'verifier',v.verifier,'snapshot',v.snapshot,'counts',p_counts));
 update mobile_picking_private.verifications set counts=p_counts,phase=case when p_action='finish' then 'completed' else 'available' end,
  completed_at=case when p_action='finish' then now() end,review=case when p_action='finish' and not has_diff then 'matched' else 'pending' end,
  approved_hash=case when p_action='finish' and not has_diff then v.source_hash end,claim_id=null,revision=revision+1
  where branch=p_branch and movement_date=p_date and category=p_category;
 -- Deliberately identical blind response for matched and mismatched counts.
 response:=jsonb_build_object('received',true,'phase',case when p_action='finish' then 'completed' else 'available' end);
 insert into mobile_picking_private.verification_operations values(p_request,uid,payload,response,now());
 return response;
end $$;
create or replace function public.mobile_pick_transfer_export(p_branch text,p_date date,p_category text) returns jsonb
 language plpgsql stable security definer set search_path='' as $$
declare s jsonb;v mobile_picking_private.verifications;
begin
 s:=mobile_picking_private.verification_snapshot(p_branch,p_date,p_category);
 select * into v from mobile_picking_private.verifications where branch=p_branch and movement_date=p_date and category=p_category;
 if v.phase is distinct from 'completed' or v.review not in ('matched','approved') or v.approved_hash is distinct from s->>'hash' then
  raise sqlstate 'PT409' using message='Complete verification scanning and Store review before exporting this section.';end if;
 return s->'export';
end $$;
-- Logical changes invalidate verification; lease/status-only changes do not.
create function mobile_picking_private.verification_invalidate() returns trigger language plpgsql security definer set search_path='' as $$
begin
 update mobile_picking_private.verifications set phase='stale',review='pending',approved_hash=null,claim_id=null,revision=revision+1
 where branch=new.branch and movement_date=new.movement_date and category=new.category and phase<>'stale';
 return new;
end $$;
create trigger verification_source_changed after update of qty,expected_qty,not_found,barcode_unreadable,store_corrected_at on mobile_picking_private.lines
 for each row when(old.status in ('submitted','reconciled') and
 (old.qty,old.expected_qty,old.not_found,old.barcode_unreadable,old.store_corrected_at) is distinct from
 (new.qty,new.expected_qty,new.not_found,new.barcode_unreadable,new.store_corrected_at)) execute function mobile_picking_private.verification_invalidate();
create or replace function public.store_pick_monitor(p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare base jsonb;rows jsonb;
begin
 base:=mobile_picking_private.monitor_before_verification(p_date);
 select coalesce(jsonb_agg(b||jsonb_build_object('sections',(
  select jsonb_agg(s||jsonb_build_object('verification',jsonb_build_object('phase',coalesce(v.phase,'available'),
   'verifier',coalesce(v.verifier,''),'review',coalesce(v.review,'pending'),'revision',coalesce(v.revision,0),
   'generation',coalesce(v.generation,0),'last_seen',v.last_seen,'export_allowed',
   coalesce(v.phase='completed' and v.review in ('matched','approved'),false))))
  from jsonb_array_elements(b->'sections') s left join mobile_picking_private.verifications v
   on v.branch=b->>'branch' and v.movement_date=p_date and v.category=s->>'category'))),'[]') into rows
 from jsonb_array_elements(base->'branches') b;
 return base||jsonb_build_object('branches',rows);
end $$;
create function public.store_verify_review(p_branch text,p_date date,p_category text,p_action text default 'read',
 p_revision bigint default null,p_hash text default null,p_request uuid default null,p_note text default '',p_handoff boolean default false)
 returns jsonb language plpgsql security definer set search_path='' set statement_timeout='20s' set lock_timeout='5s' as $$
declare uid uuid:=mobile_picking_private.assert_picker();v mobile_picking_private.verifications;s jsonb;payload jsonb;op mobile_picking_private.verification_operations;response jsonb;
begin
 if p_action not in ('read','approve','disconnect') or p_action is null then raise sqlstate '22023' using message='Invalid review action.';end if;
 perform pg_advisory_xact_lock(hashtextextended('mobile-category:'||p_date||':'||p_branch||':'||p_category,0));
 payload:=jsonb_build_array('review',p_branch,p_date,p_category,p_action,p_revision,p_hash,p_note,p_handoff);
 if p_request is not null then
  select * into op from mobile_picking_private.verification_operations where request_id=p_request;
  if found then
   if op.owner_id<>uid or op.payload<>payload then raise sqlstate 'PT409' using message='Request ID already used.';end if;
   return op.response;
  end if;
 end if;
 select * into v from mobile_picking_private.verifications where branch=p_branch and movement_date=p_date and category=p_category for update;
 if not found then return jsonb_build_object('phase','available','items','[]'::jsonb);end if;
 if p_action='disconnect' then
  if v.phase<>'working' or v.last_seen>now()-interval '120 seconds' or v.revision is distinct from p_revision
   or not coalesce(p_handoff,false) or length(btrim(p_note)) not between 5 and 500 or p_request is null then
   raise sqlstate 'PT409' using message='Confirm physical handoff after this verifier loses connection. Refresh first.';end if;
  update mobile_picking_private.verifications set phase='available',claim_id=null,generation=generation+1,revision=revision+1
   where branch=p_branch and movement_date=p_date and category=p_category;
 else
  if p_action='read' and v.phase='working' then
   return jsonb_build_object('phase',v.phase,'review',v.review,'revision',v.revision,'verifier',v.verifier,'last_seen',v.last_seen,'items',v.snapshot,'counts',v.counts);
  end if;
  s:=mobile_picking_private.verification_snapshot(p_branch,p_date,p_category);
  if p_action='read' then
   return jsonb_build_object('phase',v.phase,'review',v.review,'revision',v.revision,'hash',s->>'hash',
    'verifier',v.verifier,'last_seen',v.last_seen,'completed_at',v.completed_at,'items',s->'items','counts',v.counts,
    'original_items',v.snapshot,'source_changed',v.source_hash is distinct from s->>'hash');
  end if;
  if v.completed_at is null or v.phase not in ('completed','stale') or v.revision is distinct from p_revision
   or p_hash is distinct from s->>'hash' or length(btrim(p_note)) not between 5 and 500 or p_request is null then
   raise sqlstate 'PT409' using message='Refresh the completed scan and review all differences before approval.';end if;
  update mobile_picking_private.verifications set phase='completed',review='approved',approved_hash=s->>'hash',approved_by=uid,approved_at=now(),
   review_note=p_note,revision=revision+1 where branch=p_branch and movement_date=p_date and category=p_category;
 end if;
 response:=jsonb_build_object('received',true);
 insert into mobile_picking_private.verification_audit(branch,movement_date,category,actor,action,evidence)
  values(p_branch,p_date,p_category,uid,p_action,jsonb_build_object('request',payload,'original',v.snapshot,'current',s,'counts',v.counts,'verifier',v.verifier));
 insert into mobile_picking_private.verification_operations values(p_request,uid,payload,response,now());
 return response;
end $$;
revoke all on function mobile_picking_private.verification_notify(),mobile_picking_private.transfer_before_verification(text,date,text),
 mobile_picking_private.monitor_before_verification(date),mobile_picking_private.verification_snapshot(text,date,text),
 mobile_picking_private.verification_blind(mobile_picking_private.verifications),mobile_picking_private.verification_invalidate() from public,anon,authenticated;
revoke all on function public.mobile_verify_directory(date),public.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb),
 public.store_verify_review(text,date,text,text,bigint,text,uuid,text,boolean) from public,anon;
grant execute on function public.mobile_verify_directory(date),public.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb),
 public.store_verify_review(text,date,text,text,bigint,text,uuid,text,boolean) to authenticated;
-- Reuse date-scoped Realtime; private heartbeat writes are never broadcast.
do $publication$ begin
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mobile_pick_verification_status') then
  alter publication supabase_realtime add table public.mobile_pick_verification_status;
 end if;
end $publication$;
