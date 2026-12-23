"""Section ERP acknowledgements: disposable schemas, rolled back in full."""
import json,time,uuid
from pathlib import Path
import fridge_transfer_export_db_test as fridge
from store_import_db_test import db,S,P,MIGRATIONS,batches
from psycopg.types.json import Jsonb
MIGRATION=next(MIGRATIONS.glob('*_finish_export_sections.sql'))

def run(c):
 day=fridge.setup(c)
 c.execute(MIGRATION.read_text().replace('mobile_picking_private',P).replace('public.',S+'.'))
 one=lambda sql,args=None:c.execute(sql,args).fetchone()[0]
 def state():return one(f'select {S}.store_pick_finish_sections_state(%s,%s)',('A',day))
 def confirm(scopes,expected=None):
  expected=expected or {s['scope']:s['signature']for s in state()['sections']}
  return one(f'select {S}.store_pick_finish_sections(%s,%s,%s,%s)',('A',day,scopes,Jsonb(expected)))
 def active(code):return one(f'select {P}.erp_finished_line(id)from {P}.lines where branch=%s and item_code=%s',('A',code))
 def fingerprint():return {t:one(f"select md5(coalesce(jsonb_agg(to_jsonb(x)order by to_jsonb(x))::text,''))from {P}.{t} x")for t in ['lines','allocations','verifications','verification_operations','category_claims','store_retained_allocations']}
 def reject(fn,code='PT409'):
  try:
   with c.transaction():fn()
  except db.psycopg.Error as e:assert e.sqlstate==code,str(e)
  else:raise AssertionError('Expected denial')
 def export(scope):return one(f'select {S}.store_pick_transfer_export_scoped(%s,%s,%s)',('A',day,scope))
 before=fingerprint()
 old_snapshot=c.execute(f'select *from {P}.export_finish_snapshot(%s,%s)order by scope',('A',day)).fetchall()
 optimization=next(MIGRATIONS.glob('*_finish_dialog_snapshot_fast.sql'))
 c.execute(optimization.read_text().replace('mobile_picking_private',P).replace('public.',S+'.'))
 assert c.execute(f'select *from {P}.export_finish_snapshot(%s,%s)order by scope',('A',day)).fetchall()==old_snapshot
 menu=one(f'select {S}.store_pick_monitor_export_scopes(%s)',(day,))
 menu=next(b for b in menu['branches']if b['branch']=='A')['finish_sections']
 assert [s['scope']for s in menu]==['General','Medicine','Fridge']
 assert all(s['signature'].startswith('summary:')and s['ready']and not s['finished']for s in menu)
 with c.transaction(force_rollback=True):
  export('General')
  guard=menu[0]['signature'][8:]
  one(f'select {S}.store_pick_finish_sections(%s,%s,%s,%s)',('A',day,['General'],Jsonb({'_summary':guard})))
  assert state()['sections'][0]['finished']and not state()['sections'][1]['finished']
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.product_movement_history set qty=qty+1 where branch='A'and item_code='G01'and movement_type='daily_order'")
  reject(lambda:one(f'select {S}.store_pick_finish_sections(%s,%s,%s,%s)',('A',day,['General'],Jsonb({'_summary':menu[0]['signature'][8:]}))))
 with c.transaction(force_rollback=True):
  c.execute(f"update {P}.verifications set review='pending'where branch='A'and category='General'")
  reject(lambda:one(f'select {S}.store_pick_finish_sections(%s,%s,%s,%s)',('A',day,['General'],Jsonb({'_summary':menu[0]['signature'][8:]}))))
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.item_report set storage_condition=case item_code when 'G01'then 'FRIDGE'else 'Room Temp'end where item_code in('G01','G02')")
  reject(lambda:one(f'select {S}.store_pick_finish_sections(%s,%s,%s,%s)',('A',day,['General'],Jsonb({'_summary':menu[0]['signature'][8:]}))))
 with c.transaction(force_rollback=True):
  c.execute(f"update {P}.verifications set approved_hash='stale'where branch='A'and category='General'")
  reject(lambda:one(f'select {S}.store_pick_finish_sections(%s,%s,%s,%s)',('A',day,['General'],Jsonb({'_summary':menu[0]['signature'][8:]}))))
 reject(lambda:one(f'select {S}.store_pick_finish_sections(%s,%s,%s,null)',('A',day,['General'])))
 assert fingerprint()==before
 print('PASS immediate summary menus, exact old snapshot hashes, guarded confirmation and stale order/review rejection',flush=True)
 with c.transaction(force_rollback=True):
  prior=export('Both')
  one(f'select {S}.store_pick_finish_branch(%s,%s)',('A',day))
  assert all(s['finished']for s in state()['sections'])
  assert export('Both')==prior
  c.execute(f"update {P}.lines set updated_at=now()-interval '2 minutes'where branch='A'")
  c.execute(f"update {P}.verifications set completed_at=now()-interval '2 minutes',approved_at=case when approved_at is not null then now()-interval '2 minutes'end where branch='A'")
  c.execute(f"update {P}.branch_finishes set finished_at=now()-interval '1 minute'where branch='A'")
  c.execute(f'update {P}.ledger_publication set imported_at=now(),published_at=now()')
  assert active('G01')and active('G02')and active('P02')
 print('PASS legacy full finishes retain original state, file and stock-retirement behavior',flush=True)
 assert [s['scope']for s in state()['sections']]==['General','Medicine','Fridge']
 assert all(s['ready']and not s['finished']for s in state()['sections'])
 # General can finish while Medicine is working; Fridge depends on both parents.
 with c.transaction(force_rollback=True):
  c.execute(f"update {P}.verifications set phase='working'where branch='A'and category='Medicine'")
  st=state()['sections'];assert st[0]['ready']and not st[1]['ready']and not st[2]['ready']
  reject(lambda:confirm(['General','Medicine']))
  assert one(f'select count(*)from {P}.export_section_finishes')==0
  confirm(['General'])
  assert state()['sections'][0]['finished']
  assert not one(f"select exists(select 1 from {P}.branch_finishes where branch='A')")
 print('PASS partial General while Medicine works; atomic denial of mixed unavailable selection',flush=True)
 saved=export('General');confirm(['General'])
 first=one(f"select finished_at from {P}.export_section_finishes where scope='General'")
 assert one(f"select finished_at from {P}.export_section_finishes where scope='General'")==first
 confirm(['General'])
 assert one(f"select finished_at from {P}.export_section_finishes where scope='General'")==first
 assert fingerprint()==before and not active('G01')and not active('G02')and not active('P02')
 reject(lambda:confirm(['Fridge'],{'Fridge':'stale'}))
 reject(lambda:confirm(['General','General']), '22023')
 # Model chronological times before transaction-start now(), without future reports.
 c.execute(f"update {P}.export_section_finishes set finished_at=now()-interval '1 minute'")
 # Hash includes updated_at; these are genuine lines already present at confirmation.
 source=one(f'select source_hash from {P}.ledger_publication')
 c.execute(f"update {P}.ledger_publication set imported_at=now(),published_at=now()")
 receipt=uuid.uuid4()
 c.execute(f"insert into {P}.ledger_api_receipts(request_id,payload_hash,response)values(%s,'fixture',%s)",(receipt,Jsonb({'source_sha256':source,'committed':True,'file_time':'2000-01-01T00:00:00Z'})))
 assert not active('G01')
 c.execute(f"update {P}.ledger_api_receipts set response=response||jsonb_build_object('file_time',now()-interval '30 seconds')where request_id=%s",(receipt,))
 assert active('G01')and not active('G02')and not active('P02')
 c.execute(f"update {S}.stk_ledger_batch set actual_qty=0 where item_code='G01'")
 assert export('General')==saved
 plan_before=one(f"select to_jsonb(p)from {P}.export_batch_plans p join {P}.lines l on l.id=p.line_id where l.branch='A'and l.item_code='G01'")
 mixed=export('Both')
 assert [r for r in mixed['rows']if r['item_code']=='G01']==saved['rows']
 assert one(f"select to_jsonb(p)from {P}.export_batch_plans p join {P}.lines l on l.id=p.line_id where l.branch='A'and l.item_code='G01'")==plan_before
 assert fingerprint()==before
 print('PASS independent stock retirement after newer download only; no fridge/Medicine retirement; exact repeat export',flush=True)
 with c.transaction(force_rollback=True):
  c.execute(f"update {P}.lines set revision=revision+1,updated_at=clock_timestamp()where branch='A'and item_code='G01'")
  assert not active('G01')and not state()['sections'][0]['finished']
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.product_movement_history set qty=qty+1 where branch='A'and item_code='G01'and movement_type='daily_order'")
  assert not active('G01')and not state()['sections'][0]['finished']
 with c.transaction(force_rollback=True):
  c.execute(f"update {P}.lines set revision=revision+1,updated_at=clock_timestamp()where branch='A'and item_code='P02'")
  assert active('G01')and state()['sections'][0]['finished']
 print('PASS relevant Qty/order changes invalidate; unrelated Medicine edit preserves General acknowledgement',flush=True)
 confirm(['Medicine','Fridge'])
 assert all(s['finished']for s in state()['sections'])
 assert one(f"select exists(select 1 from {P}.branch_finishes where branch='A')")
 monitor=one(f'select {S}.store_pick_monitor_export_scopes(%s)',(day,))
 branch=next(b for b in monitor['branches']if b['branch']=='A')
 assert branch['finished_at']and all(s['finished']for s in branch['finish_sections'])
 assert fingerprint()==before
 c.execute(f'update {S}.stk_ledger_batch set actual_qty=0')
 assert len(export('Both')['rows'])>=7
 with c.transaction(force_rollback=True):
  c.execute(f"update {P}.lines set revision=revision+1,updated_at=clock_timestamp()where branch='A'and item_code='P02'")
  assert not active('P02')and active('G01')
  changed=one(f'select {S}.store_pick_monitor_export_scopes(%s)',(day,))
  assert not next(b for b in changed['branches']if b['branch']=='A')['finished_at']
 with c.transaction(force_rollback=True):
  c.execute(f'delete from {P}.export_storage_scopes')
  c.execute(f"update {S}.item_report set storage_condition='Room Temp'")
  c.execute(f"update {S}.item_report_apg set storage_condition='Room Temp'")
  assert [s['scope']for s in state()['sections']]==['General','Medicine']
 print('PASS Finish All aggregates to legacy finished branch; absent fridge hidden; workflow fingerprints intact',flush=True)
 c.execute('set local role authenticated')
 reject(lambda:one(f'select count(*)from {P}.export_finished_items'),'42501')
 reject(lambda:one(f'select {P}.export_finish_snapshot(%s,%s)',('A',day)),'42501')
 c.execute('reset role');c.execute('set local role anon')
 reject(lambda:state(),'42501');reject(lambda:confirm(['General']),'42501')
 c.execute('reset role')
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.app_users set role='store_scanner'where user_id=%s",(db.USER_A,))
  reject(lambda:state(),'42501');reject(lambda:confirm(['General']),'42501')
 with c.transaction(force_rollback=True):
  c.execute(f"update {S}.app_users set is_active=false where user_id=%s",(db.USER_A,))
  reject(lambda:state(),'42501')
 print('PASS private, anonymous, scanner and inactive denials',flush=True)
 start=time.monotonic()
 for _ in range(5):state()
 print('Five dialog state reads seconds',round(time.monotonic()-start,3),flush=True)

if __name__=='__main__':
 class Isolated:
  def __init__(self,raw):self.raw=raw
  def __getattr__(self,key):return getattr(self.raw,key)
  def execute(self,sql,*args,**kwargs):
   if isinstance(sql,str):
    for prefix in ('mobile-monitor:','mobile-category:','mobile_pick:','stk-ledger-publication:','export-storage:'):
     sql=sql.replace(prefix,P+':'+prefix)
   return self.raw.execute(sql,*args,**kwargs)
 with db.connect()as c,c.transaction(force_rollback=True):run(Isolated(c))
 print('All disposable test schemas rolled back',flush=True)
