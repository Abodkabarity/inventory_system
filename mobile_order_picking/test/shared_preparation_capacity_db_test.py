"""Nonexclusive offline planning in disposable schemas; no production data writes."""
import json,time,uuid,psycopg
from psycopg.types.json import Jsonb
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import export_priority_db_test as f
import export_batch_refresh_db_test as batches
import export_priority_overbooked_db_test as overbooked
import export_positive_expiry_db_test as expiry
from category_handoff_db_test import auth,claim,CLIENT_A,CLIENT_B
from mobile_retained_updates_db_test import row
MIGRATION=b.ROOT/'supabase/migrations/20261215070409_shared_preparation_batch_capacity.sql'
OUT=b.ROOT/'outputs/shared_preparation_capacity_20261215'

def line(c,branch,code):
 return c.execute(f"select to_jsonb(l)from {b.PRIVATE}.lines l where branch=%s and item_code=%s",(branch,code)).fetchone()[0]
def sync(c,t,branch,rows,request=None):
 return c.execute(f"select {b.SOURCE}.mobile_pick_offline('sync',%s,(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",(branch,CLIENT_A,t,request or str(uuid.uuid4()),Jsonb(rows))).fetchone()[0]
def verified(c,branch,counts):
 v=c.execute(f"select {b.SOURCE}.mobile_verify('claim',%s,(now()at time zone 'Asia/Dubai')::date,'Medicine','Independent verifier',%s)",(branch,CLIENT_B)).fetchone()[0]
 c.execute(f"select {b.SOURCE}.mobile_verify('finish',%s,(now()at time zone 'Asia/Dubai')::date,'Medicine','Independent verifier',%s,%s,%s,%s,%s)",(branch,CLIENT_B,v['claim_id'],v['generation'],str(uuid.uuid4()),Jsonb(counts)))
 review=c.execute(f"select {b.SOURCE}.store_verify_review(%s,(now()at time zone 'Asia/Dubai')::date,'Medicine')",(branch,)).fetchone()[0]
 if review['review']=='pending':
  c.execute(f"select {b.SOURCE}.store_verify_review(%s,(now()at time zone 'Asia/Dubai')::date,'Medicine','approve',%s,%s,%s,'Physical products and zero outcomes checked',false)",(branch,review['revision'],review['hash'],str(uuid.uuid4())))
def rejected(c,fn,code):
 try:
  with c.transaction():fn()
 except psycopg.Error as e:assert e.sqlstate==code,(e.sqlstate,str(e))
 else:raise AssertionError('Expected rejection '+code)

