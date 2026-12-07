-- Isolated prepared results. No source table/RLS/job is changed.
create schema if not exists upp_tibah_refill_private;
revoke all on schema upp_tibah_refill_private from public,anon;
grant usage on schema upp_tibah_refill_private to authenticated;

create table upp_tibah_refill_private.generations(
  id uuid primary key default gen_random_uuid(),built_at timestamptz not null default clock_timestamp(),
  as_of date not null,created_by uuid not null,summary jsonb not null default '{}',sources jsonb not null default '{}',
  ready boolean not null default false
);
create table upp_tibah_refill_private.rows(
  generation uuid not null references upp_tibah_refill_private.generations(id) on delete cascade,
  item_code text not null,payload jsonb not null,primary key(generation,item_code)
);
create table upp_tibah_refill_private.active(singleton boolean primary key default true check(singleton),
  generation uuid not null references upp_tibah_refill_private.generations(id));
alter table upp_tibah_refill_private.generations enable row level security;
alter table upp_tibah_refill_private.rows enable row level security;
alter table upp_tibah_refill_private.active enable row level security;

create function upp_tibah_refill_private.calculate(p jsonb)
returns jsonb language sql immutable security invoker set search_path=pg_catalog,public as $$
with v as (
 select (p->>'tibah_sales')::numeric c,(p->>'disbursements')::numeric d,(p->>'tibah_mrn')::numeric e,
        (p->>'dvn_from_apg')::numeric f,(p->>'total_sales_qty')::numeric sp,(p->>'total_mrn_qty')::numeric q,
        (p->>'unit_cost')::numeric cost
), ratios as (
 select *,least(c,d) minimum,f/nullif(least(c,d),0) h,q/nullif(sp,0) r,
   trunc(least(c,d)-f) i,trunc(c-f) l from v
)
select p || jsonb_build_object(
 'total_value',(cost*(e+f))::text,'supply_from_apg_pct',h::text,
 'total_pending_supply',i::text,'tibah_sales_vs_apg',(minimum/nullif(sp,0))::text,
 -- Excel ROUNDDOWN uses binary arithmetic rounded to 15 significant digits.
 -- float8 -> numeric performs that 15-digit conversion before truncation.
 -- Keep the original expression order; algebraic simplification changes edge results.
 'actual_pending_qty',least(coalesce(trunc(((q::double precision/nullif(sp::double precision,0)
   - f::double precision/nullif(minimum::double precision,0))*minimum::double precision)::numeric),0),i)::text,
 'total_pending_supply_2',l::text,
 'actual_pending_qty_2',least(coalesce(trunc(((q::double precision/nullif(sp::double precision,0)
   - f::double precision/nullif(c::double precision,0))*c::double precision)::numeric),0),l)::text,
 'shortage_qty',greatest(sp-q,0)::text,'fulfillment_pct',r::text
) from ratios;
$$;

create function upp_tibah_refill_private.prepare(p_force boolean default false)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public set work_mem='32MB' as $$
declare
  g upp_tibah_refill_private.generations;v_day date:=(statement_timestamp() at time zone 'Asia/Dubai')::date;
  v_sources jsonb;v_summary jsonb;v_count integer;
