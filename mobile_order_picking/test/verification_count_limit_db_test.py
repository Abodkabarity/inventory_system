"""Count-ceiling checks in disposable schemas; no real orders or scan writes."""
import uuid,json,time
from pathlib import Path
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import store_retained_db_test as retained
import mobile_retained_updates_db_test as updates
import offline_sessions_db_test as offline
import blind_verification_db_test as blind
import parallel_verification_db_test as parallel
from category_handoff_db_test import auth,claim,CLIENT_A,CLIENT_B
MIGRATION=b.ROOT/'supabase/migrations/20261214041535_verification_order_count_limits.sql'

def main():
 c=b.connect()
 try:
  bg.prepare(c)
  sql=blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  with c.transaction():
   for p in [retained.MIGRATION,updates.MIGRATION,parallel.MIGRATION,MIGRATION]:sm.install(c,p)
  auth(c)
  c.execute(f"update {b.SOURCE}.order_submissions set status='pending' where branch_name='B'")
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
  bg.marker(c);bg.drain(c)
  before=c.execute(f'select jsonb_agg(to_jsonb(a)order by a.line_id,a.batch_no) from {b.PRIVATE}.allocations a').fetchone()[0]
  v=blind.verify(c)
  assert v['count_limits']=={f'P{i:02d}':10 for i in range(1,6)}
  assert all(set(p)=={'item_code','name','barcodes'}for p in v['catalog'])
  assert not any(k in json.dumps(v) for k in ['expected_qty','prepared_qty'])
  assert blind.verify(c,'limits',v)=={'count_limits':v['count_limits']}
  b.expect_error(lambda:blind.verify(c,'limits',v,client=CLIENT_A),'PT409')
  print('PASS claim/legacy limits are scoped by original ownership; no prepared quantities/catalog changes',flush=True)
  bad=[{'item_code':'P01','qty':11,'barcode':'P01'}]
  for act in ['leave','finish']:
   request=str(uuid.uuid4())
   try:blind.verify(c,act,v,bad,request)
   except Exception as e:
    assert e.sqlstate=='PT422' and e.diag.message_primary=='The entered quantity is invalid. Please check and try again.'
   else:raise AssertionError('Overcount accepted')
   assert not c.execute(f'select 1 from {b.PRIVATE}.verification_operations where request_id=%s',(request,)).fetchone()
  assert c.execute(f"select counts,phase from {b.PRIVATE}.verifications where branch='A'").fetchone()==([], 'working')
  duplicated=[{'item_code':'P01','qty':6,'barcode':'P01'}]*2
  b.expect_error(lambda:blind.verify(c,'leave',v,duplicated,str(uuid.uuid4())),'22023')
  print('PASS direct finish/leave overcounts and duplicate splitting rejected before writes, generic error only',flush=True)
  # Prepare only 2; the order remains 10. A counted 10 must be allowed and reviewed.
  t=claim(c)['claim_id'];offline.offline(c,t)
  rows=[updates.row(updates.line(c,f'P{i:02d}'),2) for i in range(1,6)]
  assert offline.offline(c,t,'sync',rows,str(uuid.uuid4()))['completed']
  valid=[{'item_code':f'P{i:02d}','qty':10,'barcode':f'P{i:02d}'}for i in range(1,6)]
  request=str(uuid.uuid4());result=blind.verify(c,'finish',v,valid,request)
  assert result['phase']=='completed'
  assert blind.review(c)['review']=='pending'
  b.expect_error(lambda:blind.export(c),'PT409')
  assert blind.verify(c,'finish',v,valid,request)==result
  print('PASS order ceiling differs from preparation Qty; within-order mismatches still require Store approval/export lock',flush=True)
  assert c.execute(f'select jsonb_agg(to_jsonb(a)order by a.line_id,a.batch_no) from {b.PRIVATE}.allocations a').fetchone()[0]!=before # preparation shrank picked allocations
  alloc=c.execute(f'select jsonb_agg(to_jsonb(a)order by a.line_id,a.batch_no) from {b.PRIVATE}.allocations a').fetchone()[0]
  # Original receipt replays unchanged even if current source is reduced later.
  c.execute(f"update {b.SOURCE}.product_movement_history set qty=1 where branch='A' and item_code='P01' and movement_type='daily_order'")
  assert blind.verify(c,'finish',v,valid,request)==result
  assert c.execute(f'select jsonb_agg(to_jsonb(a)order by a.line_id,a.batch_no) from {b.PRIVATE}.allocations a').fetchone()[0]==alloc
  c.execute('set role anon')
  b.expect_error(lambda:c.execute(f"select {b.PRIVATE}.verification_count_limits('A',current_date,'Medicine')"),'42501')
  c.execute('reset role')
  print('PASS immutable receipt replay, unchanged scan allocations, anonymous denial',flush=True)
 finally:
  c.execute('reset role')
  c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
  c.close()
if __name__=='__main__':main()