def main():
 OUT.mkdir(parents=True,exist_ok=True);c=b.connect()
 try:
  # Reuse the complete installed fixture setup up to its first physical scan.
  bg.prepare(c)
  sql=f.blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  with c.transaction():
   for path in[f.retained.MIGRATION,f.updates.MIGRATION,f.parallel.MIGRATION,b.ROOT/'supabase/migrations/20261211061849_mobile_verified_ledger_cycle_reset.sql',f.ceiling.MIGRATION]:sm.install(c,path)
  c.execute(f'alter table {b.SOURCE}.app_users add column branch_name text,add column zone text')
  sql=f.scanner.MIGRATION.read_text(encoding='utf-8').split('create function public.store_scanner_request_guard()')[0]
  with c.transaction():
   c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
   for path in[f.issues.MIGRATION,batches.MIGRATION,f.MIGRATION,overbooked.MIGRATION,expiry.MIGRATION,b.ROOT/'supabase/migrations/20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql']:sm.install(c,path)
  c.execute(f"update {b.SOURCE}.product_movement_history set qty=case when branch='B'and item_code='P02'then 3 else 1 end where movement_type='daily_order'")
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=case when batch_no='0001'and item_code<>'P03'then 1 else 0 end")
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set expiry_date=(now()at time zone 'Asia/Dubai')::date-1 where item_code='P04'")
  c.execute(f"update {b.SOURCE}.order_submissions set status=case when branch_name='A'then 'submitted'else 'pending'end")
  auth(c);bg.marker(c);bg.drain(c)
  ta=claim(c)['claim_id'];a_download=batches.downloaded(c,ta,'A')
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted'where branch_name='B'");bg.drain(c)
  tb=claim(c,branch='B')['claim_id']
  before=f.receiver(c)
  with c.transaction():sm.install(c,MIGRATION)
  assert f.receiver(c)==before
  started=time.perf_counter();download=batches.downloaded(c,tb,'B');elapsed=round((time.perf_counter()-started)*1000,2)
  assert download['budgets']['P01']['qty']==1 and download['budgets']['P01']['allocations']==[dict(batch_no='0001',qty=1)]
  assert download['budgets']['P02']['qty']==3 # Plan is allowed even below requested ledger stock.
  assert download['budgets']['P03']['qty']==0 and download['budgets']['P04']['qty']==0
  assert line(c,'B','P01')['qty']==0 and f.receiver(c)==before
  assert next(x for x in download['lines']if x['item_code']=='P01')['qty']==1
  repeat=batches.downloaded(c,tb,'B');assert repeat['budgets']==download['budgets']
  assert c.execute(f'select count(*)from {b.PRIVATE}.shared_preparation_capacity').fetchone()[0]==3
  print('PASS positive batch plan despite other pinned device; partial stock, zero/expired filtering, idempotent download, no donor mutation',flush=True)
  # Recipient saves real physical Qty; oversized/unmatched uploads roll back.
  rejected(c,lambda:sync(c,tb,'B',[row(line(c,'B','P01'),2)]),'22023')
  bad=row(line(c,'B','P01'),1);bad['barcode']='WRONG'
  rejected(c,lambda:sync(c,tb,'B',[bad]),'22023')
  assert line(c,'B','P01')['qty']==0
  request=str(uuid.uuid4());payload=[row(line(c,'B','P01'),1)]
  saved=sync(c,tb,'B',payload,request);assert sync(c,tb,'B',payload,request)==saved
  assert line(c,'B','P01')['qty']==1 and f.receiver(c)==before
  used=c.execute(f"select used_qty from {b.PRIVATE}.shared_preparation_capacity where line_id=%s",(line(c,'B','P01')['id'],)).fetchone()[0];assert used==1
  print('PASS exact sync replay, order ceiling, wrong barcode rollback, shared plan becomes actual pick once, other offline work unchanged',flush=True)
  # Finish B with the remaining products missing; preserve the new unreadable protocol separately.
  with c.transaction(force_rollback=True):
   sync(c,tb,'B',[row(line(c,'B','P02'),3,'barcode_unreadable')])
   assert line(c,'B','P02')['qty']==3 and line(c,'B','P02')['barcode_unreadable']
  rest=[row(line(c,'B',f'P{i:02d}'),0,'not_found')for i in range(2,6)]
  assert sync(c,tb,'B',rest)['completed']
  verified(c,'B',[dict(item_code='P01',barcode='P01',qty=1)])
  with c.transaction(force_rollback=True):
   sync(c,ta,'A',[row(line(c,'A','P01'),1)])
   physical=batches.state(c);extra=batches.extra_state(c)
   rejected(c,lambda:batches.export(c,'B'),'PT409')
   assert batches.state(c)==physical and batches.extra_state(c)==extra
  with c.transaction(force_rollback=True):
   c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P01'")
   batches.batch(c,'P01','FRESH',1,60);batches.publish(c,'b')
   refreshed=batches.export(c,'B');assert refreshed['rows'][0]['batch_no']=='FRESH'
   assert line(c,'B','P01')['qty']==1
  physical_a=f.receiver(c);first=batches.export(c,'B');assert len(first['rows'])==1 and first['rows'][0]['batch_qty']==1
  assert f.receiver(c)==physical_a # Export cannot fence/change the other offline plan.
  assert batches.export(c,'B')==first
  # Original offline device reports what it actually found, not what was planned.
  zeros=[row(line(c,'A',f'P{i:02d}'),0,'not_found')for i in range(1,6)]
  assert sync(c,ta,'A',zeros)['completed']
  assert line(c,'A','P01')['not_found'] and line(c,'A','P01')['qty']==0
  assert line(c,'B','P01')['qty']==1
  # A previously uploaded zero issue can reopen with its shared positive plan.
  l=line(c,'B','P02');request=str(uuid.uuid4())
  args=(tb,request,Jsonb([{'item_code':'P02','revision':l['revision']}]))
  q=f"select {b.SOURCE}.mobile_pick_offline('edit_prepare','B',(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A','{CLIENT_A}',%s,%s,%s)"
  reopened=c.execute(q,args).fetchone()[0]
  assert reopened['budgets']['P02']['qty']==3 and c.execute(q,args).fetchone()[0]==reopened
  sync(c,tb,'B',[row(line(c,'B','P02'),1)])
  assert line(c,'B','P02')['qty']==1
  c.execute('set role authenticated')
  rejected(c,lambda:c.execute(f'select *from {b.PRIVATE}.shared_preparation_capacity'),'42501')
  rejected(c,lambda:c.execute(f"select {b.PRIVATE}.plan_shared_preparation('B',current_date,'Medicine',%s)",(tb,)),'42501')
  c.execute('reset role')
  (OUT/'sql_result.json').write_text(json.dumps({'passed':True,'section_download_ms':elapsed,'exported':first['rows'],'other_device_upload_preserved':True,'scan_save_rpc_added':0},default=str,indent=2),encoding='utf-8')
  print(f'PASS verified export ignores unhandled planning without taking donor locks; original device can upload Not found; private ACL; download {elapsed}ms',flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
  print('Disposable fixture removed.',flush=True)
if __name__=='__main__':main()
