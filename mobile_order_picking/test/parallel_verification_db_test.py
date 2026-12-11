"""Parallel blind counts in disposable schemas; no real branch writes."""
import json, uuid, threading, concurrent.futures
from pathlib import Path
from psycopg.types.json import Jsonb
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import store_retained_db_test as retained
import mobile_retained_updates_db_test as updates
import offline_sessions_db_test as offline
import blind_verification_db_test as blind
from category_handoff_db_test import auth, claim, CLIENT_A, CLIENT_B

MIGRATION=b.ROOT/'supabase/migrations/20261211093841_mobile_parallel_verification.sql'

def directory(c):
    return c.execute(f"select {b.SOURCE}.mobile_verify_directory((now() at time zone 'Asia/Dubai')::date)").fetchone()[0]

def main():
    c=b.connect()
    try:
        bg.prepare(c)
        b.fixture(c,'GENERAL',(('G',40,30),))
        c.execute(f"update {b.SOURCE}.daily_order set store_item_classifications='General' where item_code='GENERAL'")
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256=repeat('a',64),imported_at=now()")
        c.execute(f"with x as(select ctid,row_number() over(order by item_code,batch_no)::int n from {b.SOURCE}.stk_ledger_batch) update {b.SOURCE}.stk_ledger_batch s set source_row_no=x.n from x where s.ctid=x.ctid")
        sql=blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
        c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
        with c.transaction():
            sm.install(c,retained.MIGRATION)
            sm.install(c,updates.MIGRATION)
            sm.install(c,MIGRATION)
        auth(c)
        c.execute(f"update {b.SOURCE}.order_submissions set status='pending' where branch_name='B'")
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
        # No batch budget yet: cannot start scanning or export.
        b.expect_error(lambda:blind.verify(c),'PT409')
        assert not directory(c)['branches']
        bg.marker(c);bg.drain(c)
        section=next(s for branch in directory(c)['branches'] if branch['branch']=='A' for s in branch['sections'] if s['category']=='Medicine')
        assert section['ready'] and not section['preparation_complete']
        allocation=c.execute(f'select md5(jsonb_agg(to_jsonb(a) order by a.line_id,a.batch_no)::text) from {b.PRIVATE}.allocations a').fetchone()[0]
        # Scanner may be first; the same person may never claim preparation.
        v=blind.verify(c,name='Verifier B')
        assert c.execute(f'select md5(jsonb_agg(to_jsonb(a) order by a.line_id,a.batch_no)::text) from {b.PRIVATE}.allocations a').fetchone()[0]==allocation
        gv=blind.verify(c,name='General verifier',category='General')
        assert not gv['preparation_complete'] and len(gv['catalog'])==1
        assert not v['preparation_complete'] and len(v['catalog'])==5
        assert set(v)=={'branch','movement_date','category','phase','verifier','claim_id','generation','revision','catalog','counts','preparation_complete'}
        assert all(set(p)=={'item_code','name','barcodes'} for p in v['catalog'])
        b.expect_error(lambda:claim(c,picker='Verifier B'),'PT409')
        t=claim(c)['claim_id'];initial=offline.offline(c,t)
        assert len(initial['lines'])==5
        b.expect_error(lambda:blind.verify(c,name='Picker A'),'PT409')
        b.expect_error(lambda:blind.verify(c,client=CLIENT_A,name='Other verifier'),'PT409')
        counts=[{'item_code':f'P{i:02d}','qty':i,'barcode':f'P{i:02d}'} for i in range(1,6)]
        premature=str(uuid.uuid4())
        b.expect_error(lambda:blind.verify(c,'finish',v,counts,premature),'PT425')
        assert c.execute(f'select count(*) from {b.PRIVATE}.verification_operations where request_id=%s',(premature,)).fetchone()[0]==0
        b.expect_error(lambda:blind.export(c),'PT409')
        print('PASS ready batches unlock blind scanning before any upload, independent people/devices, early finish/export denied',flush=True)
        # Partial save/leave works before full preparation and carries across people.
        original=v
        leave=str(uuid.uuid4());assert blind.verify(c,'leave',v,counts[:2],leave)['phase']=='available'
        v=blind.verify(c,name='Verifier C');assert v['counts']==counts[:2]
        assert blind.verify(c,'leave',v,counts[:2],str(uuid.uuid4()),name='Verifier C')['received']
        v=blind.verify(c,name='Verifier B')
        assert v['counts']==counts[:2]
        # Original leave replay cannot release the later claim.
        blind.verify(c,'leave',original,counts[:2],leave)
        assert blind.verify(c,'heartbeat',v)['phase']=='working'
        # Partial uploads and uploaded amendments must not invalidate active scans.
        auth(c)
        l=updates.line(c,'P01')
        offline.offline(c,t,'sync',[updates.row(l,4)],str(uuid.uuid4()))
        l=updates.line(c,'P01')
        offline.offline(c,t,'sync',[updates.row(l,1)],str(uuid.uuid4()))
        assert blind.verify(c,'heartbeat',v)['phase']=='working'
        assert not blind.verify(c,'heartbeat',v)['preparation_complete']
        b.expect_error(lambda:blind.verify(c,'finish',v,counts,str(uuid.uuid4())),'PT425')
        # Full upload, then the exact earlier finish intent may safely compare.
        auth(c)
        rows=[updates.row(updates.line(c,f'P{i:02d}'),i) for i in range(2,6)]
        assert offline.offline(c,t,'sync',rows,str(uuid.uuid4()))['completed']
        assert blind.verify(c,'heartbeat',v)['preparation_complete']
        for qty in [2,1]:
            auth(c);l=updates.line(c,'P01');updates.reopen(c,t,'P01',l['revision'])
            assert not blind.verify(c,'heartbeat',v)['preparation_complete']
            auth(c);assert offline.offline(c,t,'sync',[updates.row(l,qty)],str(uuid.uuid4()))['completed']
            assert blind.verify(c,'heartbeat',v)['phase']=='working'
        assert blind.verify(c,'finish',v,counts,premature)['phase']=='completed'
        assert blind.verify(c,'finish',v,counts,premature)['phase']=='completed'
        assert len(blind.export(c)['rows'])==5
        b.expect_error(lambda:c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Both')"),'PT409')
        gt=claim(c,category='General')['claim_id']
        c.execute(f"select {b.SOURCE}.mobile_pick_offline('prepare','A',(now() at time zone 'Asia/Dubai')::date,'General','Picker A',%s,%s)",(CLIENT_A,gt))
        gl=c.execute(f"select {b.PRIVATE}.line_json(id) from {b.PRIVATE}.lines where branch='A' and category='General'").fetchone()[0]
        c.execute(f"select {b.SOURCE}.mobile_pick_offline('sync','A',(now() at time zone 'Asia/Dubai')::date,'General','Picker A',%s,%s,%s,%s)",
          (CLIENT_A,gt,str(uuid.uuid4()),Jsonb([updates.row(gl,2)])))
        blind.verify(c,'finish',gv,[dict(item_code='GENERAL',qty=2,barcode='GENERAL')],str(uuid.uuid4()),category='General',name='General verifier')
        both=c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Both')").fetchone()[0]
        assert len(both['rows'])==6
        print('PASS parallel partial uploads/corrections preserve verifier claim, final snapshot matches, immutable receipts replay',flush=True)
        # A preparer can reopen while a different verifier is working.
        auth(c);l=updates.line(c,'P01');updates.reopen(c,t,'P01',l['revision'])
        v=blind.verify(c,name='Verifier B')
        assert not v['preparation_complete']
        l=updates.line(c,'P01')
        assert offline.offline(c,t,'sync',[updates.row(l,3)],str(uuid.uuid4()))['completed']
        assert blind.verify(c,'heartbeat',v)['phase']=='working'
        mismatch=str(uuid.uuid4());blind.verify(c,'finish',v,counts,mismatch)
        b.expect_error(lambda:blind.export(c),'PT409')
        d=blind.review(c);assert d['review']=='pending'
        # Store's final Qty stays authoritative; reduction retains the branch budget.
        l=updates.line(c,'P01');before=updates.pool(c,'P01');sm.correct(c,l,0,outcome='not_found')
        assert updates.hold(c,'P01')==10 and updates.pool(c,'P01')==before
        b.expect_error(lambda:blind.export(c),'PT409')
        d=blind.review(c);approve=str(uuid.uuid4())
        assert blind.review(c,'approve',d,approve)['received']
        exported=blind.export(c)
        assert all(r.get('item_code')!='P01' for r in exported['rows'])
        assert len(exported['rows'])==4
        # Later edits invalidate a previously approved result; old receipts cannot
        # approve the changed preparation or silently reopen export.
        auth(c);l=updates.line(c,'P02');updates.reopen(c,t,'P02',l['revision'])
        v=blind.verify(c,name='Verifier C')
        b.expect_error(lambda:blind.review(c,'approve',d,str(uuid.uuid4())),'PT409')
        auth(c);offline.offline(c,t,'sync',[updates.row(updates.line(c,'P02'),1)],str(uuid.uuid4()))
        assert blind.review(c,'approve',d,approve)['received']
        b.expect_error(lambda:blind.export(c),'PT409')
        print('PASS mismatch review/approval, zero excluded, retained batches, reopening and stale approval/export protection',flush=True)
        # There are no duplicate allocations and scan claims never touch stock.
        assert c.execute(f'select count(*) from (select line_id,batch_no,count(*) from {b.PRIVATE}.allocations group by 1,2 having count(*)>1) d').fetchone()[0]==0
        auth(c)
        c.execute('set role anon')
        b.expect_error(lambda:directory(c),'42501')
        c.execute('reset role')
        print('PASS authorization and allocation uniqueness',flush=True)
        # Simultaneous verifier claims still admit one device only.
        blind.verify(c,'leave',v,counts,str(uuid.uuid4()),name='Verifier C')
        gate=threading.Barrier(2)
        def compete(n):
            cc=b.connect()
            try:
                auth(cc);gate.wait(timeout=10)
                client=str(uuid.uuid4())
                try:return 'ok',dict(blind.verify(cc,client=client,name=f'Concurrent {n}'),_client=client)
                except Exception as e:return e.sqlstate,None
            finally:cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            raced=list(pool.map(compete,[1,2]))
        assert sorted(r[0] for r in raced)==['PT409','ok'],raced
        winner=next(r[1] for r in raced if r[0]=='ok')
        assert winner['preparation_complete']
        print('PASS independent Medicine/General/Both gates and concurrent verifier exclusion',flush=True)
        # Reopening preparation and finishing verification serialize on the same
        # section lock. Neither ordering may leave an export-ready active edit.
        gate=threading.Barrier(2)
        finish_id=str(uuid.uuid4())
        def reopen_or_finish(which):
            cc=b.connect()
            try:
                auth(cc);gate.wait(timeout=10)
                if which=='prepare':
                    l=updates.line(cc,'P03')
                    return which,updates.reopen(cc,t,'P03',l['revision'])
                try:
                    return which,blind.verify(cc,'finish',winner,counts,finish_id,client=winner['_client'],name=winner['verifier'])
                except Exception as e:return which,e.sqlstate
            finally:cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            raced=dict(pool.map(reopen_or_finish,['prepare','verify']))
        assert not raced['prepare']['completed']
        assert isinstance(raced['verify'],dict) or raced['verify']=='PT425',raced
        auth(c);b.expect_error(lambda:blind.export(c),'PT409')
        phase=c.execute(f"select phase from {b.PRIVATE}.verifications where branch='A' and category='Medicine'").fetchone()[0]
        assert phase in ('working','stale')
        if phase=='stale':winner=dict(blind.verify(c,client=winner['_client'],name=winner['verifier']),_client=winner['_client'])
        # A final upload racing finish either succeeds before comparison, or the
        # verifier gets a retryable refusal, with one immutable final receipt.
        gate=threading.Barrier(2);finish_id=str(uuid.uuid4());upload_id=str(uuid.uuid4())
        payload=[updates.row(updates.line(c,'P03'),3)]
        def upload_or_finish(which):
            cc=b.connect()
            try:
                auth(cc);gate.wait(timeout=10)
                if which=='prepare':return which,offline.offline(cc,t,'sync',payload,upload_id)
                try:return which,blind.verify(cc,'finish',winner,counts,finish_id,client=winner['_client'],name=winner['verifier'])
                except Exception as e:return which,e.sqlstate
            finally:cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            raced=dict(pool.map(upload_or_finish,['prepare','verify']))
        assert raced['prepare']['completed']
        assert isinstance(raced['verify'],dict) or raced['verify']=='PT425',raced
        auth(c)
        result=blind.verify(c,'finish',winner,counts,finish_id,client=winner['_client'],name=winner['verifier'])
        assert result['phase']=='completed'
        assert c.execute(f'select count(*) from {b.PRIVATE}.verification_operations where request_id=%s',(finish_id,)).fetchone()[0]==1
        assert offline.offline(c,t,'sync',payload,upload_id)==raced['prepare']
        b.expect_error(lambda:blind.export(c),'PT409')
        print('PASS actual concurrent preparation-reopen/scan-finish and final-upload/scan-finish races, exact replay and export fences',flush=True)
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade')
        c.execute(f'drop schema if exists {b.SOURCE} cascade')
        c.close()

if __name__=='__main__':main()
