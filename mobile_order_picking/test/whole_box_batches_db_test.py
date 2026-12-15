"""Whole BOX regression: disposable copied schemas; no real export or test orders."""
import sys,json,time,uuid
from pathlib import Path
import batch_reservations_db_test as b
import export_priority_db_test as f
import export_batch_refresh_db_test as batches
import store_monitor_db_test as sm
import export_priority_overbooked_db_test as over
import export_positive_expiry_db_test as expiry
MIGRATION=b.ROOT/'supabase/migrations/20261215094539_whole_box_batch_allocations.sql'
OUT=b.ROOT/'outputs/whole_box_batches_20261215'
def main():
 c=b.connect();started=time.perf_counter();print('Preparing disposable fixture',b.PRIVATE,flush=True)
 try:
  verify=f.blind.verify
  def legacy_verify(connection,*args,**kwargs):
   if not args:
    lid=connection.execute(f"select id from {b.PRIVATE}.lines where branch='A'and item_code='P01'").fetchone()[0]
    connection.execute(f"delete from {b.PRIVATE}.allocations where line_id=%s",(lid,))
    connection.execute(f"insert into {b.PRIVATE}.allocations values(%s,'P01','TINY',current_date+30,0.4),(%s,'P01','FULL',current_date+60,1.6)",(lid,lid))
   return verify(connection,*args,**kwargs)
  f.blind.verify=legacy_verify
  try:f.prepare_fixture(c)
  finally:f.blind.verify=verify
  with c.transaction():
   for p in[f.MIGRATION,over.MIGRATION,expiry.MIGRATION,b.ROOT/'supabase/migrations/20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql',b.ROOT/'supabase/migrations/20261215070409_shared_preparation_batch_capacity.sql',b.ROOT/'supabase/migrations/20261215073021_shared_preparation_claim_lifecycle_fix.sql',b.ROOT/'supabase/migrations/20261215082925_store_shared_preparation_correction.sql',MIGRATION]:sm.install(c,p)
  print('PASS migration compilation in isolated fixture',flush=True)
  # Old physical preparation is exactly 2, with fractional per-batch historical backing.
  lid=c.execute(f"select id from {b.PRIVATE}.lines where branch='A'and item_code='P01'").fetchone()[0]
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P01'")
  batches.batch(c,'P01','TINY',0.4,30);batches.batch(c,'P01','FULL',4.5,60);batches.publish(c,'a')
  physical=f.receiver(c)
  t=time.perf_counter();result=batches.export(c);elapsed=(time.perf_counter()-t)*1000
  p=[r for r in result['rows']if r['item_code']=='P01']
  assert [(r['batch_no'],r['batch_qty'])for r in p]==[('FULL',2)],p
  assert all(r['batch_qty']==int(r['batch_qty'])for r in result['rows'])
  assert f.receiver(c)==physical
  before=batches.extra_state(c);assert batches.export(c)==result and batches.extra_state(c)==before
  print('PASS fractional legacy plan repaired on export; 4.5 supplies whole BOX only; physical evidence and repeat idempotency preserved',flush=True)
  # Splitting whole takes is valid. Pool fractions from different batches are never combined.
  with c.transaction(force_rollback=True):
   c.execute(f"delete from {b.PRIVATE}.export_batch_plans where line_id=%s",(lid,));c.execute(f"delete from {b.PRIVATE}.export_batch_holds where line_id=%s",(lid,))
   c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no in('FULL','TINY')then 1.6 else 0 end where item_code='P01'")
   batches.publish(c,'b');r=batches.export(c);p=[x for x in r['rows']if x['item_code']=='P01'];assert len(p)==2 and all(x['batch_qty']==1 for x in p),p
  with c.transaction(force_rollback=True):
   c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no in('FULL','TINY')then 0.6 else 0 end where item_code='P01'");batches.publish(c,'c')
   before=batches.state(c);extra=batches.extra_state(c)
   try:
    with c.transaction():batches.export(c)
   except Exception as e:assert getattr(e,'sqlstate',None)=='PT409'
   else:raise AssertionError('Expected whole BOX shortage')
   assert batches.state(c)==before and batches.extra_state(c)==extra
  print('PASS 1.6+1.6 supplies 1+1; 0.6+0.6 cannot manufacture a whole BOX; shortage atomically rolls back',flush=True)
  # New regular stock view exposes only complete remaining boxes.
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no='FULL'then 8.5 else 0 end where item_code='P01'")
  assert all(q==int(q)for _,_,q in c.execute(f"select *from {b.PRIVATE}.stock('P01')"))
  # Direct protected quantity entry rejects fractions and preserves old state.
  before=batches.state(c)
  b.expect_error(lambda:c.execute(f"select {b.SOURCE}.store_pick_correct(%s,(select revision from {b.PRIVATE}.lines where id=%s),1.5,'prepared',false,%s,'')",(lid,lid,uuid.uuid4())),'22023')
  assert batches.state(c)==before
  print('PASS whole stock capacity and fractional Store input rejection',flush=True)
  # Legacy offline download/sync through real guarded RPCs, not direct helpers.
  from category_handoff_db_test import claim
  from mobile_retained_updates_db_test import row
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no='0001'then 4.5 else 0 end where item_code='P02'")
  batches.publish(c,'d');f.bg.drain(c)
  legacy=c.execute(f"select to_jsonb(l)from {b.PRIVATE}.lines l where branch='B'and item_code='P02'").fetchone()[0]
  c.execute(f"delete from {b.PRIVATE}.allocations where line_id=%s",(legacy['id'],))
  c.execute(f"insert into {b.PRIVATE}.allocations values(%s,'P02','TINYOLD',current_date+20,0.4),(%s,'P02','0001',current_date+30,0.6)",(legacy['id'],legacy['id']))
  token=claim(c,branch='B')['claim_id'];download=batches.downloaded(c,token,'B')
  assert download['batch_unit']=='whole_box_v1'and download['budgets']['P02']['qty']==1,download
  assert all(a['qty']==int(a['qty'])for x in download['budgets'].values()for a in x['allocations'])
  legacy=c.execute(f"select to_jsonb(l)from {b.PRIVATE}.lines l where branch='B'and item_code='P02'").fetchone()[0]
  request=str(uuid.uuid4());rows=[row(legacy,1)]
  from category_handoff_db_test import CLIENT_A
  from psycopg.types.json import Jsonb
  def sync_once():return c.execute(f"select {b.SOURCE}.mobile_pick_offline('sync','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",(CLIENT_A,token,request,Jsonb(rows))).fetchone()[0]
  saved=sync_once();assert sync_once()==saved
  actual=c.execute(f"select qty,status from {b.PRIVATE}.lines where id=%s",(legacy['id'],)).fetchone();assert actual==(1,'submitted'),actual
  allocations=c.execute(f"select batch_no,qty from {b.PRIVATE}.allocations where line_id=%s",(legacy['id'],)).fetchall();assert allocations==[('0001',1)],allocations
  print('PASS real owned offline download/sync repairs legacy planning; exact replay and whole allocations remain valid',flush=True)
  OUT.mkdir(parents=True,exist_ok=True);(OUT/'regression.json').write_text(json.dumps({'success':True,'whole_export_ms':round(elapsed,2),'fixture_seconds':round(time.perf_counter()-started,2),'rows':result['rows']},default=str,indent=2),encoding='utf-8')
 finally:
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
if __name__=='__main__':main()
