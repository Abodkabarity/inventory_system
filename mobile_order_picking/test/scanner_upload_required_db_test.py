"""Uploaded-item preparation references, disposable fixture schemas only."""
import json,uuid
from pathlib import Path
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import export_priority_db_test as fixture
import export_batch_refresh_db_test as batches
import export_priority_overbooked_db_test as overbooked
import export_positive_expiry_db_test as expiry
import mobile_retained_updates_db_test as updates
from verification_prepared_comparison_db_test import MIGRATION as BASE,verify,line
from category_handoff_db_test import claim,CLIENT_B
from psycopg.types.json import Jsonb
REFERENCE=next((b.ROOT/'supabase/migrations').glob('*_verification_uploaded_item_reference.sql'))

MIGRATION=next((b.ROOT/'supabase/migrations').glob('*_scanner_requires_preparation_upload.sql'))

def main():
 c=b.connect()
 try:
  fixture.prepare_fixture(c)
  with c.transaction():
   for p in [fixture.MIGRATION,overbooked.MIGRATION,expiry.MIGRATION,b.ROOT/'supabase/migrations/20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql',BASE]:sm.install(c,p)
  c.execute(f"update {b.SOURCE}.product_movement_history set qty=100 where branch='B'and movement_type='daily_order'");bg.drain(c)
  c.execute(f"update {b.PRIVATE}.lines set expected_qty=100,revision=revision+1 where branch='B'")
  token=claim(c,branch='B')['claim_id'];batches.downloaded(c,token,'B')
  before=batches.state(c)
  with c.transaction():
   sm.install(c,REFERENCE)
   sm.install(c,MIGRATION)
  assert batches.state(c)==before
  directory=lambda:c.execute(f"select {b.SOURCE}.mobile_verify_directory((now()at time zone 'Asia/Dubai')::date)").fetchone()[0]
  section=lambda:next(s for br in directory()['branches']if br['branch']=='B'for s in br['sections']if s['category']=='Medicine')
  assert not section()['ready']
  b.expect_error(lambda:verify(c,'claim'),'PT409')
  # No fabricated zero for unuploaded products; whole-section Finish stays locked.
  one=updates.row(line(c,'P01'),1)
  first=batches.downloaded(c,token,'B','sync',[one]);assert not first['completed']
  assert section()['ready']
  v=verify(c,'claim');assert not v['preparation_complete']and v['prepared_counts']=={'P01':1}
  b.expect_error(lambda:verify(c,'leave',v,[dict(item_code='P02',qty=1,barcode='P02')],str(uuid.uuid4())),'PT422')
  assert c.execute(f"select counts from {b.PRIVATE}.verifications where branch='B'").fetchone()[0]==[]
  partial=verify(c,'limits',v)
  assert not partial['preparation_complete']and partial['prepared_counts']=={'P01':1}
  assert verify(c,'heartbeat',v)['prepared_counts']=={'P01':1}
  assert set(partial['count_limits'].values())=={100}
  assert all('prepared_counts'not in p and 'qty'not in p for p in v['catalog'])
  b.expect_error(lambda:verify(c,'limits',{**v,'claim_id':str(uuid.uuid4())}),'PT409')
  remaining=[updates.row(line(c,f'P{i:02d}'),1)for i in range(2,6)]
  assert batches.downloaded(c,token,'B','sync',remaining)['completed']
  full=verify(c,'limits',v);assert full['preparation_complete']and full['prepared_counts']=={f'P{i:02d}':1 for i in range(1,6)}
  counts=[dict(item_code=f'P{i:02d}',qty=1,barcode=f'P{i:02d}')for i in range(1,6)]
  result=verify(c,'finish',v,counts,str(uuid.uuid4()));assert result['phase']=='completed'
  assert c.execute(f"select review from {b.PRIVATE}.verifications where branch='B'").fetchone()[0]=='matched'
  print('PASS claim locked before upload; partial upload unlocks directory/claim; unuploaded save denied atomically; uploaded item has a reference during partial preparation; unuploaded omitted; owned heartbeat/limits fenced; full completion/matched scan unchanged',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
  print('Disposable test schemas removed',flush=True)
if __name__=='__main__':main()
