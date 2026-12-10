"""Blind verification against disposable schemas. Never prepares real orders."""
import json
import uuid
import concurrent.futures
import threading
import batch_reservations_db_test as b
import amend_pick_db_test as a
import store_monitor_db_test as sm
from category_handoff_db_test import auth, claim, CLIENT_A, CLIENT_B
from branch_completion_db_test import action
from psycopg.types.json import Jsonb

MIGRATION=b.ROOT/'supabase/migrations/20261210063236_mobile_blind_verification.sql'

def verify(c,act='claim',v=None,counts=None,request=None,client=CLIENT_B,name='Verifier B',category='Medicine'):
    return c.execute(f"select {b.SOURCE}.mobile_verify(%s,'A',(now() at time zone 'Asia/Dubai')::date,%s,%s,%s,%s,%s,%s,%s)",
        (act,category,name,client,(v or {}).get('claim_id'),(v or {}).get('generation'),request,Jsonb(counts or []))).fetchone()[0]

def review(c,act='read',v=None,request=None,note='Reviewed physical quantities',handoff=False):
    return c.execute(f"select {b.SOURCE}.store_verify_review('A',(now() at time zone 'Asia/Dubai')::date,'Medicine',%s,%s,%s,%s,%s,%s)",
      (act,(v or {}).get('revision'),(v or {}).get('hash'),request,note,handoff)).fetchone()[0]

def export(c):
    return c.execute(f"select {b.SOURCE}.mobile_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Medicine')").fetchone()[0]

