"""Unreadable physical quantities and missing-scan gate, disposable schemas only."""
import json,time,uuid
from pathlib import Path
from psycopg.types.json import Jsonb
import psycopg
import batch_reservations_db_test as b
import export_priority_db_test as fixture
import export_batch_refresh_db_test as batches
import export_priority_overbooked_db_test as overbooked
import export_positive_expiry_db_test as expiry
import store_monitor_db_test as sm
import mobile_retained_updates_db_test as updates
from category_handoff_db_test import auth,claim,CLIENT_A,CLIENT_B
from branch_completion_db_test import action
MIGRATION=b.ROOT/'supabase/migrations/20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql'
OUT=b.ROOT/'outputs/unreadable_qty_finish_20261215'
def line(c,code):
 return c.execute(f"select to_jsonb(l)from {b.PRIVATE}.lines l where branch='B'and item_code=%s",(code,)).fetchone()[0]
def verify(c,act='claim',v=None,counts=None,request=None):
 return c.execute(f"select {b.SOURCE}.mobile_verify(%s,'B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Independent B',%s,%s,%s,%s,%s)",
  (act,CLIENT_B,(v or {}).get('claim_id'),(v or {}).get('generation'),request,Jsonb(counts or []))).fetchone()[0]
def upload(c,token,rows,request=None):
 return c.execute(f"select {b.SOURCE}.mobile_pick_offline('sync','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",
  (CLIENT_A,token,request or str(uuid.uuid4()),Jsonb(rows))).fetchone()[0]