begin
  if not p_force then
    select b.* into g from upp_tibah_refill_private.active a join upp_tibah_refill_private.generations b on b.id=a.generation
      where b.ready and b.as_of=v_day and b.built_at>clock_timestamp()-interval '60 seconds';
    if found then return to_jsonb(g);end if;
  end if;
  if not pg_try_advisory_xact_lock(hashtextextended('upp_tibah_refill_build',0)) then
    raise exception 'Another refill refresh is running. Please retry shortly.' using errcode='PT409';
  end if;
  insert into upp_tibah_refill_private.generations(as_of,created_by) values(v_day,auth.uid()) returning * into g;
  -- One SQL statement pins all source aggregates to the same MVCC snapshot.
  with catalog as materialized (
    select c.* from public.item_report_apg c
    where nullif(btrim(c.item_code),'') is not null and
      lower(btrim(coalesce(c.is_block,''))) not in ('checked','true','1','yes','block','blocked')
  ), link as materialized (
    select distinct on(lower(drug_code)) lower(drug_code) drug,apg_item_code,source_row
    from public."upp index doh" order by lower(drug_code),source_row
  ), item_link as materialized (
    select distinct on(lower(apg_item_code)) lower(apg_item_code) item,lower(drug_code) drug
    from public."upp index doh" order by lower(apg_item_code),source_row
  ), item_codes as materialized (
    select apg_item_code item,jsonb_agg(drug_code order by source_row) drugs from public."upp index doh" group by apg_item_code
  ), current_doh as materialized (
    select distinct on(c.item_code) c.item_code,d.upp_scope,
      d.included_in_thiqa_abm_other_than_1_7_drug_formulary included_thiqa,d.included_in_basic_drug_formulary included_basic
    from catalog c join public."UPP_drugs" d on lower(d.drug_code)=lower(c.haad_code)
    order by c.item_code,d.source_row
  ), sales as materialized (
    select l.apg_item_code item,sum(s.qty) qty,
      sum(s.qty) filter(where lower(s.branch)='tibah- main' and s.company_id=13) tibah,
      count(*) n,min(s.claimed_date::date) first_date,max(s.claimed_date::date) last_date
    from public.sales_upp s left join link l on l.drug=lower(s.activity_code_on_invoice)
    group by l.apg_item_code
  ), mrn as materialized (
    select l.apg_item_code item,
      sum(m.total_qty) filter(where left(lower(m.vendor),5)='rafed') qty,
      sum(m.total_qty) filter(where m.company_id=13 and lower(m.warehouse)='tibah- main') tibah,
      sum(m.total_qty) filter(where left(lower(m.vendor),5)='rafed' and v_day-m.mrn_date<10) recent,
      count(*) n,count(*) filter(where left(lower(m.vendor),5)='rafed') rafed_rows,
      min(m.mrn_date) first_date,max(m.mrn_date) last_date,
      count(*) filter(where m.company_id=13) tibah_rows,
      count(*) filter(where lower(m.status)='pending') pending_rows
    from public.mrn_rafed m left join item_link il on il.item=lower(m.item_code)
    left join link l on l.drug=il.drug
    where lower(m.status) in ('approved','pending') group by l.apg_item_code
  ), disbursements as materialized (
    select l.apg_item_code item,sum(d.total_quantity) qty,count(*) n
    from public."UPP_all_disbursements" d left join link l on l.drug=lower(d.product_identifier)
    where lower(d.facility_identifier)='pf1016' group by l.apg_item_code
  ), dvn as materialized (
    select item_code item,sum(qty) qty,count(*) n,min(dvn_date) first_date,max(dvn_date) last_date
    from public.delivery_note_upp where company_id=3 and customer_id=1425 group by item_code
  ), assembled as (
    select c.item_code,jsonb_build_object(
      'item_code',c.item_code,'item_name',c.item_name,'tibah_sales',coalesce(s.tibah,0)::text,
      'disbursements',coalesce(d.qty,0)::text,'tibah_mrn',coalesce(m.tibah,0)::text,
      'dvn_from_apg',coalesce(v.qty,0)::text,'unit_cost',c.reference_metric::text,
      'rafed_last_week',coalesce(m.recent,0)::text,'total_sales_qty',coalesce(s.qty,0)::text,
      'total_mrn_qty',coalesce(m.qty,0)::text,'upp_scope',coalesce(h.upp_scope,''),
      'included_thiqa',coalesce(h.included_thiqa,''),'included_basic',coalesce(h.included_basic,''),
      'category',c.category,'sub_category',c.sub_category,'supplier',c.supplier,'barcode',c.barcode,
      'store_classification',c.store_classification,'current_drug_code',c.haad_code,
      'index_drug_codes',coalesce(ic.drugs,'[]'),
      'has_activity',coalesce(s.n,0)>0 or coalesce(m.rafed_rows,0)>0 or coalesce(d.n,0)>0 or coalesce(v.n,0)>0,
      'has_index',ic.item is not null,
      'missing_doh',h.item_code is null,'missing_cost',c.reference_metric is null
    ) inputs
    from catalog c left join sales s on s.item=c.item_code left join mrn m on m.item=c.item_code
    left join disbursements d on d.item=c.item_code left join dvn v on v.item=c.item_code
    left join current_doh h on h.item_code=c.item_code
    left join item_codes ic on ic.item=c.item_code
  ), inserted as (
    insert into upp_tibah_refill_private.rows(generation,item_code,payload)
      select g.id,item_code,upp_tibah_refill_private.calculate(inputs) from assembled returning item_code
  )
  select jsonb_build_object(
    'sales_rows',(select sum(n) from sales),'sales_from',(select min(first_date) from sales),
    'sales_through',(select max(last_date) from sales),'unmapped_sales_rows',(select coalesce(sum(n),0) from sales where item is null),
    'mrn_rows',(select sum(n) from mrn),'mrn_from',(select min(first_date) from mrn),'mrn_through',(select max(last_date) from mrn),
    'tibah_mrn_rows',(select sum(tibah_rows) from mrn),'pending_mrn_rows',(select sum(pending_rows) from mrn),
    'unmapped_mrn_rows',(select coalesce(sum(rafed_rows),0) from mrn where item is null),
    'disbursement_rows',(select sum(n) from disbursements),'unmapped_disbursement_rows',(select coalesce(sum(n),0) from disbursements where item is null),
    'dvn_rows',(select sum(n) from dvn),'dvn_from',(select min(first_date) from dvn),'dvn_through',(select max(last_date) from dvn),
    'doh_release_date',(select max(release_date) from public."UPP_drugs"),'doh_effective_date',(select max(effective_date) from public."UPP_drugs"),
    'catalog_updated_at',(select max(created_at) from catalog),'unblocked_products',(select count(*) from inserted),
    'ambiguous_index_drugs',(select count(*) from (select lower(drug_code) from public."upp index doh" group by lower(drug_code) having count(distinct apg_item_code)>1) q)
  ) into v_sources;
  select count(*),jsonb_build_object('total',count(*),
    'with_activity',count(*) filter(where (payload->>'has_activity')::boolean),
    'positive_pending',count(*) filter(where (payload->>'actual_pending_qty')::numeric>0),
    'positive_pending_2',count(*) filter(where (payload->>'actual_pending_qty_2')::numeric>0),
    'actual_pending_qty',sum((payload->>'actual_pending_qty')::numeric)::text,
    'actual_pending_qty_2',sum((payload->>'actual_pending_qty_2')::numeric)::text,
    'total_value',sum((payload->>'total_value')::numeric)::text)
    into v_count,v_summary from upp_tibah_refill_private.rows where generation=g.id;
  if v_count=0 then raise exception 'No unblocked catalog products are available.' using errcode='22023';end if;
  update upp_tibah_refill_private.generations set ready=true,summary=v_summary,sources=v_sources where id=g.id returning * into g;
  insert into upp_tibah_refill_private.active(singleton,generation) values(true,g.id)
    on conflict(singleton) do update set generation=excluded.generation;
  -- Retain pinned snapshots during client loads and report exports.
  delete from upp_tibah_refill_private.generations where id<>g.id and built_at<clock_timestamp()-interval '1 day';
  return to_jsonb(g);
