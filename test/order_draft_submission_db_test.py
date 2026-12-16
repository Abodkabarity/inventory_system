"""Run the submission migration in unique disposable schemas, never real orders."""
import sys, os, uuid, json, threading, time
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import psycopg
from order_submission_trigger_fixture import install,assert_isolated

ROOT=Path(__file__).resolve().parents[1]
SOURCE='order_submit_test_'+uuid.uuid4().hex[:12]
PRIVATE=SOURCE+'_private'
ACTOR=str(uuid.uuid4());OTHER=str(uuid.uuid4())
MIGRATION=ROOT/'supabase/migrations/20261211134413_order_draft_atomic_submission.sql'
REPAIR=ROOT/'supabase/migrations/20261211173749_submit_legacy_trigger_search_path.sql'
OUT=ROOT/'outputs/order_draft_submission_fix_20261211'
OUT.mkdir(parents=True,exist_ok=True)
checks=[]
trigger_evidence=[]
def connect():
 host=os.environ['SUPABASE_DB_HOST'];user=os.environ['SUPABASE_DB_USER']
 if 'rzvxjkbraufqbfhvftcy' not in host and 'rzvxjkbraufqbfhvftcy' not in user:
  raise ValueError('Unexpected database project')
 return psycopg.connect(host=host,port=os.environ.get('SUPABASE_DB_PORT','5432'),
  dbname=os.environ.get('SUPABASE_DB_NAME','postgres'),user=user,
  password=os.environ['SUPABASE_DB_PASSWORD'],sslmode='require',
  connect_timeout=15,autocommit=True)
def auth(c,actor=ACTOR):
 c.execute("select set_config('request.jwt.claim.sub',%s,false)",(actor,))
 c.execute('set role authenticated')
def ok(name):checks.append(name);print('PASS '+name,flush=True)
def error(fn,code):
 try:fn()
 except psycopg.Error as e:assert e.sqlstate==code,(e.sqlstate,str(e))
 else:raise AssertionError('Expected '+code)
def snapshot(c,branch='A'):
 return c.execute(f'select {SOURCE}.get_order_submission_drafts(%s,%s)',(DAY,branch)).fetchone()[0]
def submit(c,s=None,branch='A',req=None):
 s=s or snapshot(c,branch)
 return c.execute(f'select {SOURCE}.submit_order_saved_drafts(%s,%s,%s,%s)',(DAY,branch,s['review_token'],req or str(uuid.uuid4()))).fetchone()[0]
def draft(c,branch='A',code='ZERO',old=1,new=0,apply=False):
 c.execute(f'''insert into {SOURCE}.order_edits_draft(run_date,branch_name,item_code,item_name,old_qty,new_qty,reason,apply_max_adj)
 values(%s,%s,%s,%s,%s,%s,'Saved reason',%s) on conflict(run_date,branch_name,item_code) do update set new_qty=excluded.new_qty,updated_at=clock_timestamp()''',(DAY,branch,code,code,old,new,apply))
def fixture(c,branch,codes=('ZERO','MORE')):
 c.execute(f"insert into {SOURCE}.branches values(%s,true,array[btrim(to_char(%s::date,'Day'))],'Zone') on conflict do nothing",(branch,DAY))
 for code in codes:
  c.execute(f"insert into {SOURCE}.daily_order values(%s,%s,%s,'1',1,10) on conflict do nothing",(DAY,branch,code))
def digest(c):
 return c.execute(f"select jsonb_build_object('edits',(select jsonb_agg(e order by item_code) from {SOURCE}.order_edits e),'source',(select jsonb_agg(d order by branch,item_code) from {SOURCE}.daily_order d),'submissions',(select jsonb_agg(s order by branch_name) from {SOURCE}.order_submissions s),'max',(select jsonb_agg(m order by item_code) from {SOURCE}.max_adj m),'drafts',(select jsonb_agg(d order by id) from {SOURCE}.order_edits_draft d),'receipts',(select count(*) from {PRIVATE}.receipts),'movements',(select jsonb_agg(m order by id) from {SOURCE}.product_movement_history m),'monitor',(select jsonb_agg(m order by branch,category) from {SOURCE}.mobile_pick_monitor_status m),'completion',(select jsonb_agg(m order by branch) from {SOURCE}.mobile_pick_branch_completion m),'signals',(select jsonb_agg(to_jsonb(m) order by to_jsonb(m)::text) from {SOURCE}_mobile.reservation_signals m))").fetchone()[0]