def main():
 OUT.mkdir(parents=True,exist_ok=True)
 (OUT/'fixture.json').write_text(json.dumps({'source':b.SOURCE,'private':b.PRIVATE}),encoding='utf-8')
 print('Disposable fixture:',b.SOURCE,flush=True)
 c=b.connect()
 try:
  fixture.prepare_fixture(c)
  with c.transaction():
   sm.install(c,fixture.MIGRATION);sm.install(c,overbooked.MIGRATION);sm.install(c,expiry.MIGRATION)
  before=batches.state(c)
  with c.transaction():sm.install(c,MIGRATION)
  assert batches.state(c)==before
  untouched=fixture.receiver(c)
  auth(c);token=claim(c,branch='B')['claim_id'];batches.downloaded(c,token,'B')
  start_stock=c.execute(f"select sum(available_qty)from {b.PRIVATE}.stock('P01')").fetchone()[0]
  # The existing barcode-verified rescan path must not release a positive
  # unreadable physical allocation, and an exact normal amendment clears its flag.
  with c.transaction():
   c.execute("select set_config('mobile_picking.offline_write','allowed',true)")
   marked=action(c,token,'barcode_unreadable','P01',branch='B',revision=line(c,'P01')['revision'],qty=1)['line']
   scanned=action(c,token,'scan_reserve','P01',branch='B',revision=marked['revision'])['line']
   assert scanned['qty']==1 and scanned['barcode_unreadable']
   matched=action(c,token,'amend_pick','P01',branch='B',revision=scanned['revision'],qty=1)['line']
   assert matched['qty']==1 and not matched['barcode_unreadable']
  rows=[updates.row(line(c,'P01'),1,'barcode_unreadable'),updates.row(line(c,'P02'),0,'not_found')]
  rows[0]['barcode']='' # Unreadable really has no successful barcode verification.
  rid=str(uuid.uuid4());first=upload(c,token,rows,rid)
  assert upload(c,token,rows,rid)==first
  b.expect_error(lambda:upload(c,token,[dict(rows[0],qty=0)],rid),'PT409')
  assert line(c,'P01')['qty']==1 and line(c,'P01')['barcode_unreadable'] and line(c,'P01')['status']=='submitted'
  assert c.execute(f"select picked_qty,barcode_unreadable from {b.SOURCE}.mobile_order_pick_results where branch='B'and item_code='P01'").fetchone()==(1,True)
  assert c.execute(f"select sum(available_qty)from {b.PRIVATE}.stock('P01')").fetchone()[0]==start_stock
  # A later zero/reinstatement uses only this branch's retained capacity.
  upload(c,token,[updates.row(line(c,'P01'),0,'not_found')])
  assert line(c,'P01')['qty']==0 and line(c,'P01')['not_found']
  upload(c,token,[dict(updates.row(line(c,'P01'),1,'barcode_unreadable'),barcode='')])
  assert line(c,'P01')['qty']==1 and line(c,'P01')['barcode_unreadable']
  assert c.execute(f"select sum(available_qty)from {b.PRIVATE}.stock('P01')").fetchone()[0]==start_stock
  v=verify(c)
  b.expect_error(lambda:verify(c,'finish',v,[],str(uuid.uuid4())),'PT425')
  print('PASS positive unreadable Qty uploads with real allocations and flag; early finish remains blocked',flush=True)
  rows=[updates.row(line(c,'P03'),1),updates.row(line(c,'P04'),1),updates.row(line(c,'P05'),0,'barcode_unreadable')]
  assert batches.downloaded(c,token,'B','sync',rows)['completed']
  # Store may preserve or set an unreadable note on a real prepared quantity.
  l=line(c,'P01');request=str(uuid.uuid4())
  c.execute(f"select {b.SOURCE}.store_pick_correct(%s,%s,1,'barcode_unreadable',false,%s,'Verified physical product, unreadable barcode')",(l['id'],l['revision'],request))
  assert line(c,'P01')['barcode_unreadable'] and line(c,'P01')['qty']==1
  request=str(uuid.uuid4())
  try:verify(c,'finish',v,[],request)
  except psycopg.Error as e:
   assert e.sqlstate=='PT425';detail=json.loads(e.diag.message_detail)
  else:raise AssertionError('Missing scans accepted')
  assert detail['reason']=='unscanned_prepared'
  assert {x['item_code']for x in detail['items']}=={'P03','P04'}
  assert all(set(x)=={'item_code','name'}for x in detail['items'])
  assert not c.execute(f'select 1 from {b.PRIVATE}.verification_operations where request_id=%s',(request,)).fetchone()
  assert c.execute(f"select phase from {b.PRIVATE}.verifications where branch='B'").fetchone()[0]=='working'
  print('PASS missing prepared products block finish without leaking Qty; positive unreadable and Not found/zero excluded; no receipt committed',flush=True)
  counts=[dict(item_code='P03',qty=0,barcode='P03'),dict(item_code='P04',qty=1,barcode='P04')]
  b.expect_error(lambda:verify(c,'finish',v,[dict(item_code='P03',qty=2,barcode='P03')],str(uuid.uuid4())),'PT422')
  finish=str(uuid.uuid4());result=verify(c,'finish',v,counts,finish)
  assert verify(c,'finish',v,counts,finish)==result
  assert c.execute(f"select review from {b.PRIVATE}.verifications where branch='B'").fetchone()[0]=='pending'
  b.expect_error(lambda:batches.export(c,'B'),'PT409')
  review=c.execute(f"select {b.SOURCE}.store_verify_review('B',(now()at time zone 'Asia/Dubai')::date,'Medicine')").fetchone()[0]
  c.execute(f"select {b.SOURCE}.store_verify_review('B',(now()at time zone 'Asia/Dubai')::date,'Medicine','approve',%s,%s,%s,'Checked physical quantities and unreadable product',false)",(review['revision'],review['hash'],str(uuid.uuid4())))
  exported=batches.export(c,'B')
  assert {x['item_code']for x in exported['rows']}=={'P01','P03','P04'}
  assert fixture.receiver(c)==untouched
  c.execute('set role authenticated')
  b.expect_error(lambda:c.execute(f"select {b.PRIVATE}.prepare_unreadable('B',current_date,'Medicine','Picker A','P01',1,1,gen_random_uuid(),'',false)"),'42501')
  c.execute('reset role')
  (OUT/'sql_result.json').write_text(json.dumps({'passed':True,'missing_products':detail['items'],'exported':exported['rows'],'other_branch_unchanged':True,'positive_unreadable_exempt':True,'explicit_zero_scan_checked':True},default=str,indent=2),encoding='utf-8')
  print('PASS explicit checked zero can finish for Store review; ceilings/review/export/replay/private access intact; other branch unchanged',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
  print('Disposable fixture removed.',flush=True)
if __name__=='__main__':main()
