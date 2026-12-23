"""Scoped transfer exports in disposable copied schemas only."""
import json,time,uuid
from pathlib import Path
import store_import_db_test as fixture
from store_import_db_test import db,S,P,MIGRATIONS,batches
from finished_erp_stock_db_test import FIX
import background_reservations_db_test as bg
import blind_verification_db_test as blind
from category_handoff_db_test import auth,claim,CLIENT_A,CLIENT_B
from psycopg.types.json import Jsonb
MIGRATION=next(MIGRATIONS.glob('*_fridge_transfer_export_scopes.sql'))

def setup(c):
 fixture.setup(c)
 def install(path):
  c.execute(path.read_text(encoding='utf-8').replace('mobile_picking_private',P).replace('public.',S+'.'))
 install(MIGRATIONS/'20261216065609_finish_picking_branch.sql')
 c.execute(f'create table {P}.ledger_api_receipts(like mobile_picking_private.ledger_api_receipts including all)')
 install(FIX)
 install(MIGRATIONS/'20261217114000_exact_erp_export_batch_text.sql')
 install(MIGRATIONS/'20261217123500_export_without_shortage_products.sql')
 # Add two genuine General order lines to the synthetic submitted branch.
 day=c.execute("select (now()at time zone 'Asia/Dubai')::date").fetchone()[0]
 for code in ['G01','G02']:
  c.execute(f"""insert into {S}.product_movement_history(branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications)
   values('A',%s,%s,%s,'daily_order',2,'General')""",(day,code,code))
  c.execute(f"""insert into {S}.daily_order(branch,run_date,item_code,barcode,item_name,store_item_classifications)
   values('A',%s,%s,%s,%s,'General')""",(day,code,code,code))
  c.execute(f"""insert into {S}.stk_ledger_batch select company,report_branch_id,branch_name,report_date,%s,'GEN',expiry_date,20,source_file_sha256,imported_at
   from {S}.stk_ledger_batch where item_code='P01' limit 1""",(code,))
 batches.publish(c,'d')
 c.execute(f"update {S}.order_submissions set status='pending'where branch_name='A'")
 c.execute(f"update {S}.order_submissions set status='submitted'where branch_name='A'")
 bg.drain(c)
 token=claim(c,category='General')['claim_id']
 def offline(action,rows=None):
  return c.execute(f"""select {S}.mobile_pick_offline(%s,'A',%s,'General','Picker A',%s,%s,%s,%s)""",
   (action,day,CLIENT_A,token,str(uuid.uuid4()),Jsonb(rows or []))).fetchone()[0]
 downloaded=offline('prepare')
 rows=[dict(item_code=l['item_code'],revision=l['revision'],qty=2,outcome='prepared',barcode=l['item_code'],returned=False)for l in downloaded['lines']]
 assert offline('sync',rows)['completed']
 v=blind.verify(c,category='General',client=CLIENT_B,name='Independent verifier')
 blind.verify(c,'finish',v,[dict(item_code=code,qty=2,barcode=code)for code in ['G01','G02']],str(uuid.uuid4()),
  category='General',client=CLIENT_B,name='Independent verifier')
 c.execute(f'alter table {S}.item_report add column storage_condition text')
 c.execute(f'create table {S}.item_report_apg(item_code text,storage_condition text)')
 for code,value in [('P01',' fridge '),('P02','Room Temp'),('P03',''),('G01','Room Temp'),('G02','FRIDGE')]:
  c.execute(f'insert into {S}.item_report(item_code,storage_condition)values(%s,%s)',(code,value))
 c.execute(f"insert into {S}.item_report_apg values('P02','FRIDGE'),('P03','Fridge'),('P03','FRIDGE'),('P05','Room Temp')")
 install(MIGRATION)
 return day