end;
$$;

create function upp_tibah_refill_private.workspace(action text,p jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare g upp_tibah_refill_private.generations;v_rows jsonb;v_after text:=coalesce(p->>'after','');v_limit integer:=coalesce((p->>'limit')::integer,5000);
begin
  if auth.uid() is null or public.item_tracker_my_role() is distinct from 'inventory' then
    raise exception 'Active Inventory access is required.' using errcode='42501';end if;
  case action
  when 'prepare' then return upp_tibah_refill_private.prepare(coalesce((p->>'force')::boolean,false));
  when 'page' then
    if v_limit not between 1 and 5000 then raise exception 'Invalid refill batch size.' using errcode='22023';end if;
    select * into g from upp_tibah_refill_private.generations where id=(p->>'generation')::uuid and ready;
    if not found then raise exception 'Refill results expired. Please reload.' using errcode='PT409';end if;
    select coalesce(jsonb_agg(payload order by item_code),'[]') into v_rows from (
      select item_code,payload from upp_tibah_refill_private.rows where generation=g.id and item_code>v_after order by item_code limit v_limit
    ) q;
    return jsonb_build_object('generation',g.id,'total',(g.summary->>'total')::integer,'rows',v_rows);
  else raise exception 'Unknown refill action.' using errcode='22023';
  end case;
end;
$$;
revoke all on all tables in schema upp_tibah_refill_private from public,anon,authenticated;
revoke all on all functions in schema upp_tibah_refill_private from public,anon,authenticated;
grant execute on function upp_tibah_refill_private.workspace(text,jsonb) to authenticated;
create function public.upp_tibah_refill_workspace(p_action text,p_payload jsonb default '{}')
returns jsonb language sql security invoker set search_path=pg_catalog,public
as $$ select upp_tibah_refill_private.workspace(p_action,p_payload);$$;
revoke all on function public.upp_tibah_refill_workspace(text,jsonb) from public,anon;
grant execute on function public.upp_tibah_refill_workspace(text,jsonb) to authenticated;
notify pgrst,'reload schema';

-- Only preparation receives extra headroom as the sales archive grows; normal
-- page reads and application role/global timeout settings stay unchanged.
create function public.prepare_upp_tibah_refill(p_force boolean default false)
returns jsonb language sql security invoker set search_path=pg_catalog,public set statement_timeout='30s'
as $$ select upp_tibah_refill_private.workspace('prepare',jsonb_build_object('force',p_force));$$;
revoke all on function public.prepare_upp_tibah_refill(boolean) from public,anon;
grant execute on function public.prepare_upp_tibah_refill(boolean) to authenticated;
notify pgrst,'reload schema';
