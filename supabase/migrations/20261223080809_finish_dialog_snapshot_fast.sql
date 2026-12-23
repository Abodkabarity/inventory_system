set local lock_timeout='5s';
set local statement_timeout='30s';

-- The dialog needs one branch, not two independent order/catalog scans.
-- Preserve every existing signature and source hash; select the same daily-order
-- classification with indexed branch/date/SKU joins instead of materializing
-- every daily-order product belonging to that branch.
create or replace function mobile_picking_private.export_finish_snapshot(p_branch text,p_date date)
returns table(branch text,scope text,products bigint,source_hash text,items jsonb)
language sql stable set search_path='' as $$
 with orders as materialized(
  select m.branch,m.item_code,min(m.store_item_classifications)classification,
   jsonb_agg(jsonb_build_array(m.id,m.qty,m.store_item_classifications)order by m.id)raw_source
  from public.product_movement_history m
  where m.movement_date=p_date and m.movement_type='daily_order'and(p_branch is null or m.branch=p_branch)
   and(p_branch is not null or exists(select 1 from mobile_picking_private.export_section_finishes f
    where f.branch=m.branch and f.movement_date=p_date))
  group by m.branch,m.item_code having sum(greatest(m.qty,0))>0
 ),apg as materialized(
  select a.item_code,bool_or(upper(btrim(a.storage_condition))='FRIDGE')fridge
  from public.item_report_apg a where exists(select 1 from orders o where o.item_code=a.item_code)
  group by a.item_code
 ),classified as materialized(
  select o.branch,o.item_code,
   case when lower(coalesce(nullif(btrim(d.store_item_classifications),''),o.classification,''))like'%general%'
    then 'General'else 'Medicine'end category,
   coalesce(pin.is_fridge,upper(nullif(btrim(m.storage_condition),''))='FRIDGE',a.fridge,false)fridge,
   md5(jsonb_build_array(o.raw_source,d.store_item_classifications)::text)source_hash
  from orders o
  left join public.daily_order d on d.branch=o.branch and d.run_date=p_date and d.item_code=o.item_code
  left join public.item_report m on m.item_code=o.item_code
  left join apg a on a.item_code=o.item_code
  left join mobile_picking_private.export_storage_scopes pin on pin.branch=o.branch and pin.movement_date=p_date and pin.item_code=o.item_code
 ),entries as materialized(
  select c.branch,case when c.fridge then 'Fridge'else c.category end scope,c.item_code,c.category,
   l.id line_id,mobile_picking_private.export_finish_line_hash(l)line_hash,c.source_hash
  from classified c left join mobile_picking_private.lines l
   on l.branch=c.branch and l.movement_date=p_date and l.item_code=c.item_code and l.category=c.category and l.status<>'released'
 )
 select e.branch,e.scope,count(*),md5(jsonb_agg(jsonb_build_array(e.item_code,e.category,e.line_id,e.line_hash,e.source_hash)order by e.item_code)::text),
  jsonb_agg(jsonb_build_object('line_id',e.line_id,'line_hash',e.line_hash,'source_hash',e.source_hash)order by e.item_code)
 from entries e group by e.branch,e.scope
$$;

-- Carry a small, fenced finish menu in the existing monitor response. Opening
-- the dialog performs no extra network request and loads no product/batch list.
create function mobile_picking_private.export_finish_summary_guard(p_branch jsonb,p_source text)
returns text language sql immutable set search_path='' as $$
 select md5(jsonb_build_array(p_source,p_branch->'export_groups',p_branch->'export_scopes',p_branch->'export_partition_hash',
  (select jsonb_agg(jsonb_build_array(s->>'category',s->'required',s->'uploaded',s->'revision',
   s->'verification'->'revision',s->'verification'->'generation',s->'verification'->'phase',
   s->'verification'->'review',s->'verification'->'export_allowed')order by s->>'category')
   from jsonb_array_elements(p_branch->'sections')s))::text)
$$;
revoke all on function mobile_picking_private.export_finish_summary_guard(jsonb,text)from public,anon,authenticated,service_role;