def run(c):
 day=setup(c)
 print('PASS mixed Medicine/General prepared, uploaded and independently scanned through normal RPCs',flush=True)
 def export(category,exclude=None,date=day,branch='A'):
  name='store_pick_transfer_export_scoped'if exclude is None else'store_pick_transfer_export_excluding_scoped'
  args=(branch,date,category)if exclude is None else(branch,date,category,exclude)
  return c.execute(f"select {S}.{name}("+','.join(['%s']*len(args))+')',args).fetchone()[0]
 def state():
  return {t:c.execute(f"select md5(coalesce(jsonb_agg(to_jsonb(x)order by to_jsonb(x))::text,''))from {P}.{t} x").fetchone()[0]
   for t in ['lines','allocations','store_retained_allocations','verifications','verification_operations','category_claims']}
 def reject(fn,code='PT409'):
  try:
   with c.transaction():fn()
  except db.psycopg.Error as e:assert e.sqlstate==code,str(e)
  else:raise AssertionError('Expected denial')
 def scopes(branch='A'):
  snapshot=c.execute(f'select {S}.store_pick_monitor_export_scopes(%s)',(day,)).fetchone()[0]
  return next(b['export_scopes']for b in snapshot['branches']if b['branch']==branch)
 assert scopes()==dict(Medicine=True,General=True,Fridge=True,Both=True),scopes()
 before=state()
 normal_med=export('Medicine');normal_gen=export('General');fridge=export('Fridge');combined=export('Both')
 codes=lambda response:{r['item_code']for r in response['rows']}
 assert codes(normal_med)=={'P02','P04','P05'}
 assert codes(normal_gen)=={'G01'}
 assert codes(fridge)=={'P01','P03','G02'}
 assert codes(combined)==set().union(codes(normal_med),codes(normal_gen),codes(fridge))
 assert not(codes(normal_med)&codes(fridge)or codes(normal_gen)&codes(fridge)or codes(normal_med)&codes(normal_gen))
 assert len([r for r in combined['rows']if r['item_code']=='P03'])==1
 assert sum(r['batch_qty']for r in combined['rows'])==14
 assert state()==before
 assert export('Medicine')==normal_med and export('Fridge')==fridge and export('Both')==combined
 # The ordinary legacy API and its historical contract remain intact.
 assert codes(batches.export(c))=={'P01','P02','P03','P04','P05'}
 print('PASS disjoint files, main/fallback/blank/duplicate catalog values, exact combined union, replay and original workflow state',flush=True)
 # Classification is immutable across successive exports of this order.
 c.execute(f"update {S}.item_report set storage_condition='Room Temp'where item_code='P01'")
 c.execute(f"update {S}.item_report set storage_condition='FRIDGE'where item_code='P02'")
 assert codes(export('Medicine'))==codes(normal_med)and codes(export('Fridge'))==codes(fridge)
 assert scopes()['Fridge']
 print('PASS catalog refresh cannot duplicate or move products between already started export partitions',flush=True)
 # A shortage in the excluded fridge subset cannot block an ambient export.
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.stk_ledger_batch set actual_qty=0 where item_code='P01'")
  batches.publish(c,'e')
  assert export('Medicine')==normal_med
  rejected_state=batches.extra_state(c)
  reject(lambda:export('Fridge'))
  assert batches.extra_state(c)==rejected_state
  assert codes(export('Fridge',['P01']))=={'P03','G02'}
  reject(lambda:export('Fridge',['P02']))
  assert state()==before
 print('PASS scope filtering precedes shortage/repair, explicit exclusion remains scoped and failed export rolls back',flush=True)
 # Multiple batches of one refrigerated SKU stay together and conserve the picked total.
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.stk_ledger_batch set actual_qty=1 where item_code='P01'and batch_no='0001'")
  batches.publish(c,'e')
  split=[r for r in export('Fridge')['rows']if r['item_code']=='P01']
  assert len(split)==2 and sum(r['batch_qty']for r in split)==2
  assert all(r['quantity']==2 for r in split)
  assert not any(r['item_code']=='P01'for r in export('Medicine')['rows'])
 # Empty scopes create no transfer plans or receipts.
 with c.transaction(force_rollback=True):
  c.execute(f"delete from {P}.export_storage_scopes")
  c.execute(f"update {S}.item_report set storage_condition='Room Temp'")
  c.execute(f"update {S}.item_report_apg set storage_condition='Room Temp'")
  extra=batches.extra_state(c)
  assert export('Fridge')['rows']==[]and not scopes()['Fridge']
  assert batches.extra_state(c)==extra
 with c.transaction(force_rollback=True):
  c.execute(f"delete from {P}.export_storage_scopes")
  c.execute(f"delete from {S}.item_report")
  c.execute(f"insert into {S}.item_report(item_code,storage_condition)select distinct item_code,'FRIDGE'from {S}.daily_order")
  assert export('Medicine')['rows']==[]and export('General')['rows']==[]
  assert not scopes()['Medicine']and not scopes()['General']and scopes()['Fridge']
  assert codes(export('Fridge'))==codes(combined)
 print('PASS multi-batch cold SKU, zero-cold and all-cold orders without duplicate Qty or empty-file planning',flush=True)
 # Only relevant parent sections gate Fridge, preserving their normal review rules.
 with c.transaction(force_rollback=True):
  c.execute(f"update {P}.verifications set review='pending'where branch='A'and category='General'")
  assert not scopes()['Fridge']and scopes()['Medicine']and not scopes()['Both']
  reject(lambda:export('Fridge'));reject(lambda:export('General'));reject(lambda:export('Both'))
 with c.transaction(force_rollback=True):
  c.execute(f"delete from {P}.export_storage_scopes where branch='A'")
  c.execute(f"update {S}.item_report set storage_condition='Room Temp'where item_code='G02'")
  c.execute(f"update {P}.verifications set review='pending'where branch='A'and category='General'")
  assert scopes()['Fridge']
  assert codes(export('Fridge'))=={'P03','P02'} # P02 was changed above before this new isolated pin.
 assert state()==before
 print('PASS incomplete/review gates and independent completed parent sections',flush=True)
 with c.transaction(force_rollback=True):
  result=c.execute(f"select {S}.store_pick_finish_branch('A',%s)",(day,)).fetchone()[0]
  assert result
  assert codes(export('Fridge'))==codes(fridge)
  assert state()==before
 print('PASS Finished branch re-export keeps the same partition and saved batches',flush=True)
 # Historical export must bypass current stock planning and writes.
 with c.transaction(force_rollback=True):
  tables=c.execute("""select table_schema,table_name,column_name from information_schema.columns where table_schema=any(%s)
   and column_name in('movement_date','run_date')and data_type='date'""",([S,P],)).fetchall()
  for schema,table,col in tables:
   c.execute(f'update {schema}.{table} set {col}={col}-1 where {col}=%s',(day,))
  c.execute(f"""update {P}.verifications v set approved_hash={P}.verification_snapshot(v.branch,v.movement_date,v.category)->>'hash'
   where branch='A'and phase='completed'""")
  from datetime import timedelta
  old=day-timedelta(days=1)
  stock_state=batches.extra_state(c)
  assert codes(export('Fridge',date=old))==codes(fridge)
  assert batches.extra_state(c)==stock_state
 print('PASS historical scoped file without current-stock planning',flush=True)
 c.execute('set local role authenticated')
 reject(lambda:c.execute(f'select *from {P}.export_storage_scopes'),'42501')
 reject(lambda:c.execute(f"select {P}.export_scope_catalog(null,%s)",(day,)),'42501')
 c.execute('reset role');c.execute('set local role anon')
 reject(lambda:export('Fridge'),'42501')
 c.execute('reset role')
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.app_users set is_active=false where user_id=%s",(db.USER_A,))
  reject(lambda:export('Fridge'),'42501')
 assert state()==before
 print('PASS private/anonymous/inactive denial and unchanged preparation/scanning/claims',flush=True)

if __name__=='__main__':
 class Isolated:
  def __init__(self,raw):self.raw=raw
  def __getattr__(self,key):return getattr(self.raw,key)
  def execute(self,sql,*args,**kwargs):
   if isinstance(sql,str):
    for prefix in ('mobile-monitor:','mobile-category:','mobile_pick:','stk-ledger-publication:','export-storage:'):
     sql=sql.replace(prefix,P+':'+prefix)
   return self.raw.execute(sql,*args,**kwargs)
 with db.connect()as c,c.transaction(force_rollback=True):
  run(Isolated(c))
 print('All disposable test schemas rolled back',flush=True)
