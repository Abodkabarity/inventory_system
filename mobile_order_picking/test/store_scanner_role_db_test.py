"""Scanner permission tests in disposable schemas/publication only."""
import uuid,json
from pathlib import Path
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import store_retained_db_test as retained
import mobile_retained_updates_db_test as updates
import offline_sessions_db_test as offline
import blind_verification_db_test as blind
import parallel_verification_db_test as parallel
import verification_count_limit_db_test as ceiling
from category_handoff_db_test import auth,claim,CLIENT_A
from psycopg.types.json import Jsonb
MIGRATION=b.ROOT/'supabase/migrations/20261214044159_store_scanner_role_access.sql'
SCANNER=str(uuid.uuid4());PUBLICATION='scanner_test_'+b.SUFFIX

def request(c,path,method='POST',headers=None):
 c.execute("select set_config('request.path',%s,false),set_config('request.method',%s,false),set_config('request.headers',%s,false)",(path,method,json.dumps(headers or {})))
 return c.execute(f'select {b.SOURCE}.store_scanner_request_guard()').fetchone()

def main():
 c=b.connect()
 folder=b.ROOT/'outputs/store_scanner_role_20261214';folder.mkdir(parents=True,exist_ok=True)
 (folder/'fixture.json').write_text(json.dumps({'source':b.SOURCE,'private':b.PRIVATE,'publication':PUBLICATION}),encoding='utf-8')
 print('Disposable fixture:',b.SOURCE,flush=True)
 try:
  bg.prepare(c)
  print('Base fixture ready',flush=True)
  sql=blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  with c.transaction():
   for path in [retained.MIGRATION,updates.MIGRATION,parallel.MIGRATION,
    b.ROOT/'supabase/migrations/20261211061849_mobile_verified_ledger_cycle_reset.sql',ceiling.MIGRATION]:sm.install(c,path)
  c.execute(f'alter table {b.SOURCE}.app_users add column branch_name text,add column zone text')
  c.execute(f"insert into {b.SOURCE}.app_users(user_id,is_active,role)values(%s,true,'store_scanner')",(SCANNER,))
  c.execute(f'create table {b.SOURCE}.test_realtime_messages(extension text)')
  c.execute(f'alter table {b.SOURCE}.test_realtime_messages enable row level security')
  c.execute(f'create policy legacy on {b.SOURCE}.test_realtime_messages for all to authenticated using(true)with check(true)')
  c.execute(f"insert into {b.SOURCE}.test_realtime_messages values('presence')")
  c.execute(f'grant select on {b.SOURCE}.app_users,{b.SOURCE}.order_submissions,{b.SOURCE}.test_realtime_messages to authenticated')
  tables=['order_submissions','mobile_pick_category_status','mobile_pick_reservation_updates','mobile_pick_verification_status','mobile_pick_monitor_status']
  c.execute(f"create publication {PUBLICATION} for table "+','.join(b.SOURCE+'.'+t for t in tables))
  sql=MIGRATION.read_text(encoding='utf-8').split('-- Refuse to overwrite')[0]
  sql=sql.replace("p.pubname='supabase_realtime'",f"p.pubname='{PUBLICATION}'").replace('realtime.messages',b.SOURCE+'.test_realtime_messages').replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.')
  sql=sql.replace("p.schemaname='public'",f"p.schemaname='{b.SOURCE}'")
  with c.transaction():
   c.execute(sql)
   from verification_preparation_issues_db_test import MIGRATION as preparation_issues
   sm.install(c,preparation_issues)
   from export_batch_refresh_db_test import MIGRATION as final_batches
   sm.install(c,final_batches)
   sm.install(c,b.ROOT/'supabase/migrations/20261214073120_export_priority_unstarted_reservations.sql')
  auth(c,SCANNER)
  profile=c.execute(f'select {b.SOURCE}.get_my_app_profile()').fetchone()[0]
  assert profile['role']=='store_scanner'and profile['user_id']==SCANNER
  for path in ['get_my_app_profile','mobile_verify_directory','mobile_verify','store_scanner_branch_metadata']:
   request(c,'/rpc/'+path)
  c.execute(f"""do $test$ declare p text;m text;denied boolean;begin
   foreach p in array array['app_users','daily_order','product_movement_history','rpc/mobile_pick_category','rpc/mobile_pick_batch','rpc/store_verify_review','rpc/store_pick_transfer_export','rpc/publish_stk_ledger_batch','rpc/set_config','rpc/graphql']loop
    foreach m in array array['GET','POST','PATCH','DELETE']loop
     perform set_config('request.path','/'||p,true);perform set_config('request.method',m,true);denied:=false;
     begin perform {b.SOURCE}.store_scanner_request_guard();exception when insufficient_privilege then denied:=true;end;
     if not denied then raise exception 'Unauthorized route allowed: % %',m,p;end if;
    end loop;
   end loop;
  end $test$""")
  b.expect_error(lambda:request(c,'/rpc/mobile_verify',headers={'content-profile':'private'}),'42501')
  for who in [b.USER_A,b.USER_B]:
   auth(c,who);request(c,'/daily_order','GET');request(c,'/rpc/mobile_pick_category')
  print('PASS own profile, exact API allowlist, raw tables/role escalation/preparation/export/review denied; old roles unchanged',flush=True)
  auth(c);bg.marker(c);bg.drain(c)
  auth(c,SCANNER)
  d=c.execute(f"select {b.SOURCE}.mobile_verify_directory(current_date)").fetchone()[0]
  assert d['branches']
  v=blind.verify(c,name='Independent scanner')
  assert v['phase']=='working' and not v['preparation_complete']
  assert v['count_limits'] and all(set(x)=={'item_code','name','barcodes'}for x in v['catalog'])
  assert c.execute("select current_setting('mobile_picking.verifier_scope',true)").fetchone()[0]!='allowed'
  b.expect_error(lambda:claim(c,user=SCANNER,picker='Scanner'),'42501')
  b.expect_error(lambda:blind.export(c),'42501') # Legacy export now rejects the scanner role before stock reads.
  b.expect_error(lambda:blind.review(c),'42501')
  # An exception inside the wrapper must restore its scoped read authorization.
  b.expect_error(lambda:blind.verify(c,'heartbeat',dict(v,claim_id=str(uuid.uuid4())),name='Independent scanner'),'PT409')
  b.expect_error(lambda:c.execute(f'select {b.PRIVATE}.assert_picker()'),'42501')
  print('PASS scanner claims/downloads stay blind; direct preparation/Store actions denied after success or failure',flush=True)
  # Realtime rows are gated even if another policy would otherwise allow them.
  c.execute('set role authenticated')
  assert c.execute(f'select count(*)from {b.SOURCE}.order_submissions').fetchone()[0]==0
  topic='mobile-verify-live:'+str(c.execute("select ((now()at time zone 'Asia/Dubai')+interval '3 hours')::date").fetchone()[0])
  c.execute("select set_config('realtime.topic',%s,false)",(topic,))
  assert c.execute(f'select count(*)from {b.SOURCE}.test_realtime_messages').fetchone()[0]==1
  c.execute("select set_config('realtime.topic',%s,false)",(topic.replace('verify','monitor'),))
  assert c.execute(f'select count(*)from {b.SOURCE}.test_realtime_messages').fetchone()[0]==0
  assert c.execute(f'select count(*)from {b.SOURCE}.mobile_pick_monitor_status').fetchone()[0]==0
  assert c.execute(f'select count(*)from {b.SOURCE}.mobile_pick_reservation_updates').fetchone()[0]>0
  c.execute('reset role');auth(c)
  c.execute('set role authenticated')
  assert c.execute(f'select count(*)from {b.SOURCE}.order_submissions').fetchone()[0]>0
  c.execute('reset role')
  c.execute(f"update {b.SOURCE}.app_users set role='branch'where user_id=%s",(b.USER_B,))
  auth(c,b.USER_B);c.execute('set role authenticated')
  assert c.execute(f'select count(*)from {b.SOURCE}.order_submissions').fetchone()[0]>0
  assert c.execute(f'select count(*)from {b.SOURCE}.mobile_pick_reservation_updates').fetchone()[0]==0
  c.execute('reset role')
  print('PASS Realtime/current metadata only; no monitoring/order stream; existing Store read preserved',flush=True)
  # Normal preparer and scanner can complete independently, without scanner export.
  auth(c);t=claim(c)['claim_id'];offline.offline(c,t)
  rows=[updates.row(updates.line(c,f'P{i:02d}'),1)for i in range(1,6)]
  assert offline.offline(c,t,'sync',rows,str(uuid.uuid4()))['completed']
  auth(c,SCANNER)
  counted=[{'item_code':f'P{i:02d}','qty':1,'barcode':f'P{i:02d}'}for i in range(1,6)]
  result=blind.verify(c,'finish',v,counted,str(uuid.uuid4()),name='Independent scanner')
  assert result['phase']=='completed'
  b.expect_error(lambda:blind.export(c),'42501')
  auth(c);assert len(blind.export(c)['rows'])==5
  c.execute(f'update {b.SOURCE}.app_users set is_active=false where user_id=%s',(SCANNER,))
  auth(c,SCANNER);b.expect_error(lambda:blind.verify(c),'42501')
  print('PASS parallel preparation/scan completion and Store export retained; inactive scanner refused',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role')
  c.execute(f'drop publication if exists {PUBLICATION}')
  c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade')
  c.close()
if __name__=='__main__':main()
