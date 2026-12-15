"""Store shared positive-batch correction, disposable schemas only."""
import json,uuid
from psycopg.types.json import Jsonb
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import export_priority_db_test as f
import export_batch_refresh_db_test as batches
import export_priority_overbooked_db_test as overbooked
import export_positive_expiry_db_test as expiry
import mobile_retained_updates_db_test as updates
from category_handoff_db_test import claim,CLIENT_B
MIGRATION=b.ROOT/'supabase/migrations/20261215082925_store_shared_preparation_correction.sql'
OUT=b.ROOT/'outputs/store_shared_correction_20261215'
def line(c,code):return c.execute(f"select to_jsonb(l)from {b.PRIVATE}.lines l where branch='B'and item_code=%s",(code,)).fetchone()[0]
def correct(c,code,qty,outcome='prepared',request=None):
 l=line(c,code)
 return c.execute(f"select {b.SOURCE}.store_pick_correct(%s,%s,%s,%s,false,%s,'Store checked the physical product')",(l['id'],l['revision'],qty,outcome,request or str(uuid.uuid4()))).fetchone()[0]
def main():
 c=b.connect();OUT.mkdir(parents=True,exist_ok=True)
 try:
  f.prepare_fixture(c)
  with c.transaction():
   for p in[f.MIGRATION,overbooked.MIGRATION,expiry.MIGRATION,b.ROOT/'supabase/migrations/20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql',b.ROOT/'supabase/migrations/20261215070409_shared_preparation_batch_capacity.sql',b.ROOT/'supabase/migrations/20261215073021_shared_preparation_claim_lifecycle_fix.sql']:sm.install(c,p)
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when item_code='P01'and batch_no='0001'then 3 else 0 end where item_code in('P01','P02')")
  batches.publish(c,'b');bg.drain(c)
  c.execute(f"delete from {b.PRIVATE}.allocations a using {b.PRIVATE}.lines l where a.line_id=l.id and l.branch='B'and l.item_code in('P01','P02')")
  c.execute(f"update {b.PRIVATE}.lines set qty=0 where branch='B'and item_code in('P01','P02')")
  cid=c.execute(f"insert into {b.PRIVATE}.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty,offline_prefetched)values('C',(now()at time zone 'Asia/Dubai')::date,'Medicine','P01',%s,'Offline C',1,'reserved',1,true)returning id",(b.USER_B,)).fetchone()[0]
  c.execute(f"insert into {b.PRIVATE}.allocations(line_id,item_code,batch_no,expiry_date,qty)select %s,'P01','0001',expiry_date,1 from {b.SOURCE}.stk_ledger_batch where item_code='P01'and batch_no='0001'limit 1",(cid,))
  token=claim(c,branch='B')['claim_id'];batches.downloaded(c,token,'B')
  rows=[updates.row(line(c,f'P{i:02d}'),0 if i<3 else 1,'not_found'if i<3 else 'prepared')for i in range(1,6)]
  assert batches.downloaded(c,token,'B','sync',rows)['completed']
  original_a=f.receiver(c);original_c=c.execute(f'select to_jsonb(l)from {b.PRIVATE}.lines l where id=%s',(cid,)).fetchone()[0]
  before=batches.state(c);b.expect_error(lambda:correct(c,'P01',1),'PT409');assert batches.state(c)==before
  print('PASS reproduced Store correction rejection despite real positive stock held by other branches',flush=True)
  with c.transaction():sm.install(c,MIGRATION)
  assert batches.state(c)==before
  l=line(c,'P01');request=str(uuid.uuid4())
  args=(l['id'],l['revision'],request)
  q=f"select {b.SOURCE}.store_pick_correct(%s,%s,1,'barcode_unreadable',false,%s,'Store checked the physical product')"
  result=c.execute(q,args).fetchone()[0];assert c.execute(q,args).fetchone()[0]==result
  assert line(c,'P01')['qty']==1 and line(c,'P01')['barcode_unreadable']
  assert f.receiver(c)==original_a and c.execute(f'select to_jsonb(l)from {b.PRIVATE}.lines l where id=%s',(cid,)).fetchone()[0]==original_c
  with c.transaction(force_rollback=True):
   c.execute(f"update {b.PRIVATE}.category_claims set active=true,offline_pinned=true where claim_id=%s",(token,))
   payload=c.execute(f"select {b.PRIVATE}.offline_update_payload('B',(now()at time zone 'Asia/Dubai')::date,'Medicine')").fetchone()[0]
   assert payload['budgets']['P01']['qty']==1 # Stale unused shared proposal cannot double the order capacity.

  b.expect_error(lambda:correct(c,'P01',2),'PT409')
  before=batches.state(c);b.expect_error(lambda:correct(c,'P02',1),'PT409');assert batches.state(c)==before
  print('PASS Store accepts positive shared batch; original order limit, zero-stock refusal, exact replay and other branch evidence preserved',flush=True)
  v=c.execute(f"select {b.SOURCE}.mobile_verify('claim','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Independent verifier B',%s)",(CLIENT_B,)).fetchone()[0]
  counts=[dict(item_code=f'P{i:02d}',barcode=f'P{i:02d}',qty=1)for i in[1,3,4,5]]
  c.execute(f"select {b.SOURCE}.mobile_verify('finish','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Independent verifier B',%s,%s,%s,%s,%s)",(CLIENT_B,v['claim_id'],v['generation'],str(uuid.uuid4()),Jsonb(counts)))
  b.expect_error(lambda:batches.export(c,'B'),'PT409')
  review=c.execute(f"select {b.SOURCE}.store_verify_review('B',(now()at time zone 'Asia/Dubai')::date,'Medicine')").fetchone()[0]
  c.execute(f"select {b.SOURCE}.store_verify_review('B',(now()at time zone 'Asia/Dubai')::date,'Medicine','approve',%s,%s,%s,'Physical product and unreadable issue checked',false)",(review['revision'],review['hash'],str(uuid.uuid4())))
  exported=batches.export(c,'B');assert next(x for x in exported['rows']if x['item_code']=='P01')['batch_no']=='0001'
  # Final actual-stock shortage must still abort; it cannot be hidden by shared plans.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P01'");batches.publish(c,'c')
  before=batches.extra_state(c);b.expect_error(lambda:batches.export(c,'B'),'PT409');assert batches.extra_state(c)==before
  # Positive but expired stock is not a valid fallback.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=10,expiry_date=(now()at time zone 'Asia/Dubai')::date-1 where item_code='P02'");batches.publish(c,'d')
  b.expect_error(lambda:correct(c,'P02',1),'PT409')
  assert line(c,'P02')['qty']==0
  (OUT/'sql_result.json').write_text(json.dumps({'passed':True,'old_failure_reproduced':True,'shared_store_correction':True,'unreadable_retained':True,'replay_exact':True,'other_work_unchanged':True,'approval_gate_intact':True,'real_export_shortage_blocks':True},indent=2))
  print('PASS unreadable review and approval gates; real-stock export coverage/rollback; expired and zero stock refused',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close();print('Disposable fixture removed.',flush=True)
if __name__=='__main__':main()
