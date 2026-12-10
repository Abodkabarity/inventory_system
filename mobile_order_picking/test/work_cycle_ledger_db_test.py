"""21:00 ledger validity and real guarded writes, using disposable schemas."""
import batch_reservations_db_test as b
import amend_pick_db_test as a
import store_monitor_db_test as sm
from branch_completion_db_test import action
from category_handoff_db_test import claim,auth

MIGRATION=b.ROOT/'supabase/migrations/20261127150213_mobile_pick_work_cycle_ledger.sql'

def snapshot(c,at):
    return c.execute(f"select to_jsonb(s) from {b.PRIVATE}.cycle_ledger(%s::timestamptz) s",(at,)).fetchone()
def ledger(c,date,imported,hash='hash'):
    c.execute(f'delete from {b.SOURCE}.stk_ledger_batch')
    c.execute(f"insert into {b.SOURCE}.stk_ledger_batch values('APG',68,'STORE',%s,'MID','0001','2027-12-31',20,%s,%s::timestamptz)",(date,hash,imported))
def main():
    c=b.connect()
    try:
        a.prepare(c)
        for code in ['MID','NEW']:b.fixture(c,code,(('0001',5,30),('0002',20,60)))
        c.execute(f"alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text")
        c.execute(f"alter table {b.SOURCE}.app_users add column user_name text")
        c.execute(f"update {b.SOURCE}.app_users set user_name='Store Reviewer'")
        sm.install(c,sm.COMPLETION);sm.install(c,sm.EXPORT);sm.install(c,sm.MIGRATION)
        c.execute(f'create temporary table saved_cycle_ledger as select * from {b.SOURCE}.stk_ledger_batch')
        # Capture bodies to prove only the reviewed freshness blocks changed.
        names=['batch_action_base','amend_pick','reconcile']
        before={n:c.execute("select pg_get_functiondef(p.oid) from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace where ns.nspname=%s and p.proname=%s",(b.PRIVATE,n)).fetchone()[0] for n in names}
        before['store_pick_correct']=c.execute(f"select pg_get_functiondef('{b.SOURCE}.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'::regprocedure)").fetchone()[0]
        sm.install(c,MIGRATION)
        ledger(c,'2026-11-26','2026-11-26T22:00:00+04:00')
        for at in ['2026-11-26T23:59:59+04:00','2026-11-27T00:00:00+04:00','2026-11-27T08:00:00+04:00','2026-11-27T20:59:59+04:00']:
            assert snapshot(c,at),at
        assert not snapshot(c,'2026-11-27T21:00:00+04:00')
        assert not snapshot(c,'2026-11-26T21:59:59+04:00') # import cannot be from future
        ledger(c,'2026-11-27','2026-11-27T21:00:00+04:00')
        assert snapshot(c,'2026-11-27T21:00:00+04:00')
        assert snapshot(c,'2026-11-28T08:00:00+04:00')
        assert not snapshot(c,'2026-11-28T21:00:00+04:00')
        ledger(c,'2026-12-31','2026-12-31T22:00:00+04:00')
        assert snapshot(c,'2027-01-01T08:00:00+04:00')
        c.execute("set timezone='America/New_York'")
        assert snapshot(c,'2027-01-01T08:00:00+04:00')
        c.execute("set timezone='UTC'")
        print('PASS nightly upload remains valid through midnight/morning, exact 21:00 expiry/new upload, year and server-timezone boundaries')
        ledger(c,'2026-11-25','2026-11-26T22:00:00+04:00')
        assert not snapshot(c,'2026-11-27T08:00:00+04:00') # old report reimported
        ledger(c,'2026-11-28','2026-11-26T22:00:00+04:00')
        assert not snapshot(c,'2026-11-27T08:00:00+04:00') # future report
        ledger(c,'2026-11-26','2026-11-26T20:59:59+04:00')
        assert not snapshot(c,'2026-11-27T08:00:00+04:00')
        c.execute(f"insert into {b.SOURCE}.stk_ledger_batch values('OTHER',99,'OTHER','2026-11-27','MID','F','2027-12-31',100,'foreign','2026-11-27T07:00:00+04:00')")
        assert not snapshot(c,'2026-11-27T08:00:00+04:00')
        ledger(c,'2026-11-26','2026-11-26T22:00:00+04:00')
        c.execute(f"insert into {b.SOURCE}.stk_ledger_batch select company,report_branch_id,branch_name,report_date,'MID2',batch_no,expiry_date,actual_qty,'mixed',imported_at from {b.SOURCE}.stk_ledger_batch")
        assert not snapshot(c,'2026-11-27T08:00:00+04:00')
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256='hash',imported_at=null where item_code='MID2'")
        assert not snapshot(c,'2026-11-27T08:00:00+04:00')
        print('PASS stale/future reports, pre-cycle imports, foreign snapshots, mixed hashes and missing import timestamps rejected')
        c.execute(f'delete from {b.SOURCE}.stk_ledger_batch;insert into {b.SOURCE}.stk_ledger_batch select * from saved_cycle_ledger')
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set report_date=({b.PRIVATE}.work_cycle_start() at time zone 'Asia/Dubai')::date,imported_at={b.PRIVATE}.work_cycle_start()+least(interval '1 hour',(now()-{b.PRIVATE}.work_cycle_start())/2)")
        token=claim(c)['claim_id']
        l=action(c,token,'scan_reserve','MID')['line']
        l=action(c,token,'confirm_pick','MID',revision=l['revision'],qty=5)['line']
        l=a.action(c,token,'amend_pick','MID',qty=6,revision=l['revision'])['line']
        l=action(c,token,'submit','MID',revision=l['revision'])['line']
        c.execute(f"insert into {b.SOURCE}.stk_ledger_batch values('OTHER',99,'OTHER','2099-01-01','FOREIGN','F','2099-12-31',100,'foreign',now())")
        view=action(c,token,'view','MID')
        assert view['ledger_hash']=='hash' and view['report_date']!='2099-01-01'
        assert c.execute(f"select count(*) from {b.PRIVATE}.cycle_ledger()").fetchone()[0]==1
        auth(c,b.USER_B)
        r=sm.correct(c,l,7);assert r['qty']==7
        footprint=c.execute(f"select jsonb_agg(to_jsonb(a)) from {b.PRIVATE}.allocations a").fetchone()[0]
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set imported_at={b.PRIVATE}.work_cycle_start()-interval '1 second'")
        b.expect_error(lambda:action(c,token,'scan_reserve','NEW'),'PT409')
        auth(c,b.USER_B)
        current=c.execute(f"select to_jsonb(l) from {b.PRIVATE}.lines l where id=%s",(l['id'],)).fetchone()[0]
        b.expect_error(lambda:sm.correct(c,current,8),'PT409')
        assert c.execute(f"select jsonb_agg(to_jsonb(a)) from {b.PRIVATE}.allocations a").fetchone()[0]==footprint
        assert current['qty']==7
        b.expect_error(lambda:sm.correct(c,current,6),'22023')
        sm.correct(c,current,6,returned=True)
        print('PASS real scan/confirm/amend/Store correction use the cycle; expiry blocks new units without releasing durable reservations; explicit returns still work')
        current=c.execute(f"select to_jsonb(l) from {b.PRIVATE}.lines l where id=%s",(l['id'],)).fetchone()[0]
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set imported_at=clock_timestamp(),source_file_sha256='new-verified'")
        auth(c,b.USER_A)
        def reconcile(hash='new-verified',ref='ERP-123'):
            return c.execute(f"select {b.SOURCE}.mobile_pick_reconcile(%s,%s,%s,%s)",(l['id'],current['revision'],ref,hash))
        b.expect_error(reconcile,'42501')
        auth(c,b.USER_B);b.expect_error(lambda:reconcile('hash'),'PT409')
        b.expect_error(lambda:reconcile(ref=''),'P0001')
        reconcile()
        assert c.execute(f"select status from {b.PRIVATE}.lines where id=%s",(l['id'],)).fetchone()[0]=='reconciled'
        c.execute('set role authenticated')
        b.expect_error(lambda:c.execute(f'select * from {b.PRIVATE}.cycle_ledger()'),'42501')
        c.execute('reset role')
        print('PASS Transfer reconciliation retains Inventory-only, reference, revision and newer matching verified snapshot requirements; private time helpers inaccessible')
        after={n:c.execute("select pg_get_functiondef(p.oid) from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace where ns.nspname=%s and p.proname=%s",(b.PRIVATE,n)).fetchone()[0] for n in names}
        after['store_pick_correct']=c.execute(f"select pg_get_functiondef('{b.SOURCE}.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'::regprocedure)").fetchone()[0]
        for n in ['batch_action_base','amend_pick','store_pick_correct']:
            old=before[n].replace('\r\n','\n');new=after[n].replace('\r\n','\n')
            start=old.find('select max(');tail=f'select min(source_file_sha256) into v_hash from {b.SOURCE}.stk_ledger_batch where report_date=v_date;'
            end=old.index(tail,start)+len(tail)
            expected=old[:start]+f'select s.report_date,s.source_hash into v_date,v_hash from {b.PRIVATE}.require_cycle_ledger() s;'+old[end:]
            assert expected==new,n
        print('PASS allocator/amend/Store correction bodies unchanged outside the reviewed freshness block; metadata ignores unrelated reports')
    finally:
        c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