def main():
 global DAY
 c=connect()
 try:
  DAY=c.execute("select case when (now() at time zone 'Asia/Dubai')::time>='21:00' then (now() at time zone 'Asia/Dubai')::date+1 else (now() at time zone 'Asia/Dubai')::date end").fetchone()[0]
  c.execute(f'''create schema {SOURCE};grant usage on schema {SOURCE} to authenticated,anon;
   create table {SOURCE}.app_users(user_id uuid primary key,is_active bool,role text,branch_name text);
   create table {SOURCE}.branches(branch_name text primary key,is_active bool,order_days text[],zone text);
   create table {SOURCE}.daily_order_job_state(run_date date primary key,phase text,updated_at timestamptz default now());
   create table {SOURCE}.daily_order(run_date date,branch text,item_code text,final_reorder_qty_store_stock_gt_0 text,total_final_reorder_today numeric,demand_for_30_days numeric,unique(run_date,branch,item_code));
   create table {SOURCE}.order_edits(id uuid default gen_random_uuid(),run_date date,branch_name text,item_code text,item_name text,old_qty int,new_qty int,reason text,zone text,created_at timestamptz default now(),updated_at timestamptz default now(),updated_by uuid,unique(run_date,branch_name,item_code));
   create table {SOURCE}.order_edits_draft(id bigint generated always as identity primary key,run_date date,branch_name text,item_code text,item_name text,old_qty numeric,new_qty numeric,reason text,apply_max_adj bool default false,status text default 'draft',created_at timestamptz default now(),updated_at timestamptz default now(),unique(run_date,branch_name,item_code));
   create table {SOURCE}.order_submissions(id uuid default gen_random_uuid(),run_date date,branch_name text,zone text,status text default 'draft',submitted_at timestamptz,updated_at timestamptz default now(),submitted_by uuid,unique(run_date,branch_name));
   create table {SOURCE}.max_adj(id bigint generated always as identity primary key,branch_name text,item_code text,item_name text,current_demand_30d numeric,max_adjustment_30d numeric,qty numeric,adjustment_type text,reason text,added_by text,update_date date,created_at timestamptz default now());
   create table {SOURCE}.max_adj_log(branch_name text,item_code text,item_name text,current_demand_30d numeric,max_adjustment_30d numeric,qty numeric,adjustment_type text,reason text,added_by text,update_date date,action_type text,original_id bigint,moved_at timestamp);
   create table {SOURCE}.observed_submissions(branch text,qty numeric);
   create function {SOURCE}.get_operational_date() returns date language sql as $$select case when (now() at time zone 'Asia/Dubai')::time>='21:00' then (now() at time zone 'Asia/Dubai')::date+1 else (now() at time zone 'Asia/Dubai')::date end$$;
   create function {SOURCE}.sync_edit() returns trigger language plpgsql as $$begin update {SOURCE}.daily_order set final_reorder_qty_store_stock_gt_0=case when new.new_qty=0 then '' else new.new_qty::text end,total_final_reorder_today=new.new_qty where run_date=new.run_date and branch=new.branch_name and item_code=new.item_code;return new;end$$;
   create trigger sync_edit after insert or update on {SOURCE}.order_edits for each row execute function {SOURCE}.sync_edit();
   create function {SOURCE}.observe_submit() returns trigger language plpgsql as $$begin insert into {SOURCE}.observed_submissions select new.branch_name,sum(total_final_reorder_today) from {SOURCE}.daily_order where branch=new.branch_name and run_date=new.run_date;return new;end$$;
   create trigger existing_submit after insert or update on {SOURCE}.order_submissions for each row execute function {SOURCE}.observe_submit();
   grant select,insert,update,delete on all tables in schema {SOURCE} to authenticated;
   grant usage on all sequences in schema {SOURCE} to authenticated;''')
  mobile,live_bodies=install(c,SOURCE);trigger_evidence.extend(live_bodies)
  c.execute(MIGRATION.read_text(encoding='utf-8').replace('order_submission_private',PRIVATE).replace('public.',SOURCE+'.').replace("notify pgrst,'reload schema';",'-- No live schema reload from isolated tests.'))
  assert_isolated(c,SOURCE)
  assert c.execute("select relrowsecurity from pg_class where oid=%s::regclass",(PRIVATE+'.receipts',)).fetchone()[0]
  assert not c.execute("select has_table_privilege('authenticated',%s,'SELECT')",(PRIVATE+'.receipts',)).fetchone()[0]
  assert c.execute("select bool_and(proconfig @> array['search_path=\"\"']) from pg_proc where pronamespace=%s::regnamespace",(PRIVATE,)).fetchone()[0]
  c.execute('set role anon')
  error(lambda:c.execute(f'select {SOURCE}.get_order_submission_drafts(current_date,\'A\')'),'42501')
  c.execute('reset role')
  ok('private receipt RLS and privileges, fixed search_path and anonymous denial')
  c.execute(f"insert into {SOURCE}.app_users values(%s,true,'branch','A'),(%s,true,'branch','B')",(ACTOR,OTHER))
  c.execute(f"insert into {SOURCE}.daily_order_job_state(run_date,phase) values(%s,'done')",(DAY,))
  fixture(c,'A');fixture(c,'B');draft(c,apply=True);draft(c,code='MORE',old=1,new=3)
  # An unrelated historical order must remain byte-for-byte unchanged.
  c.execute(f"insert into {SOURCE}.order_edits_draft(run_date,branch_name,item_code,new_qty,status) values('2026-11-20','GRAND','16-01-01772',0,'draft')")
  c.execute(f"insert into {SOURCE}.daily_order values('2026-11-20','GRAND','16-01-01772','1',1,1)")
  c.execute(f"insert into {SOURCE}.order_submissions(run_date,branch_name,status) values('2026-11-20','GRAND','submitted')")
  historical=c.execute(f"select jsonb_build_array((select to_jsonb(d) from {SOURCE}.order_edits_draft d where branch_name='GRAND'),(select to_jsonb(d) from {SOURCE}.daily_order d where branch='GRAND'),(select to_jsonb(d) from {SOURCE}.order_submissions d where branch_name='GRAND'))").fetchone()[0]
  auth(c);s=snapshot(c);assert s['draft_count']==2
  # Reproduce the screenshot with the actual legacy trigger before applying the
  # repair. Every fixture/business row remains identical after the failed call.
  c.execute('reset role');before=digest(c);auth(c)
  error(lambda:submit(c,s),'42P01');c.execute('reset role');assert digest(c)==before
  ok('actual legacy quantity trigger reproduces 42P01 and rolls back completely')
  # Fix quantity alone first to expose the independent Max lookup failure.
  c.execute(f'alter function {SOURCE}.sync_order_edit_to_daily_order() set search_path=pg_catalog,{SOURCE},pg_temp')
  auth(c);error(lambda:submit(c,s),'42P01');c.execute('reset role');assert digest(c)==before
  ok('actual Max-limit trigger independently reproduces inherited-path failure')
  # Fix Max too: movement remains a separate failure, even with zero saved edits.
  c.execute(f'alter function {SOURCE}.check_max_limit() set search_path=pg_catalog,{SOURCE},pg_temp')
  auth(c);error(lambda:submit(c,s),'42P01');c.execute('reset role');assert digest(c)==before
  ok('actual movement trigger independently reproduces inherited-path failure')
  repair=REPAIR.read_text(encoding='utf-8').replace('public.',SOURCE+'.').replace('pg_catalog,public,pg_temp',f'pg_catalog,{SOURCE},pg_temp')
  c.execute(repair);assert_isolated(c,SOURCE)
  # Temp objects must not shadow the fixed trusted-schema lookup.
  c.execute('create temp table daily_order(sentinel text);insert into daily_order values(\'unchanged\')')
  c.execute('create temp table branches(sentinel text);insert into branches values(\'unchanged\')')
  auth(c)
  response=submit(c,s);assert response['applied_count']==2
  c.execute('reset role')
  assert c.execute(f"select total_final_reorder_today from {SOURCE}.daily_order where branch='A' and item_code='ZERO'").fetchone()[0]==0
  assert c.execute(f"select max_adjustment_30d from {SOURCE}.max_adj where branch_name='A'").fetchone()[0]==0
  assert c.execute(f"select qty from {SOURCE}.observed_submissions where branch='A'").fetchone()[0]==3
  assert c.execute(f"select item_code,qty from {SOURCE}.product_movement_history where branch='A'").fetchall()==[('MORE',3)]
  assert c.execute(f"select sum(required_items) from {SOURCE}.mobile_pick_monitor_status where branch='A'").fetchone()[0]==1
  assert c.execute(f"select count(*) from {mobile}.reservation_signals where branch='A'").fetchone()[0]==1
  assert c.execute('select sentinel from pg_temp.daily_order').fetchone()[0]=='unchanged'
  assert c.execute('select sentinel from pg_temp.branches').fetchone()[0]=='unchanged'
  ok('actual movement, monitor, enqueue and cache trigger chain works; temp shadowing denied')
  assert c.execute(f"select count(*) from {SOURCE}.order_edits_draft where branch_name='A' and status='submitted'").fetchone()[0]==2
  assert c.execute(f"select jsonb_build_array((select to_jsonb(d) from {SOURCE}.order_edits_draft d where branch_name='GRAND'),(select to_jsonb(d) from {SOURCE}.daily_order d where branch='GRAND'),(select to_jsonb(d) from {SOURCE}.order_submissions d where branch_name='GRAND'))").fetchone()[0]==historical
  ok('all saved zero/increase/Max edits and original Submit trigger commit together; history unchanged')
  before=digest(c);auth(c);assert submit(c,s,req=response['request_id'])==response;c.execute('reset role');assert digest(c)==before
  ok('lost-response exact receipt replay performs no second write')
  auth(c,OTHER);error(lambda:submit(c,s,req=response['request_id']),'42501');c.execute('reset role')
  auth(c);error(lambda:submit(c,dict(s,review_token='wrong'),req=response['request_id']),'PT409')
  error(lambda:draft(c,new=2),'PT409');c.execute('reset role')
  ok('other branch denied; UUID payload mismatch denied; late draft write fenced')
  draft(c,'B');auth(c,OTHER);stale=snapshot(c,'B');c.execute('reset role');draft(c,'B',new=2)
  before=digest(c);auth(c,OTHER);error(lambda:submit(c,stale,'B'),'PT409');c.execute('reset role');assert digest(c)==before
  ok('concurrent saved edit changes review token; submission writes nothing')
  auth(c,OTHER);s=snapshot(c,'B');after=c.execute(f'select {SOURCE}.reset_order_submission_drafts(%s,%s,%s,%s)',(DAY,'B',s['review_token'],['ZERO'])).fetchone()[0]
  assert after['draft_count']==0;submit(c,after,'B');c.execute('reset role')
  ok('Reset removes persisted draft before confirmation; zero-edit order still submits')
  # Failure halfway through Max must roll back edits/source/status/receipts.
  fixture(c,'C');c.execute(f"update {SOURCE}.app_users set branch_name='C' where user_id=%s",(ACTOR,));draft(c,'C',apply=True)
  # Exercise the actual completion helper's normally dormant existing-summary path.
  c.execute(f"select {mobile}.refresh_completion('C',%s,'')",(DAY,))
  c.execute(f"update {SOURCE}.branches set max_adj_limit=0 where branch_name='C'")
  before=digest(c);auth(c);error(lambda:submit(c,branch='C'),'P0001');c.execute('reset role');assert digest(c)==before
  c.execute(f"update {SOURCE}.branches set max_adj_limit=25 where branch_name='C'")
  ok('actual Max slot limit rejection preserves all drafts, movement, status, monitor and queue')
  c.execute(f"alter table {SOURCE}.max_adj add constraint fail_max check(branch_name<>'C')")
  before=digest(c);auth(c);error(lambda:submit(c,branch='C'),'23514');c.execute('reset role');assert digest(c)==before
  ok('Max failure rolls back every edit and status, keeping original drafts retryable')
  c.execute(f'alter table {SOURCE}.max_adj drop constraint fail_max')
  # Old clients may not mark an order submitted while omitting a saved zero.
  auth(c);error(lambda:c.execute(f"insert into {SOURCE}.order_submissions(run_date,branch_name,status) values(%s,'C','submitted')",(DAY,)),'PT409');c.execute('reset role')
  ok('legacy direct Submit cannot skip a saved change')
  # Source mismatch / missing SKU / invalid quantities must fail as a whole.
  draft(c,'C',code='MISSING');auth(c);error(lambda:submit(c,branch='C'),'22023');c.execute('reset role')
  c.execute(f"delete from {SOURCE}.order_edits_draft where branch_name='C' and item_code='MISSING'")
  draft(c,'C',new=0.5);auth(c);error(lambda:submit(c,branch='C'),'22023');c.execute('reset role');draft(c,'C',new=0)
  auth(c);error(lambda:c.execute(f'select {SOURCE}.submit_order_saved_drafts(%s,%s,%s,%s)',('2026-11-20','C','old',str(uuid.uuid4()))),'PT409');c.execute('reset role')
  ok('missing product, fractional Qty and historical submit rejected without partial write')
  # BEFORE row triggers must not wait while holding a draft tuple lock.
  # A competing save fails clearly, rather than deadlocking against Submit.
  with connect() as holder:
   holder.execute('begin')
   holder.execute(f"select {PRIVATE}.lock_scope(%s,'C')",(DAY,))
   auth(c);started=time.monotonic();error(lambda:draft(c,'C',new=5),'PT409')
   assert time.monotonic()-started<3
   c.execute('reset role');holder.execute('rollback')
  ok('concurrent draft save fails explicitly without holding a row/advisory deadlock')
  # Replaced Max audit must be a single atomic historical copy.
  c.execute(f"insert into {SOURCE}.max_adj(branch_name,item_code,item_name,max_adjustment_30d,qty,reason,added_by,adjustment_type) values('C','ZERO','Old',7,7,'Original','branch','DECREASE')")
  # Two distinct requests based on the same review: exactly one can commit.
  auth(c);s=snapshot(c,'C');c.execute('reset role')
  def competing():
   with connect() as other:
    auth(other)
    try:return submit(other,s,'C')['status']
    except psycopg.Error as e:return e.sqlstate
  with ThreadPoolExecutor(max_workers=2) as pool:out=list(pool.map(lambda _:competing(),range(2)))
  assert sorted(out)==['PT409','submitted'],out
  assert c.execute(f"select count(*) from {SOURCE}.max_adj_log where branch_name='C' and qty=7 and reason='Original'").fetchone()[0]==1
  assert c.execute(f"select medicine_required from {SOURCE}.mobile_pick_branch_completion where branch='C'").fetchone()[0]==1
  ok('simultaneous Submit from two tabs commits once and rejects stale review')
  # A UUID replay remains read-only after the work cycle advances.
  c.execute(f"create or replace function {SOURCE}.get_operational_date() returns date language sql as $$select '{DAY}'::date+1$$")
  auth(c);error(lambda:submit(c,s,'C'),'PT409');c.execute('reset role')
  c.execute(f"update {SOURCE}.app_users set branch_name='A' where user_id=%s",(ACTOR,))
  # Use the exact original reviewed token, not a newly generated request.
  initial_token=c.execute(f"select payload->>'review_token' from {PRIVATE}.receipts where request_id=%s",(response['request_id'],)).fetchone()[0]
  before=digest(c);auth(c);assert submit(c,{'review_token':initial_token},req=response['request_id'])==response;c.execute('reset role');assert digest(c)==before
  c.execute(f"create or replace function {SOURCE}.get_operational_date() returns date language sql as $$select '{DAY}'::date$$")
  ok('exact committed receipt replays after rollover without editing historical order')
  # The shared default bulk boundary must not truncate the authoritative review.
  fixture(c,'BULK',());c.execute(f"update {SOURCE}.app_users set branch_name='BULK' where user_id=%s",(ACTOR,))
  c.execute(f"insert into {SOURCE}.daily_order select %s,'BULK','SKU'||g,'1',1,10 from generate_series(1,4001) g",(DAY,))
  c.execute(f"insert into {SOURCE}.order_edits_draft(run_date,branch_name,item_code,item_name,old_qty,new_qty,reason) select %s,'BULK','SKU'||g,'Synthetic',1,0,'Zero' from generate_series(1,4001)g",(DAY,))
  # Fresh synthetic schemas have no autovacuum statistics yet; match the indexed
  # production tables rather than benchmarking a deliberately blind planner.
  for table in ('daily_order','order_edits','order_edits_draft','order_submissions'):
   c.execute(f'analyze {SOURCE}.{table}')
  auth(c);c.execute("set statement_timeout='8s'");s=snapshot(c,'BULK');assert s['draft_count']==4001
  started=time.monotonic();result=submit(c,s,'BULK');bulk_seconds=time.monotonic()-started
  assert result['applied_count']==4001;c.execute('reset role')
  assert c.execute(f"select count(*) from {SOURCE}.order_edits where branch_name='BULK' and new_qty=0").fetchone()[0]==4001
  ok('4001 saved edits reviewed and applied completely under API 8-second timeout')
  # Exercise the Inventory button using the same transaction and real trigger chain.
  inventory_migration=next((ROOT/'supabase/migrations').glob('*_inventory_submit_saved_drafts.sql'))
  c.execute(inventory_migration.read_text(encoding='utf-8').replace('order_submission_private',PRIVATE).replace('public.',SOURCE+'.').replace("notify pgrst,'reload schema';",'-- Isolated test: no schema reload.'))
  assert_isolated(c,SOURCE)
  inventory, scanner, inactive = (str(uuid.uuid4()) for _ in range(3))
  c.execute(f"insert into {SOURCE}.app_users values(%s,true,'inventory',null),(%s,true,'store_scanner',null),(%s,false,'inventory',null)",(inventory,scanner,inactive))
  fixture(c,'INVENTORY');fixture(c,'UNTOUCHED');fixture(c,'NO_DRAFTS')
  draft(c,'INVENTORY',apply=True);draft(c,'INVENTORY','MORE',new=4)
  draft(c,'UNTOUCHED',new=5)
  before=digest(c)
  for account in (ACTOR,scanner,inactive):
   auth(c,account)
   error(lambda:snapshot(c,'INVENTORY'),'42501')
   error(lambda:submit(c,{'review_token':'forbidden'},'INVENTORY'),'42501')
   c.execute('reset role')
  auth(c,inventory);review=snapshot(c,'INVENTORY');assert review['draft_count']==2
  error(lambda:c.execute(f"select {SOURCE}.reset_order_submission_drafts(%s,%s,%s,array['ZERO'])",(DAY,'INVENTORY',review['review_token'])),'42501')
  error(lambda:submit(c,{'review_token':'stale'},'INVENTORY'),'PT409')
  c.execute('reset role');assert digest(c)==before
  ok('Inventory review restricted to active authorized accounts; Reset and stale reviews remain fenced')
  auth(c,inventory);receipt=submit(c,review,'INVENTORY');c.execute('reset role')
  assert receipt['applied_count']==2
  assert c.execute(f"select item_code,total_final_reorder_today from {SOURCE}.daily_order where branch='INVENTORY' order by item_code").fetchall()==[('MORE',4),('ZERO',0)]
  assert c.execute(f"select submitted_by::text from {SOURCE}.order_submissions where branch_name='INVENTORY'").fetchone()[0]==inventory
  assert c.execute(f"select max_adjustment_30d from {SOURCE}.max_adj where branch_name='INVENTORY' and item_code='ZERO'").fetchone()[0]==0
  assert c.execute(f"select count(*) from {SOURCE}.order_edits_draft where branch_name='INVENTORY' and status='submitted'").fetchone()[0]==2
  assert c.execute(f"select item_code,qty from {SOURCE}.product_movement_history where branch='INVENTORY'").fetchall()==[('MORE',4)]
  after=digest(c)
  for field,branch_field in [('edits','branch_name'),('source','branch'),('submissions','branch_name'),('max','branch_name'),('drafts','branch_name'),('movements','branch'),('monitor','branch'),('completion','branch'),('signals','branch')]:
   assert [r for r in before[field] or [] if r[branch_field]!='INVENTORY']==[r for r in after[field] or [] if r[branch_field]!='INVENTORY'],field
  auth(c,inventory);assert submit(c,review,'INVENTORY',receipt['request_id'])==receipt
  c.execute('reset role');assert digest(c)==after
  ok('Inventory applies saved positive/zero/Max edits atomically, preserves other branches and replays exactly')
  auth(c,inventory)
  no_drafts=submit(c,branch='NO_DRAFTS')
  assert no_drafts['applied_count']==0
  c.execute('reset role')
  ok('Inventory submits an ordinary branch with zero drafts')
  # The assigned branch still uses the same RPC after the Inventory changes.
  c.execute(f"update {SOURCE}.app_users set branch_name='UNTOUCHED' where user_id=%s",(ACTOR,))
  auth(c)
  assert submit(c,branch='UNTOUCHED')['applied_count']==1
  c.execute('reset role')
  ok('Assigned branch path still applies its own drafts after Inventory activation')
  (OUT/'sql_test_results.json').write_text(json.dumps({'checks':checks,'count':len(checks),'bulk_4001_seconds':bulk_seconds,'schemas':[SOURCE,PRIVATE,mobile],'actual_trigger_bodies':trigger_evidence,'production_business_writes':0},indent=2),encoding='utf-8')
 finally:
  c.execute('reset role');c.execute(f'drop schema if exists {PRIVATE} cascade;drop schema if exists {SOURCE}_mobile cascade;drop schema if exists {SOURCE} cascade')
  assert c.execute('select count(*) from pg_namespace where nspname=any(%s)',([PRIVATE,SOURCE,SOURCE+'_mobile'],)).fetchone()[0]==0
  c.close()
if __name__=='__main__':main()
