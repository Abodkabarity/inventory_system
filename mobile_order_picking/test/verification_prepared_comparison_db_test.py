"""Preparation comparison metadata and unchanged server gates, disposable schemas only."""
import json,uuid,time
from psycopg.types.json import Jsonb
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import export_priority_db_test as fixture
import export_batch_refresh_db_test as batches
import export_priority_overbooked_db_test as overbooked
import export_positive_expiry_db_test as expiry
import mobile_retained_updates_db_test as updates
from category_handoff_db_test import auth,claim,CLIENT_A,CLIENT_B
MIGRATION=b.ROOT/'supabase/migrations/20261215075802_verification_prepared_comparison_reference.sql'
OUT=b.ROOT/'outputs/verification_prepared_comparison_20261215'
def verify(c,act,v=None,counts=None,request=None):
 return c.execute(f"select {b.SOURCE}.mobile_verify(%s,'B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Independent B',%s,%s,%s,%s,%s)",(act,CLIENT_B,(v or {}).get('claim_id'),(v or {}).get('generation'),request,Jsonb(counts or []))).fetchone()[0]
def line(c,code):return c.execute(f"select to_jsonb(l)from {b.PRIVATE}.lines l where branch='B'and item_code=%s",(code,)).fetchone()[0]
def main():
 OUT.mkdir(parents=True,exist_ok=True);c=b.connect()
 try:
  fixture.prepare_fixture(c)
  with c.transaction():
   for p in[fixture.MIGRATION,overbooked.MIGRATION,expiry.MIGRATION,b.ROOT/'supabase/migrations/20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql']:sm.install(c,p)
  c.execute(f"update {b.SOURCE}.product_movement_history set qty=2 where branch='B'and movement_type='daily_order'");bg.drain(c)
  c.execute(f"update {b.PRIVATE}.lines set expected_qty=2,revision=revision+1 where branch='B'")
  token=claim(c,branch='B')['claim_id'];batches.downloaded(c,token,'B')
  physical=batches.state(c)
  with c.transaction():sm.install(c,MIGRATION)
  assert batches.state(c)==physical
  v=verify(c,'claim');assert not v['preparation_complete']and v['prepared_counts']is None
  assert set(v['count_limits'].values())=={2}
  assert 'prepared_counts'not in json.dumps(v['catalog'])and 'expected_qty'not in json.dumps(v['catalog'])
  early_version=v['preparation_version']
  rows=[updates.row(line(c,f'P{i:02d}'),1)for i in range(1,6)]
  assert batches.downloaded(c,token,'B','sync',rows)['completed']
  reference=verify(c,'limits',v);assert reference['preparation_complete']
  assert reference['prepared_counts']=={f'P{i:02d}':1 for i in range(1,6)}
  assert set(reference['count_limits'].values())=={2}and reference['preparation_version']!=early_version
  assert verify(c,'heartbeat',v)['prepared_counts']==reference['prepared_counts']
  # A scanner cannot use another device's claim to obtain its validation metadata.
  wrong={**v,'claim_id':str(uuid.uuid4())}
  b.expect_error(lambda:verify(c,'limits',wrong),'PT409')
  # Counts match actual 1, not order 2: auto match and export remain usable.
  counts=[dict(item_code=f'P{i:02d}',barcode=f'P{i:02d}',qty=1)for i in range(1,6)]
  b.expect_error(lambda:verify(c,'finish',v,[dict(item_code='P01',barcode='P01',qty=3)],str(uuid.uuid4())),'PT422')
  request=str(uuid.uuid4());result=verify(c,'finish',v,counts,request)
  assert verify(c,'finish',v,counts,request)==result
  assert c.execute(f"select review from {b.PRIVATE}.verifications where branch='B'").fetchone()[0]=='matched'
  exported=batches.export(c,'B');assert len(exported['rows'])==5 and all(x['quantity']==1 for x in exported['rows'])
  # Store correction changes the reference version and invalidates old approval.
  old=reference['preparation_version'];l=line(c,'P01')
  c.execute(f"select {b.SOURCE}.store_pick_correct(%s,%s,2,'prepared',false,%s,'Checked physical quantity')",(l['id'],l['revision'],str(uuid.uuid4())))
  reopened=verify(c,'claim');assert reopened['prepared_counts']['P01']==2 and reopened['preparation_version']!=old
  assert c.execute(f"select review from {b.PRIVATE}.verifications where branch='B'").fetchone()[0]=='pending'
  b.expect_error(lambda:batches.export(c,'B'),'PT409')
  # A known old/offline count difference still goes to Store review, never bypasses it.
  verify(c,'finish',reopened,counts,str(uuid.uuid4()))
  assert c.execute(f"select review from {b.PRIVATE}.verifications where branch='B'").fetchone()[0]=='pending'
  b.expect_error(lambda:batches.export(c,'B'),'PT409')
  c.execute('set role authenticated')
  b.expect_error(lambda:c.execute(f"select {b.PRIVATE}.verification_prepared_comparison('B',current_date,'Medicine')"),'42501')
  c.execute('reset role')
  (OUT/'sql_result.json').write_text(json.dumps({'passed':True,'order_qty':2,'prepared_qty':1,'matching_scan_qty':1,'matched_export_rows':len(exported['rows']),'old_difference_review_locked':True,'metadata_owner_fencing':True},indent=2),encoding='utf-8')
  print('PASS early scan has no final reference; final preparation 1/order 2 matches scan 1; version refresh, order ceiling, replay, Store review/export and private access preserved',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close();print('Disposable fixture removed.',flush=True)
if __name__=='__main__':main()
