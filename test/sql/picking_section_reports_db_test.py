from pathlib import Path
from datetime import datetime, timedelta, timezone
from uuid import uuid4
import sys,json,time
from psycopg.types.json import Jsonb
sys.path.insert(0,str(Path('mobile_order_picking/test').resolve()))
import batch_reservations_db_test as db
root=Path.cwd();out=root/'outputs/section_durations_20261216'
src='time_report_test_'+uuid4().hex[:10];private=src+'_private';actor=str(uuid4())
files=['20261216095449_store_section_work_times.sql','20261216095809_store_preparation_issues_report.sql']
with db.connect()as c:
 with c.transaction(force_rollback=True):
  c.execute(f"create schema {src};create schema {private};grant usage on schema {src} to authenticated")
  c.execute(f"""create table {private}.verifications(branch text,movement_date date,category text,phase text,counts jsonb default '[]',completed_at timestamptz,primary key(branch,movement_date,category));
  create table {private}.category_events(branch text,movement_date date,category text,created_at timestamptz,action text);
  create table {private}.branch_finishes(branch text,movement_date date,source_hash text,finished_at timestamptz);
  create table {src}.mobile_pick_category_status(branch text,movement_date date,category text,is_completed boolean,completed_at timestamptz);
  create table {private}.lines(id uuid,branch text,movement_date date,category text,item_code text,status text,result_id uuid,not_found boolean,barcode_unreadable boolean,qty numeric,expected_qty numeric,prepared_by text);
  create table {src}.product_movement_history(branch text,movement_date date,item_code text,qty numeric,movement_type text);
  create table {src}.mobile_order_pick_results(id uuid,item_name text,picker_name text,branch text,movement_date date,category text,item_code text);
  create table {private}.fixture_snapshot(data jsonb);
  alter table {private}.verifications enable row level security;
  create function {private}.monitor_before_branch_finish(p_date date)returns jsonb language plpgsql stable security definer set search_path=''as $b$begin
  if current_setting('request.jwt.claim.sub',true)is distinct from '{actor}'then raise sqlstate '42501';end if;
  return(select data from {private}.fixture_snapshot);end$b$;
  create function {private}.branch_finish_hash(b jsonb)returns text language sql immutable as $b$select 'keep'$b$;
  create function {src}.store_pick_monitor(p_date date)returns jsonb language sql stable security definer as $b$select {private}.monitor_before_branch_finish(p_date)$b$;
  revoke all on function {src}.store_pick_monitor(date)from public,anon;grant execute on function {src}.store_pick_monitor(date)to authenticated;""")
  day=c.execute('select current_date').fetchone()[0];now=datetime.now(timezone.utc)
  sections=[{'category':cat,'required':3,'uploaded':3,'revision':1,'verification':{'phase':'completed','export_allowed':True}}for cat in ['General','Medicine']]
  snapshot={'server_time':now.isoformat(),'branches':[{'branch':'A','sections':sections}]}
  c.execute(f'insert into {private}.fixture_snapshot values(%s)',(Jsonb(snapshot),))
  c.execute("select set_config('request.jwt.claim.sub',%s,true)",(actor,))
  for name in files:
   sql=(root/'supabase/migrations'/name).read_text(encoding='utf-8').replace('mobile_picking_private',private).replace('public.',src+'.')
   c.execute(sql,prepare=False)
  for cat in ['General','Medicine']:
   c.execute(f"insert into {private}.category_events values('A',%s,%s,%s,'acquire'),('A',%s,%s,%s,'acquire'),('A',%s,%s,%s,'release')",(day,cat,now-timedelta(minutes=60),day,cat,now-timedelta(minutes=30),day,cat,now-timedelta(minutes=90)))
   c.execute(f"insert into {src}.mobile_pick_category_status values('A',%s,%s,true,%s)",(day,cat,now-timedelta(minutes=15)))
  c.execute(f"insert into {private}.branch_finishes values('A',%s,'keep',%s)",(day,now))
  # Existing completed scan has no reliable start: retain NULL, not heartbeat time.
  c.execute(f"insert into {private}.verifications(branch,movement_date,category,phase,counts,completed_at)values('A',%s,'General','completed',%s,%s)",(day,Jsonb([{'item_code':'P1','qty':1}]),now))
  assert c.execute(f"select scan_started_at from {private}.verifications").fetchone()[0]is None
  c.execute(f"insert into {private}.verifications(branch,movement_date,category,phase)values('A',%s,'Medicine','working')",(day,))
  start=c.execute(f"select scan_started_at from {private}.verifications where category='Medicine'").fetchone()[0];assert start is not None
  c.execute(f"update {private}.verifications set phase='available',counts=%s where category='Medicine'",(Jsonb([{'item_code':'P2','qty':1}]),))
  c.execute(f"update {private}.verifications set phase='working'where category='Medicine'")
  assert c.execute(f"select scan_started_at from {private}.verifications where category='Medicine'").fetchone()[0]==start
  c.execute(f"update {private}.verifications set phase='completed',completed_at=clock_timestamp()where category='Medicine'")
  loaded=c.execute(f'select {src}.store_pick_monitor(%s)',(day,)).fetchone()[0]
  a=loaded['branches'][0];assert a['finished_at']is not None
  gen,med=a['sections'];assert gen['timing']['scan_started_at']is None
  assert gen['timing']['synced_scan_products']==1 and med['timing']['scan_started_at']is not None
  assert datetime.fromisoformat(gen['timing']['preparation_started_at'])==now-timedelta(minutes=60)
  assert datetime.fromisoformat(gen['timing']['preparation_completed_at'])==now-timedelta(minutes=15)
  assert gen['verification']==sections[0]['verification']
  c.execute(f"update {private}.verifications set phase='available',counts='[]',completed_at=null where category='Medicine'")
  assert c.execute(f"select scan_started_at from {private}.verifications where category='Medicine'").fetchone()[0]is None
  # Actual uploaded issue rows only: no full, device-only, other day, removed SKU, or unrelated branch.
  for i,(branch,offset,status,missing,unreadable,qty,expected)in enumerate([
   ('A',0,'submitted',True,False,0,2),('A',0,'submitted',False,False,1,3),('A',0,'reconciled',False,True,0,1),
   ('A',0,'submitted',False,False,3,3),('A',0,'confirmed',True,False,0,1),('B',0,'submitted',True,False,0,1),
   ('A',-1,'submitted',True,False,0,1),('A',0,'submitted',True,False,0,0)]):
   line=str(uuid4());result=str(uuid4());code='P'+str(i);dt=day+timedelta(days=offset)
   c.execute(f"insert into {private}.lines values(%s,%s,%s,'General',%s,%s,%s,%s,%s,%s,%s,'001025')",(line,branch,dt,code,status,result,missing,unreadable,qty,expected))
   c.execute(f"insert into {src}.product_movement_history values(%s,%s,%s,%s,'daily_order')",(branch,dt,code,expected))
   c.execute(f"insert into {src}.mobile_order_pick_results values(%s,%s,'001025',%s,%s,'General',%s)",(result,'Product '+code,branch,dt,code))
  report=c.execute(f'select {src}.store_pick_issues_report(%s)',(day,)).fetchone()[0]
  assert len(report['rows'])==3,report
  assert {r['issue']for r in report['rows']}=={'Not found','Partially prepared','Barcode unreadable'}
  assert all(r['prepared_by']=='001025' for r in report['rows'])
  assert report['movement_date']==str(day)
  c.execute("select set_config('request.jwt.claim.sub',%s,true)",(str(uuid4()),))
  try:
   with c.transaction():c.execute(f'select {src}.store_pick_issues_report(%s)',(day,))
   raise AssertionError('Role bypass')
  except db.psycopg.Error as e:assert e.sqlstate=='42501'
  assert not c.execute("select has_function_privilege('anon',%s,'execute')",(src+'.store_pick_issues_report(date)',)).fetchone()[0]
  assert not c.execute("select has_function_privilege('authenticated',%s,'execute')",(private+'.track_verification_start()',)).fetchone()[0]
  assert not c.execute("select has_table_privilege('authenticated',%s,'select')",(private+'.verifications',)).fetchone()[0]
  (out/'backend_test.json').write_text(json.dumps({'disposable_schema':src,'rolled_back':True,'lifecycle':'passed','unknown_historical_start':'passed','handoff_preserves_start':'passed','empty_reset':'passed','prep_earliest_acquire':'passed','completed_finish_unchanged':'passed','issue_scope_and_outcomes':'passed','acl':'passed'},indent=2),encoding='utf-8')
 print('PASS isolated timing lifecycle, historical NULL, handoff/reset, preparation timing, issue filtering/scope/IDs, finish preservation and ACL; all fixture writes rolled back')
