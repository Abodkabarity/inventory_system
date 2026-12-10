"""Background reservations: real DB fixtures in disposable schemas only."""
import concurrent.futures
import json
import time
import threading
from pathlib import Path
import batch_reservations_db_test as b
import amend_pick_db_test as a
import store_monitor_db_test as sm
import offline_sessions_db_test as offline
from work_cycle_ledger_db_test import MIGRATION as CYCLE
from store_recovery_history_db_test import MIGRATION as HISTORY
from category_handoff_db_test import auth,claim
MIGRATION=b.ROOT/'supabase/migrations/20261209110255_mobile_picking_background_activation.sql'

def install(c):
    sql=MIGRATION.read_text(encoding='utf-8')
    start=sql.index("select cron.schedule(");end=sql.index('-- Offline download',start)
    sql=sql[:start]+sql[end:]
    c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
    sm.install(c,b.ROOT/'supabase/migrations/20261209111244_mobile_background_nonblocking_source.sql')
    sm.install(c,b.ROOT/'supabase/migrations/20261209112709_mobile_background_unpinned_claim_progress.sql')
    readiness=(b.ROOT/'supabase/migrations/20261209120502_mobile_reservation_readiness_live.sql').read_text(encoding='utf-8')
    readiness=readiness[:readiness.index('-- Reuse the existing date-scoped')]
    c.execute(readiness.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))

def work(c,n=25):return c.execute(f'select {b.PRIVATE}.work_reservations(%s)',(n,)).fetchone()[0]
def marker(c):
    info=c.execute(f'select report_date,min(source_file_sha256),count(*) from {b.SOURCE}.stk_ledger_batch group by report_date').fetchone()
    c.execute(f'select {b.PRIVATE}.publish_reservation_ledger(%s,%s,%s)',info)
    return info

def prepare(c):
    a.prepare(c)
    for code in ['P01','P02','P03','P04','P05']:b.fixture(c,code,(('0001',5,30),('',10,60)))
    c.execute(f'alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text')
    c.execute(f'alter table {b.SOURCE}.app_users add column user_name text')
    for p in [sm.COMPLETION,sm.EXPORT,sm.MIGRATION,CYCLE,HISTORY,offline.MIGRATION,b.ROOT/'supabase/migrations/20261207104831_mobile_offline_completion_fence.sql',b.ROOT/'supabase/migrations/20261207190458_disable_submit_time_batch_reservation.sql']:sm.install(c,p)
    c.execute(f'alter table {b.SOURCE}.stk_ledger_batch add column source_row_no integer')
    c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256=repeat('a',64),imported_at=now()")
    c.execute(f"with x as(select ctid,row_number() over(order by item_code,batch_no)::int n from {b.SOURCE}.stk_ledger_batch)update {b.SOURCE}.stk_ledger_batch s set source_row_no=x.n from x where s.ctid=x.ctid")
    c.execute(f"update {b.SOURCE}.branches set is_active=false where branch_name='C'")
    c.execute(f'alter table {b.SOURCE}.order_submissions add column submitted_at timestamptz,add column created_at timestamptz default now()')
    install(c);auth(c)

def drain(c):
    for _ in range(200):
        result=work(c,2)
        if result['state']=='idle':return
        assert result['state'] not in ('retry_error','retry_timeout','waiting_for_ledger'),result
    raise AssertionError('Queue did not finish')

