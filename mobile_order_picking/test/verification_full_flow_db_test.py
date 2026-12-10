"""Five-product end-to-end SQL run in disposable schemas, with timings/artifacts.

No production branch, ledger or installed function is written by this test.
"""
import json
import math
import statistics
import time
import uuid
from decimal import Decimal
from datetime import date, datetime
from pathlib import Path

import batch_reservations_db_test as b
import amend_pick_db_test as a
import store_monitor_db_test as sm
import blind_verification_db_test as v
import store_retained_db_test as retained
from branch_completion_db_test import action
from category_handoff_db_test import auth, claim, CLIENT_A, CLIENT_B

OUT = b.ROOT / 'outputs/verification_full_flow_20261210'
timings = {}
checks = []

def timed(name, fn):
    start = time.perf_counter()
    try:
        return fn()
    finally:
        timings.setdefault(name, []).append(round((time.perf_counter()-start)*1000, 3))

def check(name, condition):
    assert condition, name
    checks.append(name)
    print('PASS', name, flush=True)

def encode(value):
    if isinstance(value, Decimal):
        return int(value) if value == int(value) else float(value)
    if isinstance(value, (date, datetime)):
        return value.isoformat()
    raise TypeError(type(value).__name__)

def snapshot(c):
    return c.execute(f'''select jsonb_build_object(
      'active',(select coalesce(sum(qty),0) from {b.PRIVATE}.allocations where item_code='V1'),
      'retained',(select coalesce(sum(qty),0) from {b.PRIVATE}.store_retained_allocations where item_code='V1'),
      'stock',(select jsonb_agg(to_jsonb(s)) from {b.PRIVATE}.stock('V1') s))''').fetchone()[0]

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    c = b.connect()
    outcome = {'success': False}
    try:
        a.prepare(c)
        for code in ['V1', 'V2', 'V3', 'V4', 'V5']:
            b.fixture(c, code, (('001',2,30),('002',3,60),('003',35,90)) if code=='V1' else ((f'{code}B',40,30),))
        b.fixture(c, 'GENERAL', (('',40,None),))
        c.execute(f"update {b.SOURCE}.daily_order set store_item_classifications='General' where item_code='GENERAL'")
        c.execute(f'alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text')
        c.execute(f"update {b.SOURCE}.daily_order set item_name='Test product '||item_code")
        c.execute(f'alter table {b.SOURCE}.app_users add column user_name text')
        c.execute(f"update {b.SOURCE}.app_users set user_name='Store Reviewer'")
        for path in [sm.COMPLETION, sm.EXPORT, sm.MIGRATION]:
            sm.install(c, path)
        c.execute(f'''create table {b.PRIVATE}.ledger_publication(singleton boolean primary key,
          generation bigint,report_date date,source_hash text,row_count bigint,imported_at timestamptz,published_at timestamptz);
          insert into {b.PRIVATE}.ledger_publication values(true,1,(now() at time zone 'Asia/Dubai')::date,'fixture-hash',1,now(),clock_timestamp());''')
        with c.transaction():
            sm.install(c, retained.MIGRATION)
        sql = v.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
        c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
        auth(c)
        token = claim(c)['claim_id']
        prepared = [5,3,2,1,4]
        for index, qty in enumerate(prepared, 1):
            code = f'V{index}'
            row = action(c, token, 'scan_reserve', code)['line']
            row = action(c, token, 'confirm_pick', code, qty=qty, revision=row['revision'])['line']
            action(c, token, 'submit', code, revision=row['revision'])
        gt = claim(c, category='General')['claim_id']
        row = action(c,gt,'scan_reserve','GENERAL',category='General')['line']
        row = action(c,gt,'confirm_pick','GENERAL',category='General',qty=1,revision=row['revision'])['line']
        action(c,gt,'submit','GENERAL',category='General',revision=row['revision'])

        auth(c,b.USER_B)
        claim_data = timed('verification_claim', lambda:v.verify(c))
        check('five-product blind catalog contains no source quantities',
          len(claim_data['catalog'])==5 and all(set(x)=={'item_code','name','barcodes'} for x in claim_data['catalog']))
        b.expect_error(lambda:v.export(c),'PT409')
        b.expect_error(lambda:v.verify(c,client=CLIENT_A,name='Other verifier'),'PT409')
        b.expect_error(lambda:v.verify(c,'finish',claim_data,[{'item_code':'V1','qty':3,'barcode':'WRONG'}],str(uuid.uuid4())),'22023')
        counts = [{'item_code':f'V{i}','qty':q,'barcode':f'V{i}'} for i,q in enumerate([3,0,2,2,4],1)]
        request = str(uuid.uuid4())
        finish = timed('finish_scan', lambda:v.verify(c,'finish',claim_data,counts,request))
        check('finish is blind and exact replay returns identical receipt',
          finish=={'received':True,'phase':'completed'} and v.verify(c,'finish',claim_data,counts,request)==finish)
        b.expect_error(lambda:v.export(c),'PT409')
        details = timed('review_read', lambda:v.review(c))
        scanned = {x['item_code']:x['qty'] for x in details['counts']}
        differences = [x['item_code'] for x in details['items'] if x['qty'] != scanned.get(x['item_code'],0)]
        check('Store sees three differences and export remains locked', sorted(differences)==['V1','V2','V4'] and details['review']=='pending')

        stock_before = snapshot(c)
        old_line = retained.line(c,'V1')
        correction_request = str(uuid.uuid4())
        corrected = timed('correct_reduce',lambda:sm.correct(c,old_line,3,returned=False,request=correction_request))
        check('reduction from 5 to 3 retains 2 for the same branch without increasing shared stock',
          corrected['retained_qty']==2 and snapshot(c)['stock']==stock_before['stock'])
        exact = snapshot(c)
        for _ in range(3):
            check('correction receipt replay has no duplicate reservation',
              timed('correction_replay',lambda:sm.correct(c,old_line,3,returned=False,request=correction_request))==corrected and snapshot(c)==exact)
        b.expect_error(lambda:sm.correct(c,old_line,2),'PT409')
        zero = timed('correct_zero',lambda:sm.correct(c,retained.line(c,'V2'),0,outcome='not_found'))
        increased = timed('correct_increase',lambda:sm.correct(c,retained.line(c,'V4'),2))
        check('zero keeps all three reserved units; increase reserves only its additional unit',
          zero['retained_qty']==3 and increased['qty']==2)
        # No other branch can take V1's retained 002 batch. Its next available
        # allocations must come entirely from 003.
        other = retained.prepare_item(c,'V1',10,branch='B',user=b.USER_B,client=CLIENT_B)
        check('another branch receives remaining stock, not branch A retained batches',
          other['allocations']==[{'batch_no':'003','qty':10}])
        auth(c,b.USER_B)
        current = timed('review_read',lambda:v.review(c))
        check('corrections invalidate the original scan approval hash', current['source_changed'] is True)
        b.expect_error(lambda:v.review(c,'approve',details,str(uuid.uuid4())),'PT409')
        approval_request = str(uuid.uuid4())
        approval = timed('approve_review',lambda:v.review(c,'approve',current,approval_request))
        check('fresh explicit Store approval opens Medicine export', approval['received'] is True)
        assert timed('approval_replay',lambda:v.review(c,'approve',current,approval_request))==approval
        exported = timed('export_medicine',lambda:v.export(c))
        quantities = {x['item_code']:x['quantity'] for x in exported['rows']}
        check('export uses final Store quantities, excludes zero and retained excess',
          quantities=={'V1':3,'V3':2,'V4':2,'V5':4} and
          sum(x['batch_qty'] for x in exported['rows'] if x['item_code']=='V1')==3 and
          len(exported['rows'])==5)
        b.expect_error(lambda:c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',current_date,'Both')"),'PT409')
        gv=v.verify(c,category='General',client=CLIENT_A,name='Verifier C')
        v.verify(c,'finish',gv,[{'item_code':'GENERAL','qty':1,'barcode':'GENERAL'}],str(uuid.uuid4()),category='General',client=CLIENT_A,name='Verifier C')
        general = timed('export_general',lambda:c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',current_date,'General')").fetchone()[0])
        both = timed('export_both',lambda:c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',current_date,'Both')").fetchone()[0])
        check('Both remains locked until the other section is verified, then includes both once',len(both['rows'])==6 and general['rows'][0]['batch_no']=='')
        for label,payload in [('Medicine',exported),('General',general),('Both',both)]:
            (OUT/f'{label}.json').write_text(json.dumps(payload,indent=2,default=encode),encoding='utf-8')

        # Real RPC timings include this test machine's database round trip.
        for _ in range(8):
            timed('monitor_summary',lambda:sm.monitor(c))
            timed('review_read',lambda:v.review(c))
            timed('export_medicine',lambda:v.export(c))

        # Increasing again must use own held budget, invalidate approval, and
        # replaying old approval must not reopen export under a new source.
        before_restore = snapshot(c)
        restore = timed('restore_own_hold',lambda:sm.correct(c,retained.line(c,'V1'),5))
        after_restore = snapshot(c)
        check('own retained stock is reused once with no change in total commitment',
          restore['retained_qty']==0 and before_restore['active']+before_restore['retained']==after_restore['active']+after_restore['retained']
          and before_restore['stock']==after_restore['stock'])
        assert v.review(c,'approve',current,approval_request)==approval
        b.expect_error(lambda:v.export(c),'PT409')
        check('replaying an old approval cannot unlock export after a later correction', True)
        check('three-unit V2 commitment survives zero correction and verification',retained.held(c,'V2')==3)
        outcome = {'success':True,'prepared':prepared,'scanned':[3,0,2,2,4],
          'final_export':quantities,'retained_after_export':{'V1':2,'V2':3},'checks':checks}
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
        gone = c.execute('select count(*) from pg_namespace where nspname in (%s,%s)',(b.PRIVATE,b.SOURCE)).fetchone()[0]==0
        outcome['disposable_schemas_removed']=gone
        c.close()
        outcome['timings_ms']={key:{'n':len(values),'median':round(statistics.median(values),3),
          'p95':sorted(values)[math.ceil(.95*len(values))-1],'max':max(values)} for key,values in timings.items()}
        (OUT/'database_result.json').write_text(json.dumps(outcome,indent=2,default=encode),encoding='utf-8')
        print(json.dumps({'success':outcome['success'],'timings_ms':outcome['timings_ms'],'schemas_removed':gone}),flush=True)

if __name__=='__main__':
    main()