do $$
declare body text;needle text;
begin
 body:=pg_get_functiondef('mobile_picking_private.monitor_before_section_finishes(date)'::regprocedure);
 needle:='b||jsonb_build_object(''export_scopes'',jsonb_build_object(';
 if position(needle in body)=0 then raise exception 'Unexpected export-scope monitor';end if;
 if position('select l.branch,l.category,'in body)=0 then raise exception 'Unexpected monitor partition source';end if;
 body:=replace(body,'select l.branch,l.category,','select l.branch,l.category,l.item_code,l.revision,l.qty,l.expected_qty,l.status,l.not_found,l.barcode_unreadable,');
 body:=replace(body,needle,'b||jsonb_build_object(''export_groups'',jsonb_build_object(
  ''General'',coalesce((select sum(c.ambient)from counts c where c.branch=b->>''branch''and c.category=''General''),0),
  ''Medicine'',coalesce((select sum(c.ambient)from counts c where c.branch=b->>''branch''and c.category=''Medicine''),0),
  ''Fridge'',coalesce((select sum(c.fridge)from counts c where c.branch=b->>''branch''),0)),
  ''export_partition_hash'',(select md5(jsonb_agg(jsonb_build_array(c.item_code,c.category,c.fridge,c.revision,c.qty,c.expected_qty,c.status,c.not_found,c.barcode_unreadable)
   order by c.item_code,c.category)::text)from classified c where c.branch=b->>''branch''),
  ''export_scopes'',jsonb_build_object(');
 execute body;
end $$;

-- Extend only the final monitor result, preserving its source/readiness and
-- per-scope finished validation. Order-source guards are aggregated once/date.
do $$
declare body text;needle text;
begin
 body:=pg_get_functiondef('public.store_pick_monitor_export_scopes(date)'::regprocedure);
 body:=replace(body,'then return base;end if;','then branches:=base->''branches'';else');
 needle:=' return jsonb_set(base,''{branches}'',branches);';
 if position(needle in body)=0 then raise exception 'Unexpected finished-section monitor';end if;
 body:=replace(body,needle,' end if;
 with sources as materialized(
  select m.branch,md5(jsonb_agg(jsonb_build_array(m.id,m.item_code,m.qty,m.store_item_classifications)order by m.id)::text)hash
  from public.product_movement_history m where m.movement_date=p_date and m.movement_type=''daily_order''group by m.branch
 )
 select coalesce(jsonb_agg(b||jsonb_build_object(''finish_sections'',(
  select coalesce(jsonb_agg(jsonb_build_object(''scope'',g.key,''products'',g.value,''ready'',coalesce((b->''export_scopes''->>g.key)::boolean,false),
   ''finished'',coalesce((old->>''finished'')::boolean,b->>''finished_at''is not null),
   ''signature'',''summary:''||mobile_picking_private.export_finish_summary_guard(b,source.hash))
   order by case g.key when ''General''then 0 when ''Medicine''then 1 else 2 end),''[]''::jsonb)
  from jsonb_each(b->''export_groups'')g
  left join lateral(select x from jsonb_array_elements(coalesce(b->''finish_sections'',''[]''::jsonb))x where x->>''scope''=g.key)prior(old)on true
  where(g.value::text)::numeric>0
  ))order by n),''[]''::jsonb)into branches
 from jsonb_array_elements(branches)with ordinality x(b,n)left join sources source on source.branch=b->>''branch'';
 return jsonb_set(base,''{branches}'',branches);');
 execute body;
end $$;

-- Older clients still submit exact detailed signatures. New clients submit the
-- monitor guard; current readiness and original verified-export source checks
-- are checked under the same canonical category locks at confirmation time.
do $$
declare body text;needle text;
begin
 body:=pg_get_functiondef('public.store_pick_finish_sections(text,date,text[],jsonb)'::regprocedure);
 needle:=' states:=mobile_picking_private.export_finish_state(p_branch,p_date,b);';
 if position(needle in body)=0 then raise exception 'Unexpected finish confirmation';end if;
 body:=overlay(body placing ' if p_expected?''_summary''then
   if p_expected->>''_summary''is distinct from mobile_picking_private.export_finish_summary_guard(b,(
    select md5(jsonb_agg(jsonb_build_array(m.id,m.item_code,m.qty,m.store_item_classifications)order by m.id)::text)
    from public.product_movement_history m where m.branch=p_branch and m.movement_date=p_date and m.movement_type=''daily_order''))then
    raise sqlstate ''PT409''using message=''Section details changed. Reload sections and check again.'';end if;
   perform mobile_picking_private.scoped_export_base(p_branch,p_date,chosen)from unnest(p_sections)chosen;
  end if;'||chr(10)||needle from position(needle in body)for length(needle));
 needle:='if s->>''signature''is distinct from p_expected->>(s->>''scope'')then';
 if position(needle in body)=0 then raise exception 'Unexpected finish signature validation';end if;
 body:=replace(body,needle,'if not coalesce(p_expected?''_summary'',false)and s->>''signature''is distinct from p_expected->>(s->>''scope'')then');
 execute body;
end $$;
notify pgrst,'reload schema';
