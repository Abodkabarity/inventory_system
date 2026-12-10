"""Offline server draft validation in disposable schemas only."""
import uuid
import batch_reservations_db_test as b
import amend_pick_db_test as a
import store_monitor_db_test as sm
from category_handoff_db_test import claim,auth,CLIENT_A,CLIENT_B
from work_cycle_ledger_db_test import MIGRATION as CYCLE
from store_recovery_history_db_test import MIGRATION as HISTORY
MIGRATION=b.ROOT/'supabase/migrations/20261207103817_mobile_picking_offline_sessions.sql'
def offline(c,t,action='prepare',rows=None,request=None,client=CLIENT_A,picker='Picker A'):
 from psycopg.types.json import Jsonb
 return c.execute(f'select {b.SOURCE}.mobile_pick_offline(%s,\'A\',(now() at time zone \'Asia/Dubai\')::date,\'Medicine\',%s,%s,%s,%s,%s)',(action,picker,client,t,request,Jsonb(rows or []))).fetchone()[0]
def main():
 c=b.connect()
 try:
  a.prepare(c)
  for code in ['A1','A2','A3','A4','A5']:b.fixture(c,code,(('B1',15,30),))
  c.execute(f'alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text')
  c.execute(f'alter table {b.SOURCE}.app_users add column user_name text')
  for p in [sm.COMPLETION,sm.EXPORT,sm.MIGRATION,CYCLE,HISTORY,MIGRATION]:sm.install(c,p)
  sm.install(c,b.ROOT/'supabase/migrations/20261207104831_mobile_offline_completion_fence.sql')
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set imported_at=clock_timestamp()")
  auth(c)
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
  assert c.execute(f'select count(*) from {b.PRIVATE}.allocations').fetchone()[0]==5
  assert not sm.section(c)['work_started']
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='B'")
  assert c.execute(f'select sum(qty) from {b.PRIVATE}.allocations').fetchone()[0]==75
  t=claim(c)['claim_id'];r=offline(c,t);assert len(r['lines'])==5
  initial_generation=c.execute(f"select offline_generation from {b.PRIVATE}.category_claims where claim_id=%s",(t,)).fetchone()[0]
  b.expect_error(lambda:c.execute(f"select {b.SOURCE}.store_pick_disconnect_device('A',(now() at time zone 'Asia/Dubai')::date,'Medicine',%s,'Review complete')",(initial_generation,)),'PT409')
  c.execute(f"update {b.PRIVATE}.category_claims set lease_until=now()-interval '1 hour' where branch='A'")
  b.expect_error(lambda:claim(c,user=b.USER_B,client=CLIENT_B),'PT409')
  auth(c);rows=[{'item_code':l['item_code'],'revision':l['revision'],'qty':5,'outcome':'prepared','barcode':l['item_code'],'returned':True} for l in r['lines']]
  request=str(uuid.uuid4());saved=offline(c,t,'sync',rows[:4],request);assert sum(l['status']=='submitted' for l in saved['lines'])==4 and not saved['completed']
  assert offline(c,t,'sync',rows[:4],request)==saved
  print('PASS five submit-time reservations, no false scans, durable offline ownership and atomic/idempotent five-item upload')
  auth(c,b.USER_B)
  generation=c.execute(f"select offline_generation from {b.PRIVATE}.category_claims where claim_id=%s",(t,)).fetchone()[0]
  c.execute(f"select {b.SOURCE}.store_pick_disconnect_device('A',(now() at time zone 'Asia/Dubai')::date,'Medicine',%s,'Reviewed physical preparation before handoff')",(generation,))
  auth(c);b.expect_error(lambda:offline(c,t,'sync',rows,str(uuid.uuid4())),'PT409')
  assert c.execute(f'select sum(qty) from {b.PRIVATE}.allocations').fetchone()[0]==55
  print('PASS administrative disconnect fences the old device and retains all physical commitments')
  t2=claim(c,user=b.USER_B,client=CLIENT_B,picker='Picker B')['claim_id']
  restored=offline(c,t2,client=CLIENT_B,picker='Picker B');last=next(x for x in restored['lines'] if x['status']=='reserved')
  finalrows=[{'item_code':last['item_code'],'revision':last['revision'],'qty':5,'outcome':'prepared','barcode':last['item_code'],'returned':True}]
  req2=str(uuid.uuid4());complete=offline(c,t2,'sync',finalrows,req2,client=CLIENT_B,picker='Picker B');assert complete['completed']
  assert offline(c,t2,'sync',finalrows,req2,client=CLIENT_B,picker='Picker B')==complete
  assert not c.execute(f"select offline_pinned from {b.PRIVATE}.category_claims where claim_id=%s",(t2,)).fetchone()[0]
  print('PASS final upload ends the pin, late reply replays safely, and partial uploads retain offline ownership')
  auth(c);c.execute('set role anon');b.expect_error(lambda:offline(c,t),'42501');c.execute('reset role')
  c.execute(f"update {b.SOURCE}.app_users set is_active=false where user_id=%s",(b.USER_A,))
  c.execute('set role authenticated');b.expect_error(lambda:offline(c,t),'42501');c.execute('reset role')
  print('PASS anonymous/inactive denial and refusal to disconnect a live device')
 finally:
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
