"""Disposable schemas only. No production stock, sessions or exports."""
import json
import time
import uuid
from datetime import timedelta
from psycopg.types.json import Jsonb
import psycopg
import batch_reservations_db_test as db
import background_reservations_db_test as bg
import export_not_found_db_test as nf
from export_not_found_db_test import batches, priority, expiry, overbooked, install, MIGRATIONS, stock, claim
from ledger_api_publication_db_test import API, call
from ledger_retention_db_test import RETENTION
from category_handoff_db_test import auth

S, P = db.SOURCE, db.PRIVATE
RULES = MIGRATIONS / '20261217090051_store_ledger_import_and_submit_only.sql'
IMPORT = MIGRATIONS / '20261217090335_store_manual_batch_ledger.sql'

def setup(c):
    priority.prepare_fixture(c)
    for path in (priority.MIGRATION, overbooked.MIGRATION, expiry.MIGRATION,
                 MIGRATIONS / '20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql',
                 MIGRATIONS / '20261215070409_shared_preparation_batch_capacity.sql',
                 MIGRATIONS / '20261215073021_shared_preparation_claim_lifecycle_fix.sql',
                 MIGRATIONS / '20261215082925_store_shared_preparation_correction.sql',
                 MIGRATIONS / '20261215094539_whole_box_batch_allocations.sql',
                 nf.FIX, RETENTION, RULES):
        c.execute(path.read_text(encoding='utf-8').replace('mobile_picking_private',P)
                  .replace('public.',S+'.').replace('stk-ledger-publication:APG:68',P+'-publication'))
    print("PASS migration on original reservation and export chain",flush=True)

def workflow(c):
    one=lambda sql:c.execute(sql).fetchone()[0]
    signals=lambda:one(f'select count(*) from {P}.reservation_signals')
    jobs=lambda:one(f'select jsonb_agg(to_jsonb(j) order by branch,category) from {P}.reservation_jobs j')
    initial=jobs()
    before=batches.state(c)
    batches.publish(c,'b')
    assert signals()==0 and jobs()==initial and batches.state(c)==before
    assert one(f"select {P}.verification_scan_ready('B',(now() at time zone 'Asia/Dubai')::date,'Medicine')")
    token=claim(c,branch='B')['claim_id']
    batches.downloaded(c,token,'B')
    active=one(f"""select {S}.mobile_verify('claim','B',(now() at time zone 'Asia/Dubai')::date,
        'Medicine','Second verifier','{priority.CLIENT_B}',null,null,null,'[]'::jsonb)""")
    before=batches.state(c)
    batches.publish(c,'c')
    assert jobs()==initial and signals()==0 and before==batches.state(c)
    batches.downloaded(c,token,'B')
    assert active and bg.work(c)['state']=='idle'
    print('PASS completed work, new download, pinned offline preparation, working scanner, no queue',flush=True)
    with c.transaction(force_rollback=True):
        for item in ['P01','P03']:
            stock(c,item,0)
            batches.batch(c,item,'Expired',100,-7)
            batches.batch(c,item,'Fraction',0.9,60)
        batches.publish(c,'d')
        old=batches.extra_state(c)
        try:
            with c.transaction():
                batches.export(c)
            raise AssertionError('Unexpected export')
        except psycopg.Error as e:
            assert e.sqlstate=='PT409',str(e)
            detail=json.loads(e.diag.message_detail)['stock_shortages']
            assert [r['code'] for r in detail]==['P01','P03'] and all(r['short']==2 for r in detail),detail
        assert batches.extra_state(c)==old
        print('PASS multiple shortages, expired and fractional stock, complete rollback',flush=True)
    stock(c,'P01',1.5)
    batches.batch(c,'P01','Alternate',4.5,60)
    batches.publish(c,'d')
    t=time.monotonic()
    rows=batches.export(c)
    print('Export elapsed',round(time.monotonic()-t,3),flush=True)
    assert len(rows['rows'])==6,rows
    assert all(r['batch_qty']%1==0 for r in rows['rows'])
    holds=batches.extra_state(c)
    assert batches.export(c)==rows and batches.extra_state(c)==holds
    print('PASS whole split, repeat export with stable holds',flush=True)
    c.execute(f"""update {S}.branches set is_active=true where branch_name='C';
      update {S}.order_submissions set status='submitted' where branch_name='C'""")
    assert signals()>0
    for _ in range(3):
        if bg.work(c,1).get('processed'): break
    done=one(f"select count(*) from {P}.lines where branch='C'")
    assert done==1,done
    batches.publish(c,'e')
    assert signals()==0
    bg.drain(c)
    assert one(f"select count(*) from {P}.lines where branch='C'")==5
    assert one(f"select count(*) from {P}.lines where branch='C' and source_hash=repeat('e',64)")==4
    assert [j for j in jobs() if j['branch']!='C']==initial
    print('PASS late Submit, renewal during paging, no restarts',flush=True)
    c.execute(f"update {P}.ledger_publication set imported_at=now()-interval '1 day'")
    batches.publish(c,'f')
    assert signals()==1
    print('PASS first publication of new cycle queues pending orders',flush=True)

if __name__=='__main__':
    with db.connect() as conn, conn.transaction(force_rollback=True):
        setup(conn)
        workflow(conn)
