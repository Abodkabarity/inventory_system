"""Nonpositive duplicate batch rows cannot choose export expiry. Isolated only."""
import json
import batch_reservations_db_test as b
import store_monitor_db_test as sm
import export_priority_db_test as priority
import export_batch_refresh_db_test as batches
import export_priority_overbooked_db_test as overbooked

MIGRATION=b.ROOT/'supabase/migrations/20261214082229_export_positive_stock_expiry.sql'
OUT=b.ROOT/'outputs/export_positive_expiry_20261214'

def main():
 OUT.mkdir(parents=True,exist_ok=True)
 (OUT/'fixture.json').write_text(json.dumps({'source':b.SOURCE,'private':b.PRIVATE}),encoding='utf-8')
 print('Disposable fixture:',b.SOURCE,flush=True)
 c=b.connect()
 try:
  priority.prepare_fixture(c)
  with c.transaction():
   sm.install(c,priority.MIGRATION);sm.install(c,overbooked.MIGRATION)
  original=batches.state(c)
  # Same batch number: positive future stock plus a zero row already expired.
  batches.batch(c,'P01','0001',0,-5)
  # MOOV case: zero earlier future expiry must not override positive later expiry.
  batches.batch(c,'P02','0001',0,5)
  # An earlier positive bucket is too small after other holds. Never sum its
  # quantity into the later bucket or choose its date for the whole export.
  batches.batch(c,'P02','0001',1,15)
  # Unknown expiry belongs to the positive stock; no invented date from zero.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set expiry_date=null where item_code='P03'and batch_no='0001'")
  batches.batch(c,'P03','0001',0,3)
  # Preserve the negative row in signed Qty while ignoring its expiry.
  batches.batch(c,'P04','0001',-1,-3)
  batches.publish(c,'b')
  old=batches.export(c)
  assert next(x for x in old['rows']if x['item_code']=='P02')['expiry_date']!=str(c.execute("select (now()at time zone 'Asia/Dubai')::date+30").fetchone()[0])
  assert next(x for x in old['rows']if x['item_code']=='P01')['batch_no']!='0001'
  with c.transaction():sm.install(c,MIGRATION)
  assert batches.state(c)==original
  result=batches.export(c)
  # Previously displaced P01 follows its still-valid final plan; positive stock
  # readers must nevertheless expose original 0001 with its correct date.
  expected=str(c.execute("select (now()at time zone 'Asia/Dubai')::date+30").fetchone()[0])
  assert next(x for x in result['rows']if x['item_code']=='P02')['expiry_date']==expected
  assert next(x for x in result['rows']if x['item_code']=='P03')['expiry_date']is None
  assert next(x for x in result['rows']if x['item_code']=='P02')['batch_qty']==2
  for row in result['rows']:
   assert c.execute(f"select exists(select 1 from {b.SOURCE}.stk_ledger_batch where item_code=%s and batch_no=%s and actual_qty>0 and expiry_date is not distinct from %s::date)",
    (row['item_code'],row['batch_no'],row['expiry_date'])).fetchone()[0]
  assert c.execute(f"select available_qty from {b.PRIVATE}.stock('P04')where batch_no='0001'").fetchone()[0]==3
  assert c.execute(f"select available_qty from {b.PRIVATE}.export_stock(%s,'P04',(now()at time zone 'Asia/Dubai')::date)where batch_no='0001'",(next(x['id']for x in priority.receiver(c)if x['item_code']=='P04'),)).fetchone()[0]==3
  for fn in ['stock','export_stock','export_stock_unclamped']:
   args="'P01'"if fn=='stock'else f"'{priority.receiver(c)[0]['id']}'::uuid,'P01',(now()at time zone 'Asia/Dubai')::date"
   # Stock/date choice is independent of this recipient ID; no RPC write.
   rows=c.execute(f'select batch_no,expiry_date from {b.PRIVATE}.{fn}({args})').fetchall()
   assert str(next(e for batch,e in rows if batch=='0001'))==expected
  before=batches.extra_state(c)
  assert batches.export(c)==result and batches.extra_state(c)==before
  assert batches.state(c)==original
  # Force a shortage: normal rollback still applies with the corrected date.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P05'")
  batches.publish(c,'c');before=batches.extra_state(c)
  b.expect_error(lambda:batches.export(c),'PT409');assert batches.extra_state(c)==before
  (OUT/'result.json').write_text(json.dumps({'success':True,'zero_expired_row_ignored':True,'zero_future_date_ignored':True,
   'unknown_positive_expiry_preserved':True,'negative_quantity_preserved':True,'repeat_idempotent':True,
   'prepared_evidence_unchanged':True,'shortage_rollback':True,'rows':result['rows']},indent=2),encoding='utf-8')
  print('PASS zero/negative date selection, unknown expiry, normal stock/raw reclaim readers, unchanged physical evidence, repeat and shortage rollback',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
  print('Disposable fixture removed.',flush=True)
if __name__=='__main__':main()
