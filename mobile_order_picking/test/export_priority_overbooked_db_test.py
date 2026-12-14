"""Regression for actual 10 / receiver 1 / untouched donors 16+2. Isolated only."""
import json,time,uuid
import batch_reservations_db_test as b
import store_monitor_db_test as sm
import export_priority_db_test as priority
import export_batch_refresh_db_test as batches
import blind_verification_db_test as blind
from category_handoff_db_test import CLIENT_B

MIGRATION=b.ROOT/'supabase/migrations/20261214081040_export_priority_overbooked_release.sql'
OUT=b.ROOT/'outputs/export_overbooked_20261214'

def main():
 OUT.mkdir(parents=True,exist_ok=True)
 (OUT/'fixture.json').write_text(json.dumps({'source':b.SOURCE,'private':b.PRIVATE}),encoding='utf-8')
 print('Disposable fixture:',b.SOURCE,flush=True)
 c=b.connect()
 try:
  priority.prepare_fixture(c)
  with c.transaction():sm.install(c,priority.MIGRATION)
  # Construct the exact reported accounting state, without real branch data.
  c.execute(f"update {b.SOURCE}.product_movement_history set qty=case when branch='A'then 1 when branch='B'then 16 else 2 end where item_code='P01'")
  c.execute(f"update {b.SOURCE}.mobile_order_pick_results set picked_qty=1,expected_qty=1 where branch='A'and item_code='P01'")
  c.execute(f"update {b.PRIVATE}.allocations a set qty=case when l.branch='A'then 1 else 16 end from {b.PRIVATE}.lines l where l.id=a.line_id and l.item_code='P01'")
  c.execute(f"update {b.PRIVATE}.lines set qty=case when branch='A'then 1 else 16 end,expected_qty=case when branch='A'then 1 else 16 end where item_code='P01'")
  c.execute(f"update {b.SOURCE}.branches set is_active=true where branch_name='C'")
  c.execute(f"""insert into {b.PRIVATE}.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,qty,status,offline_prefetched)
   values('C',(now()at time zone 'Asia/Dubai')::date,'Medicine','P01','00000000-0000-0000-0000-000000000000','Order reservation',2,2,'reserved',true)""")
  c.execute(f"insert into {b.PRIVATE}.allocations(line_id,item_code,batch_no,expiry_date,qty)select id,'P01','0001',(now()at time zone 'Asia/Dubai')::date+30,2 from {b.PRIVATE}.lines where branch='C'and item_code='P01'")
  v=blind.verify(c,name='Independent verifier')
  counts=[dict(item_code=f'P{i:02d}',qty=1 if i==1 else 2,barcode=f'P{i:02d}')for i in range(1,6)]
  blind.verify(c,'finish',v,counts,str(uuid.uuid4()),name='Independent verifier')
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no='0001'then 10 else 0 end where item_code='P01'")
  batches.publish(c,'b')
  receiver=priority.receiver(c);before=batches.state(c)
  b.expect_error(lambda:batches.export(c),'PT409')
  assert batches.state(c)==before
  print('PASS reproduced the reported 10/1/16+2 failure with rollback',flush=True)
  with c.transaction():sm.install(c,MIGRATION)
  # A late failure must still roll back a larger nine-unit release.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P05'")
  batches.publish(c,'c');before=batches.state(c)
  b.expect_error(lambda:batches.export(c),'PT409');assert batches.state(c)==before
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=5 where item_code='P05'and batch_no='0001'")
  batches.publish(c,'d')
  started=time.perf_counter();result=batches.export(c);elapsed=round((time.perf_counter()-started)*1000,2)
  assert next(x for x in result['rows']if x['item_code']=='P01')['batch_qty']==1
  assert priority.donor(c,'P01')['qty']==7 and priority.donor(c,'P01')['expected_qty']==16
  assert c.execute(f"select qty from {b.PRIVATE}.lines where branch='C'and item_code='P01'").fetchone()[0]==2
  assert priority.receiver(c)==receiver
  assert c.execute(f"select sum(a.qty)from {b.PRIVATE}.allocations a where a.item_code='P01'and a.batch_no='0001'").fetchone()[0]==10
  before=batches.state(c);extra=batches.extra_state(c)
  assert batches.export(c)==result and batches.state(c)==before and batches.extra_state(c)==extra
  assert c.execute(f"select count(*)from {b.PRIVATE}.events where action='export_priority_release'").fetchone()[0]==1
  c.execute('set role authenticated')
  b.expect_error(lambda:c.execute(f"select *from {b.PRIVATE}.export_stock_unclamped(null,'P01',current_date)"),'42501')
  c.execute('reset role')
  data={'success':True,'actual_stock':10,'receiver':1,'donor_16_remaining':7,'donor_2_remaining':2,'released':9,'repeat_idempotent':True,'late_failure_rollback':True,'export_round_trip_ms':elapsed}
  (OUT/'result.json').write_text(json.dumps(data,indent=2),encoding='utf-8');print(json.dumps(data,indent=2),flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
  print('Disposable fixture removed.',flush=True)
if __name__=='__main__':main()
