"""Batch annotations through real save/upload/report RPCs in disposable schemas."""
import json,time,uuid
import batch_reservations_db_test as b
import export_priority_db_test as f
import export_batch_refresh_db_test as batches
import export_priority_overbooked_db_test as over
import export_positive_expiry_db_test as expiry
import whole_box_batches_db_test as whole
import store_monitor_db_test as sm
from category_handoff_db_test import claim,auth,CLIENT_A
from psycopg.types.json import Jsonb
MIGRATION=next((b.ROOT/'supabase/migrations').glob('*_preparation_batch_issues_report.sql'))

def main():
 c=b.connect()
 try:
  print('Preparing isolated batch-issues fixture',flush=True)
  f.prepare_fixture(c)
  with c.transaction():
   for p in [f.MIGRATION,over.MIGRATION,expiry.MIGRATION,
    b.ROOT/'supabase/migrations/20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql',
    b.ROOT/'supabase/migrations/20261215070409_shared_preparation_batch_capacity.sql',
    b.ROOT/'supabase/migrations/20261215073021_shared_preparation_claim_lifecycle_fix.sql',
    b.ROOT/'supabase/migrations/20261215082925_store_shared_preparation_correction.sql',whole.MIGRATION,MIGRATION]:
    sm.install(c,p)
  print('PASS new schema with existing allocation and offline rules',flush=True)
  def line(code):
   return c.execute(f"select to_jsonb(l) from {b.PRIVATE}.lines l where branch='B' and item_code=%s",(code,)).fetchone()[0]
  def report():
   return c.execute(f"select {b.SOURCE}.store_pick_batch_issues_report((now()at time zone 'Asia/Dubai')::date)").fetchone()[0]['rows']
  t=claim(c,branch='B')['claim_id']
  def sync(rows,request=None):
   return c.execute(f"select {b.SOURCE}.mobile_pick_offline('sync','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",
    (CLIENT_A,t,request or str(uuid.uuid4()),Jsonb(rows))).fetchone()[0]
  l=line('P01');note=[{'batch_no':'0001','qty':1}];req=str(uuid.uuid4())
  def direct(notes=note,request=req):
   return c.execute(f"select {b.SOURCE}.mobile_pick_batch_reported(%s,%s,'confirm_pick','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A','P01',1,%s,%s,'P01',false,%s)",
    (CLIENT_A,t,l['revision'],request,Jsonb(notes))).fetchone()[0]
  result=direct();assert result['line']['missing_batches']==note
  before=line('P01');assert direct()==result and line('P01')==before
  b.expect_error(lambda:direct([],req),'PT409')
  assert report()==[]
  print('PASS direct save, exact replay and uploaded-only reporting',flush=True)
  download=batches.downloaded(c,t,'B')
  initial={x['item_code']:x for x in download['lines']}
  rows=[dict(item_code=code,revision=value['revision'],qty=0 if code=='P03' else 1,
    outcome='not_found' if code=='P03' else 'prepared',barcode=code,returned=False)
    for code,value in initial.items()]
  for row in rows:
   if row['item_code']=='P02':row['missing_batches']=note
  request=str(uuid.uuid4())
  bad=[dict(row) for row in rows];bad[-1]['missing_batches']=note+note
  before=[line(code) for code in initial]
  b.expect_error(lambda:sync(bad),'22023')
  assert [line(code) for code in initial]==before
  started=time.perf_counter()
  saved=sync(rows,request)
  elapsed=round((time.perf_counter()-started)*1000)
  assert saved['completed']
  assert sync(rows,request)==saved
  assert line('P01')['missing_batches']==note and line('P02')['missing_batches']==note
  assert line('P03')['not_found'] and line('P03')['qty']==0
  assert all(line(code)['qty']==1 for code in ['P01','P02','P04','P05'])
  assert [(r['item_code'],r['batch_no'],r['prepared_by'])for r in report()]==[('P01','0001','Picker A'),('P02','0001','Picker A')]
  print(f'PASS atomic full upload, normal Qty/Not found, preserved legacy payload, two report rows, replay; sync {elapsed}ms',flush=True)
  # Editing only the marker after completion reuses the existing reopen/submit lifecycle.
  current=line('P02')
  c.execute(f"select {b.SOURCE}.mobile_pick_offline('edit_prepare','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",
   (CLIENT_A,t,str(uuid.uuid4()),Jsonb([{'item_code':'P02','revision':current['revision']}])))
  changes=[dict(item_code='P02',revision=current['revision'],qty=1,outcome='prepared',barcode='P02',returned=False,missing_batches=[])]
  assert sync(changes)['completed']
  assert line('P02')['qty']==1 and line('P02')['missing_batches']==[]
  assert sync(rows,request)==saved
  assert line('P02')['missing_batches']==[]
  assert len(report())==1
  print('PASS metadata-only edit/reupload and stale receipt cannot resurrect a cleared note',flush=True)
  c.execute('set role anon')
  b.expect_error(report,'42501')
  c.execute('reset role');auth(c,b.USER_B)
  # Store test user has Store access; scanner role must be refused by monitor authorization.
  c.execute(f"update {b.SOURCE}.app_users set role='Store Scanner' where user_id=%s",(b.USER_B,))
  b.expect_error(report,'42501')
  c.execute('reset role')
  print('PASS anonymous/scanner report denial',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role')
  c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
  c.close()
  print('Isolated fixture removed',flush=True)
if __name__=='__main__':main()
