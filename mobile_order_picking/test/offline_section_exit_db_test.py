"""Intentional section exit and cross-device fencing in disposable schemas."""
import uuid
import background_reservations_db_test as bg
import batch_reservations_db_test as b
import store_monitor_db_test as sm
import offline_sessions_db_test as offline
import reservation_readiness_db_test as ready
from category_handoff_db_test import auth,claim,CLIENT_A,CLIENT_B
MIGRATION=b.ROOT/'supabase/migrations/20261210151500_mobile_offline_section_exit.sql'

def pause(c,token,keep=False,request=None,client=CLIENT_A):
 return c.execute(f"select {b.SOURCE}.mobile_pick_pause('A',(now() at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",
  (client,token,request or str(uuid.uuid4()),keep)).fetchone()[0]

def category(c):
 return next(s for v in ready.directory(c) if v['name']=='A' for s in v['categories'] if s['category']=='Medicine')

def main():
 c=b.connect()
 try:
  bg.prepare(c);sm.install(c,MIGRATION);auth(c)
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
  bg.marker(c);bg.drain(c)
  t=claim(c)['claim_id'];offline.offline(c,t)
  before=c.execute(f'select jsonb_agg(to_jsonb(x) order by line_id,batch_no) from {b.PRIVATE}.allocations x').fetchone()[0]
  assert category(c)['status']=='in_process'
  # Same shared account on another device is still another owner.
  b.expect_error(lambda:claim(c,client=CLIENT_B),'PT409')
  b.expect_error(lambda:pause(c,t,client=CLIENT_B),'PT409')
  auth(c);req=str(uuid.uuid4());assert pause(c,t,request=req)=={'released':True}
  assert category(c)['status']=='available'
  t2=claim(c,client=CLIENT_B)['claim_id'];offline.offline(c,t2,client=CLIENT_B)
  assert pause(c,t,request=req)=={'released':True} # Old receipt cannot close t2.
  assert c.execute(f'select active from {b.PRIVATE}.category_claims where claim_id=%s',(t2,)).fetchone()[0]
  b.expect_error(lambda:offline.offline(c,t),'PT409')
  b.expect_error(lambda:claim(c,'resume',token=t),'PT409')
  print('PASS empty exit immediate availability, same-account other-device denial, old receipt replay and old device fencing',flush=True)
  # Local unuploaded work keeps its pin and budgets, while In progress stops.
  assert pause(c,t2,keep=True,client=CLIENT_B)=={'released':False}
  assert category(c)['status']=='reserved_offline'
  b.expect_error(lambda:claim(c),'PT409')
  resumed=claim(c,'resume',token=t2,client=CLIENT_B);assert resumed['claim_id']==t2
  assert category(c)['status']=='in_process'
  assert c.execute(f'select jsonb_agg(to_jsonb(x) order by line_id,batch_no) from {b.PRIVATE}.allocations x').fetchone()[0]==before
  print('PASS worked exit reserved offline, original device resumes, allocations unchanged',flush=True)
  # Server evidence overrides an unsafe client assertion of an empty workspace.
  claim(c,client=CLIENT_B)
  row=offline.offline(c,t2,client=CLIENT_B)['lines'][0]
  offline.offline(c,t2,'sync',[{'item_code':row['item_code'],'revision':row['revision'],'qty':5,'outcome':'prepared','barcode':row['item_code'],'returned':True}],str(uuid.uuid4()),client=CLIENT_B)
  assert pause(c,t2,client=CLIENT_B)=={'released':False}
  auth(c);c.execute('set role anon');b.expect_error(lambda:pause(c,t2),'42501');c.execute('reset role')
  print('PASS server physical evidence and anonymous denial',flush=True)
 finally:
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