def main():
    c=b.connect()
    try:
        prepare(c)
        assert work(c)['state']=='waiting_for_publication'
        c.execute("set statement_timeout='8s'")
        start=time.monotonic();c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
        assert c.execute(f'select count(*) from {b.PRIVATE}.lines').fetchone()[0]==0
        token=claim(c)['claim_id']
        b.expect_error(lambda:offline.offline(c,token),'PT409')
        print('PASS Submit only queues metadata, no allocation; seconds',round(time.monotonic()-start,3))
        info=marker(c);gen=c.execute(f'select generation from {b.PRIVATE}.ledger_publication').fetchone()[0]
        marker(c);assert c.execute(f'select generation from {b.PRIVATE}.ledger_publication').fetchone()[0]==gen
        # Only A is initially submitted, B arrives later.
        c.execute(f"update {b.SOURCE}.order_submissions set status='pending' where branch_name='B'")
        first=work(c,2);assert first['processed']==2
        assert c.execute(f'select count(*) from {b.PRIVATE}.lines').fetchone()[0]==2
        drain(c)
        assert c.execute(f'select count(*) from {b.PRIVATE}.lines').fetchone()[0]==5
        assert c.execute(f'select sum(qty) from {b.PRIVATE}.allocations').fetchone()[0]==50
        claim(c,'release',token=token)
        print('PASS early section entry does not block pending background preparation')
        assert not sm.section(c)['work_started']
        # Later branch receives 5 per item, not the first branch's 10.
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='B'")
        assert c.execute(f'select count(*) from {b.PRIVATE}.lines').fetchone()[0]==5
        drain(c)
        assert c.execute(f"select sum(qty) from {b.PRIVATE}.lines where branch='B'").fetchone()[0]==25
        assert c.execute(f'select sum(qty) from {b.PRIVATE}.allocations').fetchone()[0]==75
        footprint=c.execute(f'select jsonb_agg(to_jsonb(a) order by a.line_id,a.batch_no) from {b.PRIVATE}.allocations a').fetchone()[0]
        # Failed publication cannot leave a marker or jobs for an incomplete report.
        b.expect_error(lambda:c.execute(f'select {b.PRIVATE}.publish_reservation_ledger(%s,%s,%s)',(info[0],info[1],999)),'22023')
        c.execute('begin')
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256=repeat('b',64),actual_qty=20")
        marker(c);c.execute('rollback')
        assert c.execute(f'select generation from {b.PRIVATE}.ledger_publication').fetchone()[0]==gen
        # New complete generation adds remaining free units to neutral shortage only.
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256=repeat('b',64),actual_qty=20,imported_at=now()")
        marker(c);drain(c)
        assert c.execute(f"select sum(qty) from {b.PRIVATE}.lines where branch='B'").fetchone()[0]==50
        assert c.execute(f"select sum(qty) from {b.PRIVATE}.lines where branch='A'").fetchone()[0]==50
        assert all(x['batch_no'] in ('','0001') for x in footprint)
        print('PASS cursor resume, FEFO/blank batches, later submission remainder, coherent publication, rollback and shortage top-up')
        # Two workers never claim/allocate the same page.
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
        def compete(_):
            cc=b.connect()
            try:return work(cc,2)
            finally:cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2)as pool:results=list(pool.map(compete,range(2)))
        assert all(x['state'] in ('busy','page','done') for x in results),results
        drain(c)
        # A busy SKU rolls back the entire page and preserves its cursor.
        c.execute(f"update {b.PRIVATE}.reservation_jobs set status='queued',cursor_item=null,next_attempt_at=now() where branch='B' and category='Medicine'")
        lock=b.connect();lock.execute('begin');lock.execute("select pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:P01',0))")
        try:assert work(c,2)['state']=='retry_busy'
        finally:lock.execute('rollback');lock.close()
        c.execute(f"update {b.PRIVATE}.reservation_jobs set next_attempt_at=now() where branch='B' and category='Medicine'");drain(c)
        token=claim(c)['claim_id'];restored=offline.offline(c,token)
        assert len(restored['lines'])==5
        pinned=c.execute(f'select jsonb_agg(to_jsonb(l) order by id) from {b.PRIVATE}.lines l where branch=\'A\' and category=\'Medicine\'').fetchone()[0]
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256=repeat('c',64),actual_qty=40,imported_at=now()")
        c.execute(f"insert into {b.SOURCE}.product_movement_history(branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications) values('A',(now() at time zone 'Asia/Dubai')::date,'GEN','General item','daily_order',2,'General')")
        c.execute(f"insert into {b.SOURCE}.daily_order(branch,run_date,item_code,store_item_classifications,barcode) values('A',(now() at time zone 'Asia/Dubai')::date,'GEN','General','GEN')")
        c.execute(f"insert into {b.SOURCE}.stk_ledger_batch(company,report_branch_id,branch_name,report_date,item_code,batch_no,expiry_date,actual_qty,source_file_sha256,imported_at,source_row_no) values('APG',68,'STORE',(now() at time zone 'Asia/Dubai')::date,'GEN','G',(now() at time zone 'Asia/Dubai')::date+30,10,repeat('c',64),now(),11)")
        c.execute(f"select {b.PRIVATE}.refresh_monitor('A',(now() at time zone 'Asia/Dubai')::date)")
        marker(c)
        states=[work(c)['state'] for _ in range(6)]
        assert 'waiting_for_device' in states,states
        assert c.execute(f'select jsonb_agg(to_jsonb(l) order by id) from {b.PRIVATE}.lines l where branch=\'A\' and category=\'Medicine\'').fetchone()[0]==pinned
        assert c.execute(f"select qty from {b.PRIVATE}.lines where branch='A' and item_code='GEN'").fetchone()[0]==2
        assert c.execute(f"select status from {b.PRIVATE}.reservation_jobs where branch='A' and category='General'").fetchone()[0]=='done'
        print('PASS competing workers, bounded SKU-busy retry, immutable offline budgets and independent General preparation')
        # Large Submit cannot acquire the SKU locks held by an in-flight worker.
        c.execute(f"insert into {b.SOURCE}.product_movement_history(branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications) select 'B',(now() at time zone 'Asia/Dubai')::date,'BIG-'||lpad(n::text,4,'0'),'Test','daily_order',1,'Medicine' from generate_series(1,405)n")
        c.execute(f"insert into {b.SOURCE}.daily_order(branch,run_date,item_code,store_item_classifications,barcode) select 'B',(now() at time zone 'Asia/Dubai')::date,'BIG-'||lpad(n::text,4,'0'),'Medicine','BIG-'||lpad(n::text,4,'0') from generate_series(1,405)n")
        start=time.monotonic();c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='B'")
        seconds=time.monotonic()-start
        c.execute(f"insert into {b.SOURCE}.stk_ledger_batch(company,report_branch_id,branch_name,report_date,item_code,batch_no,expiry_date,actual_qty,source_file_sha256,imported_at,source_row_no) select 'APG',68,'STORE',(now() at time zone 'Asia/Dubai')::date,'BIG-'||lpad(n::text,4,'0'),'NEW',(now() at time zone 'Asia/Dubai')::date+30,1,repeat('c',64),now(),11+n from generate_series(1,405)n")
        marker(c)
        states=[]
        for _ in range(5):
            state=work(c,1)['state'];states.append(state)
            if state=='waiting_for_device':break
        assert 'waiting_for_device' in states,states
        begin=time.monotonic();page=work(c,100);page_seconds=time.monotonic()-begin
        assert page['state']=='page' and page['processed']<=100,page
        assert c.execute(f"select count(*) from {b.PRIVATE}.lines where branch='B' and item_code like 'BIG-%'").fetchone()[0]<=100
        print(json.dumps({'large_submit_products':410,'submit_seconds':round(seconds,3),'worker_page':page,'worker_seconds':round(page_seconds,3)}))
        # Hold the real worker MID-PAGE and run source-writing Submit concurrently.
        original=c.execute("select pg_get_functiondef(oid) from pg_proc where pronamespace=%s::regnamespace and proname='reserve_background_item'",(b.PRIVATE,)).fetchone()[0]
        injected=original.replace(' return true;\nend', " perform set_config('lock_timeout','10s',true); perform pg_advisory_xact_lock(hashtextextended('isolated-background-pause',0)); perform set_config('lock_timeout','400ms',true);\n return true;\nend")
        assert injected!=original
        c.execute(injected)
        c.execute(f"create function {b.PRIVATE}.test_submit_source() returns trigger language plpgsql security definer set search_path='' as $$begin update {b.SOURCE}.product_movement_history set qty=qty where branch=new.branch_name and movement_date=new.run_date;return new;end$$")
        c.execute(f"create trigger aa_test_submit_source after update of status on {b.SOURCE}.order_submissions for each row execute function {b.PRIVATE}.test_submit_source()")
        pause=b.connect();pause.execute('begin');pause.execute("select pg_advisory_xact_lock(hashtextextended('isolated-background-pause',0))")
        entered=threading.Event();worker_pid=[]
        def paused_worker():
            cc=b.connect()
            try:
                cc.execute('begin');worker_pid.append(cc.execute('select pg_backend_pid()').fetchone()[0]);entered.set()
                answer=work(cc,2);cc.execute('commit');return answer
            finally:cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            future=pool.submit(paused_worker)
            try:
                assert entered.wait(10)
                waiting=False
                for _ in range(30):
                    if c.execute('select cardinality(pg_blocking_pids(%s))>0',(worker_pid[0],)).fetchone()[0]:waiting=True;break
                assert waiting and not future.done(),'Worker did not reach the injected pause'
                c.execute("set statement_timeout='2s'")
                start=time.monotonic();c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='B'")
                print('PASS source-writing Submit while worker is paused mid-page; seconds',round(time.monotonic()-start,3))
            finally:
                pause.execute('rollback');pause.close();c.execute("set statement_timeout='8s'")
            resumed=future.result(timeout=15);assert resumed['state']=='retry_busy',resumed
        c.execute(original);c.execute(f'drop trigger aa_test_submit_source on {b.SOURCE}.order_submissions;drop function {b.PRIVATE}.test_submit_source()')
        # Publish a complete replacement concurrently with a real worker page.
        # The short ledger SHARE lock fences mixed reads; import only queues metadata.
        c.execute(f"update {b.PRIVATE}.reservation_jobs set next_attempt_at=now() where branch='B' and category='Medicine'")
        generation=c.execute(f'select generation from {b.PRIVATE}.ledger_publication').fetchone()[0]
        def replace_ledger():
            cc=b.connect();begin=time.monotonic()
            try:
                cc.execute('begin')
                cc.execute(f'create temp table replacement on commit drop as select * from {b.SOURCE}.stk_ledger_batch')
                cc.execute("update replacement set source_file_sha256=repeat('d',64),imported_at=statement_timestamp()")
                cc.execute(f'delete from {b.SOURCE}.stk_ledger_batch')
                cc.execute(f'insert into {b.SOURCE}.stk_ledger_batch select * from replacement')
                marker(cc);cc.execute('commit')
                return time.monotonic()-begin
            finally:cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            processing=pool.submit(compete,0)
            importing=pool.submit(replace_ledger)
            processing.result(timeout=15);upload_seconds=importing.result(timeout=15)
        assert upload_seconds<8,upload_seconds
        assert c.execute(f'select generation from {b.PRIVATE}.ledger_publication').fetchone()[0]==generation+1
        assert c.execute(f'select count(*) from {b.PRIVATE}.lines l where l.qty<>(select coalesce(sum(a.qty),0) from {b.PRIVATE}.allocations a where a.line_id=l.id)').fetchone()[0]==0
        print('PASS atomic ledger replacement concurrent with worker; seconds',round(upload_seconds,3))
        for _ in range(15):
            if work(c,100)['state']=='idle':break
        # A changed source needs review, never an automatic release/rewrite.
        c.execute(f"update {b.SOURCE}.product_movement_history set qty=11 where branch='B' and item_code='P01'")
        c.execute(f"update {b.PRIVATE}.reservation_jobs set status='queued',cursor_item='P00',next_attempt_at=now() where branch='B' and category='Medicine'")
        assert work(c,10)['review']==1
        assert c.execute(f"select qty from {b.PRIVATE}.lines where branch='B' and item_code='P01'").fetchone()[0]==10
        # Persist unexpected errors without losing/advancing the failed page.
        body=c.execute("select pg_get_functiondef(oid) from pg_proc where pronamespace=%s::regnamespace and proname='reserve_background_item'",(b.PRIVATE,)).fetchone()[0]
        c.execute(f"create or replace function {b.PRIVATE}.reserve_background_item(p_branch text,p_date date,p_category text,p_item text,p_expected numeric,p_report date,p_hash text) returns boolean language plpgsql set search_path='' as $$begin raise exception 'Injected isolated failure';end$$")
        c.execute(f"update {b.PRIVATE}.reservation_jobs set status='queued',cursor_item=null,next_attempt_at=now() where branch='B' and category='Medicine'")
        for index in range(5):
            result=work(c,1);assert result['state']=='retry_error',result
            c.execute(f"update {b.PRIVATE}.reservation_jobs set next_attempt_at=now() where branch='B' and category='Medicine'")
        failure=c.execute(f"select status,failures,cursor_item,last_error from {b.PRIVATE}.reservation_jobs where branch='B' and category='Medicine'").fetchone()
        assert failure[0]=='failed' and failure[1]==5 and failure[2] is None and 'Injected isolated failure' in failure[3],failure
        c.execute(body)
        print('PASS source-change review and bounded persistent failure/backoff without advancing the page')
        # Only cron/privileged SQL may publish or run private jobs.
        c.execute('set role authenticated');b.expect_error(lambda:work(c),'42501');c.execute('reset role')
        c.execute('set role anon');b.expect_error(lambda:marker(c),'42501');c.execute('reset role')
        print('PASS private worker/publication/table authorization; no business fixtures retained')
    finally:
        c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
