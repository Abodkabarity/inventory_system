"""Export priority over untouched budgets, isolated schemas only."""
import json,time,uuid
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import store_retained_db_test as retained
import mobile_retained_updates_db_test as updates
import parallel_verification_db_test as parallel
import verification_count_limit_db_test as ceiling
import store_scanner_role_db_test as scanner
import blind_verification_db_test as blind
import verification_preparation_issues_db_test as issues
import export_batch_refresh_db_test as batches
from category_handoff_db_test import auth,claim,CLIENT_B
from psycopg.types.json import Jsonb

MIGRATION=b.ROOT/'supabase/migrations/20261214073120_export_priority_unstarted_reservations.sql'
OUT=b.ROOT/'outputs/export_priority_20261214'

def donor(c,code):
 return c.execute(f"select to_jsonb(l)from {b.PRIVATE}.lines l where branch='B'and item_code=%s",(code,)).fetchone()[0]
def receiver(c):
 return c.execute(f"select jsonb_agg(to_jsonb(l)order by l.id)from {b.PRIVATE}.lines l where branch='A'").fetchone()[0]
def donor_alloc(c,code):
 return c.execute(f"select a.batch_no,a.qty from {b.PRIVATE}.allocations a join {b.PRIVATE}.lines l on l.id=a.line_id where l.branch='B'and a.item_code=%s order by a.batch_no",(code,)).fetchall()

def prepare_fixture(c):
 bg.prepare(c)
 sql=blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
 c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
 with c.transaction():
  for path in[retained.MIGRATION,updates.MIGRATION,parallel.MIGRATION,
   b.ROOT/'supabase/migrations/20261211061849_mobile_verified_ledger_cycle_reset.sql',ceiling.MIGRATION]:sm.install(c,path)
 c.execute(f'alter table {b.SOURCE}.app_users add column branch_name text,add column zone text')
 sql=scanner.MIGRATION.read_text(encoding='utf-8').split('create function public.store_scanner_request_guard()')[0]
 with c.transaction():
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  sm.install(c,issues.MIGRATION);sm.install(c,batches.MIGRATION)
 c.execute(f"update {b.SOURCE}.product_movement_history set qty=case when branch='A'then 2 else 1 end where movement_type='daily_order'")
 c.execute(f"update {b.SOURCE}.order_submissions set status='submitted'where branch_name in('A','B')")
 auth(c);bg.marker(c);bg.drain(c)
 token=claim(c)['claim_id'];batches.downloaded(c,token,'A')
 rows=[updates.row(updates.line(c,f'P{i:02d}'),2)for i in range(1,6)]
 assert batches.downloaded(c,token,'A','sync',rows)['completed']
 v=blind.verify(c,name='Independent verifier')
 counts=[dict(item_code=f'P{i:02d}',qty=2,barcode=f'P{i:02d}')for i in range(1,6)]
 blind.verify(c,'finish',v,counts,str(uuid.uuid4()),name='Independent verifier')

def main():
 OUT.mkdir(parents=True,exist_ok=True)
 (OUT/'fixture.json').write_text(json.dumps({'source':b.SOURCE,'private':b.PRIVATE}),encoding='utf-8')
 print('Disposable fixture:',b.SOURCE,flush=True)
 c=b.connect()
 try:
  prepare_fixture(c)
  physical=receiver(c)
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no='0001'then 2 else 0 end where item_code='P01'")
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=2 where item_code='P02'and batch_no='0001'")
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set batch_no='ALT',actual_qty=3 where item_code='P02'and batch_no=''")
  batches.publish(c,'b')
  b.expect_error(lambda:batches.export(c),'PT409')
  with c.transaction():sm.install(c,MIGRATION)
  assert receiver(c)==physical
  # A simultaneous category claimant wins protection; export does not invert locks.
  before=donor(c,'P01')
  with b.connect()as busy:
   with busy.transaction():
    busy.execute(f"select pg_advisory_xact_lock(hashtextextended('mobile-category:'||(now()at time zone 'Asia/Dubai')::date||':B:Medicine',0))")
    started=time.perf_counter();b.expect_error(lambda:batches.export(c),'PT409')
    assert time.perf_counter()-started<5
  assert donor(c,'P01')==before
  print('PASS old shortage demonstrated; busy donor category is skipped without blocking or reservation writes',flush=True)
  # Failure at the final item must undo earlier donations and every audit/plan.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P05'")
  batches.publish(c,'c');before=batches.state(c);extra=batches.extra_state(c)
  b.expect_error(lambda:batches.export(c),'PT409')
  assert batches.state(c)==before and batches.extra_state(c)==extra
  assert not c.execute(f"select 1 from {b.PRIVATE}.events where action='export_priority_release'").fetchone()
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=5 where item_code='P05'and batch_no='0001'")
  batches.publish(c,'d')
  started=time.perf_counter();result=batches.export(c);elapsed=round((time.perf_counter()-started)*1000,2)
  assert all(r['batch_no']=='0001'and r['batch_qty']==2 for r in result['rows'])
  assert donor(c,'P01')['qty']==0 and donor(c,'P01')['expected_qty']==1
  assert donor(c,'P01')['status']=='reserved'and not donor(c,'P01')['not_found']
  assert donor_alloc(c,'P01')==[]  # Unassigned, never a fabricated blank batch.
  assert donor_alloc(c,'P02')==[('ALT',1)]
  assert donor(c,'P02')['qty']==1
  assert receiver(c)==physical
  audit=c.execute(f"select count(*)from {b.PRIVATE}.events where action='export_priority_release'").fetchone()[0]
  assert audit==2
  before=batches.state(c);extra=batches.extra_state(c)
  assert batches.export(c)==result and batches.state(c)==before and batches.extra_state(c)==extra
  assert c.execute(f"select count(*)from {b.PRIVATE}.events where action='export_priority_release'").fetchone()[0]==audit
  (OUT/'result.json').write_text(json.dumps({'success':True,'export_round_trip_ms':elapsed,'recipient_rows':result['rows'],
   'donor_without_stock':donor(c,'P01'),'donor_with_alternative':donor(c,'P02')},indent=2,default=str),encoding='utf-8')
  print(f'PASS priority export keeps prepared batch; donor gets ALT or zero capacity/no batch; expected order and receiver evidence intact; repeat idempotent; {elapsed}ms round trip',flush=True)
  # Active online claims and pinned offline work must never be displaced.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no='0001'then 2 else 0 end where item_code='P03'")
  batches.publish(c,'e');bg.drain(c)
  bt=claim(c,branch='B')['claim_id'];before=donor(c,'P03');alloc=donor_alloc(c,'P03')
  b.expect_error(lambda:batches.export(c),'PT409');assert donor(c,'P03')==before and donor_alloc(c,'P03')==alloc
  batches.downloaded(c,bt,'B');before=donor(c,'P03');alloc=donor_alloc(c,'P03')
  b.expect_error(lambda:batches.export(c),'PT409');assert donor(c,'P03')==before and donor_alloc(c,'P03')==alloc
  assert receiver(c)==physical
  c.execute('set role authenticated')
  b.expect_error(lambda:c.execute(f'select {b.PRIVATE}.export_donor_unstarted(l)from {b.PRIVATE}.lines l limit 1'),'42501')
  c.execute('reset role')
  print('PASS active/claimed/offline budgets protected, late failure rolls back donations, private helper access denied',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role')
  c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
  print('Disposable fixture removed.',flush=True)
if __name__=='__main__':main()