def main():
 c=b.connect()
 try:
  a.prepare(c)
  for code in ['V1','V2','V3','V4','V5']: b.fixture(c,code,(('B',40,30),))
  b.fixture(c,'GENERAL',(('G',40,30),))
  c.execute(f"update {b.SOURCE}.daily_order set store_item_classifications='General' where item_code='GENERAL'")
  c.execute(f'alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text')
  c.execute(f'alter table {b.SOURCE}.app_users add column user_name text')
  for p in [sm.COMPLETION,sm.EXPORT,sm.MIGRATION]:sm.install(c,p)
  sql=MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  auth(c);t=claim(c)['claim_id']
  b.expect_error(lambda:verify(c),'PT409')
  for i in range(1,6):
   code=f'V{i}'
   l=action(c,t,'scan_reserve',code)['line']
   l=action(c,t,'confirm_pick',code,qty=i,revision=l['revision'])['line']
   action(c,t,'submit',code,revision=l['revision'])
  b.expect_error(lambda:export(c),'PT409')
  b.expect_error(lambda:verify(c,name='Picker A'),'PT409')
  auth(c,b.USER_B);v=verify(c)
  # Each section is independently available after its own preparation upload.
  gt=claim(c,category='General')['claim_id']
  gl=action(c,gt,'scan_reserve','GENERAL',category='General')['line']
  gl=action(c,gt,'confirm_pick','GENERAL',category='General',qty=4,revision=gl['revision'])['line']
  action(c,gt,'submit','GENERAL',category='General',revision=gl['revision'])
  auth(c,b.USER_B)
  gv=verify(c,category='General',client=CLIENT_A,name='Verifier C')
  b.expect_error(lambda:c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Both')"),'PT409')
  assert set(v)=={'branch','movement_date','category','phase','verifier','claim_id','generation','revision','catalog','counts'}
  assert all(set(x)=={'item_code','name','barcodes'} for x in v['catalog'])
  assert verify(c)==v
  b.expect_error(lambda:verify(c,client=CLIENT_A,name='Other'),'PT409')
  verify(c,'heartbeat',v)
  counts=[dict(item_code=f'V{i}',qty=i,barcode=f'V{i}') for i in range(1,6)]
  rid=str(uuid.uuid4());bad=[dict(item_code='V1',qty=1,barcode='WRONG')]
  b.expect_error(lambda:verify(c,'finish',v,bad,str(uuid.uuid4())),'22023')
  r=verify(c,'finish',v,counts,rid)
  assert r=={'received':True,'phase':'completed'} and verify(c,'finish',v,counts,rid)==r
  assert len(export(c)['rows'])==5
  b.expect_error(lambda:c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Both')"),'PT409')
  verify(c,'finish',gv,[dict(item_code='GENERAL',qty=4,barcode='GENERAL')],str(uuid.uuid4()),category='General',client=CLIENT_A,name='Verifier C')
  both=c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Both')").fetchone()[0]
  assert len(both['rows'])==6
  b.expect_error(lambda:verify(c),'PT409')
  print('PASS blind catalog, independent verifier, exclusive pin, barcode checks, five products, atomic finish/replay, matched export')
  current=next(x for x in sm.items(c) if x['item_code']=='V1');sm.correct(c,{'id':current['line_id'],'revision':current['revision']},2)
  b.expect_error(lambda:export(c),'PT409')
  v=verify(c)
  counts[0]['qty']=1
  finish_id=str(uuid.uuid4());assert verify(c,'finish',v,counts,finish_id)==r
  b.expect_error(lambda:export(c),'PT409')
  details=review(c);assert details['review']=='pending'
  ar=str(uuid.uuid4());assert review(c,'approve',details,ar)['received']
  assert review(c,'approve',details,ar)['received']
  assert len(export(c)['rows'])==5
  current=next(x for x in sm.items(c) if x['item_code']=='V1');sm.correct(c,{'id':current['line_id'],'revision':current['revision']},3)
  assert review(c,'approve',details,ar)['received']
  b.expect_error(lambda:export(c),'PT409')
  b.expect_error(lambda:review(c,'approve',details,str(uuid.uuid4())),'PT409')
  print('PASS mismatch blocking, Store approval/audit, corrections invalidate export, old receipt cannot approve changed source')
  v=verify(c)
  c.execute(f"update {b.PRIVATE}.verifications set last_seen=now()-interval '121 seconds'")
  d=review(c);review(c,'disconnect',d,str(uuid.uuid4()),handoff=True)
  b.expect_error(lambda:verify(c,'finish',v,counts,str(uuid.uuid4())),'PT409')
  nv=verify(c,client=CLIENT_A,name='Verifier C');assert nv['generation']>v['generation']
  partial=[dict(item_code='V1',qty=2,barcode='V1')]
  leave_request=str(uuid.uuid4())
  assert verify(c,'leave',nv,partial,leave_request,client=CLIENT_A,name='Verifier C')['phase']=='available'
  continued=verify(c,client=CLIENT_B,name='Verifier D')
  assert continued['verifier']=='Verifier D' and continued['counts']==partial
  b.expect_error(lambda:verify(c,'finish',nv,partial,str(uuid.uuid4()),client=CLIENT_A,name='Verifier C'),'PT409')
  assert verify(c,'leave',nv,partial,leave_request,client=CLIENT_A,name='Verifier C')['phase']=='available'
  assert review(c)['phase']=='working' and review(c)['verifier']=='Verifier D'
  assert verify(c,'leave',continued,[],str(uuid.uuid4()),client=CLIENT_B,name='Verifier D')['phase']=='available'
  print('PASS new verifier receives saved counts, prior generation is fenced and replay of an old release does not release the new owner')
  gate=threading.Barrier(2)
  def compete(n):
   cc=b.connect()
   try:
    auth(cc,b.USER_B);gate.wait(timeout=10)
    try:return ('ok',verify(cc,client=str(uuid.uuid4()),name=f'Concurrent {n}'))
    except Exception as ex:return (ex.sqlstate,None)
   finally:cc.close()
  with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
   raced=list(pool.map(compete,[1,2]))
  assert sorted(r[0] for r in raced)==['PT409','ok'],raced
  # Historical records are retained but cannot be selected in the mobile directory.
  c.execute(f"insert into {b.PRIVATE}.verifications(branch,movement_date,category,phase,verifier) values('HISTORY',(now() at time zone 'Asia/Dubai')::date-1,'Medicine','completed','Old verifier')")
  directory=c.execute(f"select {b.SOURCE}.mobile_verify_directory((now() at time zone 'Asia/Dubai')::date-1)").fetchone()[0]
  assert directory['movement_date']==str(c.execute("select ((now() at time zone 'Asia/Dubai')+interval '3 hours')::date").fetchone()[0])
  assert all(row['branch']!='HISTORY' for row in directory['branches'])
  assert c.execute(f"select count(*) from {b.PRIVATE}.verifications where branch='HISTORY'").fetchone()[0]==1
  c.execute(f'grant select on {b.SOURCE}.app_users to authenticated')
  c.execute('set role authenticated')
  status=c.execute(f'select to_jsonb(s) from {b.SOURCE}.mobile_pick_verification_status s limit 1').fetchone()[0]
  assert set(status)=={'branch','movement_date','category','phase','verifier','revision'}
  b.expect_error(lambda:c.execute(f'select * from {b.PRIVATE}.verifications'),'42501')
  b.expect_error(lambda:c.execute(f"update {b.SOURCE}.mobile_pick_verification_status set phase='completed'"),'42501')
  c.execute('reset role')
  print('PASS real simultaneous verifier claims, independent sections, Both export gate, current-cycle directory, retained history and metadata-only RLS')
  c.execute('set role anon');b.expect_error(lambda:verify(c),'42501');c.execute('reset role')
  c.execute(f"update {b.SOURCE}.app_users set is_active=false where user_id=%s",(b.USER_B,))
  c.execute('set role authenticated');b.expect_error(lambda:review(c),'42501');c.execute('reset role')
  print('PASS offline handoff fences old device, intentional release, inactive/anonymous access denied')
 finally:
  c.execute('reset role')
  c.execute(f'drop schema if exists {b.PRIVATE} cascade');c.execute(f'drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
