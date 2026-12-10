"""Synthetic mobile corrections, retention and verification in isolated schemas."""
import json,uuid
from pathlib import Path
from psycopg.types.json import Jsonb
import background_reservations_db_test as bg
import batch_reservations_db_test as b
import store_monitor_db_test as sm
import offline_sessions_db_test as offline
import blind_verification_db_test as blind
import store_retained_db_test as retained
from category_handoff_db_test import claim,auth,CLIENT_A,CLIENT_B
MIGRATION=b.ROOT/'supabase/migrations/20261210170000_mobile_retained_updates.sql'

def reopen(c,t,code,revision,request=None):
 return c.execute(f"select {b.SOURCE}.mobile_pick_offline('edit_prepare','A',(now() at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",
  (CLIENT_A,t,request or str(uuid.uuid4()),Jsonb([{'item_code':code,'revision':revision}]))).fetchone()[0]
def line(c,code):return retained.line(c,code)
def row(l,qty,reason='prepared'):return {'item_code':l['item_code'],'revision':l['revision'],'qty':qty,'outcome':reason,'barcode':l['item_code'],'returned':False}
def hold(c,code):return retained.held(c,code)
def pool(c,code):return retained.stock(c,code)

def main():
 c=b.connect()
 try:
  bg.prepare(c)
  sql=blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  with c.transaction():sm.install(c,retained.MIGRATION);sm.install(c,MIGRATION)
  auth(c);c.execute(f"update {b.SOURCE}.order_submissions set status='pending' where branch_name='B'")
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
  bg.marker(c);bg.drain(c)
  t=claim(c)['claim_id'];initial=offline.offline(c,t)
  assert initial['budgets']['P01']['qty']==10
  before={code:pool(c,code) for code in ['P01','P02','P03','P04','P05']}
  first=[row(line(c,'P01'),6),row(line(c,'P02'),0,'not_found'),row(line(c,'P03'),0,'barcode_unreadable')]
  request=str(uuid.uuid4());saved=offline.offline(c,t,'sync',first,request)
  assert not saved['completed'] and [hold(c,code) for code in ['P01','P02','P03']]==[4,10,10]
  assert offline.offline(c,t,'sync',first,request)==saved
  assert {code:pool(c,code) for code in before}==before
  assert saved['budgets']['P01']['qty']==10
  # The second branch gets only the five leftover units, never A's retained ten.
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='B'")
  other=claim(c,branch='B',user=b.USER_B,client=CLIENT_B,picker='Picker B')['claim_id']
  from branch_completion_db_test import action
  allocated=action(c,other,'scan_reserve','P01',branch='B',user=b.USER_B,client=CLIENT_B,picker='Picker B')['line']
  assert allocated['qty']==5 and allocated['allocations']==[{'batch_no':'','qty':5}]
  before['P01']=pool(c,'P01');auth(c)
  # Partial uploaded amendments retain the active device and original batches.
  changed=offline.offline(c,t,'sync',[row(line(c,'P01'),3)],str(uuid.uuid4()))
  assert line(c,'P01')['qty']==3 and hold(c,'P01')==7
  assert {code:pool(c,code) for code in before}==before
  # Same branch can reuse its held difference; other branches see only leftovers.
  offline.offline(c,t,'sync',[row(line(c,'P01'),8)],str(uuid.uuid4()))
  assert hold(c,'P01')==2 and line(c,'P01')['qty']==8 and pool(c,'P01')==before['P01']
  assert line(c,'P01')['prepared_by']=='Picker A'
  print('PASS short/zero/unreadable retain budgets, partial uploaded decrease/increase, exact replay and original preparer',flush=True)
  final=offline.offline(c,t,'sync',[row(line(c,'P04'),1),row(line(c,'P05'),1)],str(uuid.uuid4()))
  assert final['completed']
  v=blind.verify(c,name='Verifier B');blind.verify(c,'finish',v,[{'item_code':p,'qty':q,'barcode':p} for p,q in [('P01',8),('P04',1),('P05',1)]],str(uuid.uuid4()))
  assert len(blind.export(c)['rows'])>=3
  current=line(c,'P01');open_id=str(uuid.uuid4());opened=reopen(c,t,'P01',current['revision'],open_id)
  b.expect_error(lambda:c.execute(f"select {b.SOURCE}.mobile_pick_offline('edit_prepare','A',(now() at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",(CLIENT_B,t,str(uuid.uuid4()),Jsonb([{'item_code':'P01','revision':current['revision']}]))),'PT409')
  assert not opened['completed'] and opened['budgets']['P01']['qty']==10
  assert reopen(c,t,'P01',current['revision'],open_id)==opened
  b.expect_error(lambda:blind.export(c),'PT409')
  b.expect_error(lambda:blind.verify(c,name='Verifier C'),'PT409')
  update_id=str(uuid.uuid4());payload=[row(current,2)]
  updated=offline.offline(c,t,'sync',payload,update_id)
  assert updated['completed'] and line(c,'P01')['qty']==2 and hold(c,'P01')==8
  assert offline.offline(c,t,'sync',payload,update_id)==updated and hold(c,'P01')==8
  b.expect_error(lambda:blind.export(c),'PT409')
  print('PASS completed reopen, update receipt recovery, verification/export invalidation and exclusive preparation',flush=True)
  # A live verifier prevents reopening by the preparer.
  v=blind.verify(c,name='Verifier C')
  b.expect_error(lambda:reopen(c,t,'P01',line(c,'P01')['revision']),'PT409')
  blind.verify(c,'leave',v,[],str(uuid.uuid4()),name='Verifier C')
  current=line(c,'P01');reopen(c,t,'P01',current['revision'])
  offline.offline(c,t,'sync',[row(current,0,'not_found')],str(uuid.uuid4()))
  assert line(c,'P01')['qty']==0 and hold(c,'P01')==10 and pool(c,'P01')==before['P01']
  assert offline.offline(c,t,'sync',payload,update_id)==updated and line(c,'P01')['qty']==0
  # Retired holds must never revive when a completed section reopens later.
  c.execute(f"update {b.PRIVATE}.store_retained_allocations set held_cycle=held_cycle-1 where item_code='P01'")
  assert sum(q for _,q in pool(c,'P01'))>sum(q for _,q in before['P01'])
  opened=reopen(c,t,'P01',line(c,'P01')['revision'])
  assert opened['budgets']['P01']['qty']==0
  b.expect_error(lambda:offline.offline(c,t,'sync',[row(line(c,'P01'),1)],str(uuid.uuid4())),'22023')
  c.execute('set role authenticated')
  b.expect_error(lambda:c.execute(f'select {b.PRIVATE}.reuse_mobile_batches(null,null,1)'),'42501')
  c.execute('reset role');c.execute('set role anon')
  b.expect_error(lambda:reopen(c,t,'P01',1),'42501');c.execute('reset role')
  print('PASS zero retention, old receipts cannot overwrite later updates, no retired-budget resurrection and private access denial',flush=True)
 finally:
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
