"""Real recovery/history and contention checks, confined to disposable schemas."""
import concurrent.futures
import threading
import uuid
import batch_reservations_db_test as b
import amend_pick_db_test as a
import store_monitor_db_test as sm
from work_cycle_ledger_db_test import MIGRATION as CYCLE
from branch_completion_db_test import action
from category_handoff_db_test import claim,auth

MIGRATION=b.ROOT/'supabase/migrations/20261127152424_store_pick_recovery_history.sql'

def status(c,line,request):
    return c.execute(f'select {b.SOURCE}.store_pick_correction_status(%s,%s)',(line,request)).fetchone()[0]
def history(c,line,before=None,limit=25):
    return c.execute(f'select {b.SOURCE}.store_pick_correction_history(%s,%s,%s)',(line,before,limit)).fetchone()[0]
def current(c,line):
    return c.execute(f'select to_jsonb(l) from {b.PRIVATE}.lines l where id=%s',(line,)).fetchone()[0]

def main():
    c=b.connect()
    try:
        a.prepare(c)
        for code in ['HISTORY','BLANK']:b.fixture(c,code,((('' if code=='BLANK' else '0001'),20,30),))
        c.execute(f'alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text')
        c.execute(f'alter table {b.SOURCE}.app_users add column user_name text')
        c.execute(f"update {b.SOURCE}.app_users set user_name='Store Reviewer'")
        for p in [sm.COMPLETION,sm.EXPORT,sm.MIGRATION,CYCLE,MIGRATION]:sm.install(c,p)
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set report_date=({b.PRIVATE}.work_cycle_start() at time zone 'Asia/Dubai')::date,imported_at={b.PRIVATE}.work_cycle_start()+least(interval '1 hour',(now()-{b.PRIVATE}.work_cycle_start())/2)")
        auth(c)
        assert sm.section(c)['started_items']==0
        t=claim(c)['claim_id'];assert sm.section(c)['opened'] and not sm.section(c)['work_started']
        claim(c,'release',token=t)
        assert sm.section(c)['connection']=='paused' and not sm.section(c)['work_started']
        t=claim(c)['claim_id']
        l=action(c,t,'scan_reserve','HISTORY')['line']
        assert sm.section(c)['started_items']==1 and sm.section(c)['work_started']
        claim(c,'release',token=t)
        assert sm.section(c)['connection']=='paused' and sm.section(c)['work_started']
        t=claim(c)['claim_id']
        l=current(c,l['id'])
        l=a.action(c,t,'not_found','HISTORY',revision=l['revision'],returned=True)['line']
        l=action(c,t,'submit','HISTORY',revision=l['revision'])['line']
        z=action(c,t,'not_found','BLANK')['line'];z=action(c,t,'submit','BLANK',revision=z['revision'])['line']
        auth(c,b.USER_B);c.execute('set role authenticated')
        assert history(c,l['id'])=={'entries':[],'next_before':None}
        request=str(uuid.uuid4());assert status(c,l['id'],request)=={'state':'unconfirmed'}
        result=sm.correct(c,l,2,request=request)
        s=status(c,l['id'],request);assert s['state']=='saved' and s['response']==result and not s['superseded']
        assert sm.correct(c,l,2,request=request)==result
        assert len(history(c,l['id'])['entries'])==1 # replay creates no extra event
        c.execute('reset role')
        auth(c,b.USER_A);c.execute('set role authenticated')
        b.expect_error(lambda:status(c,l['id'],request),'42501')
        auth(c,b.USER_B)
        b.expect_error(lambda:status(c,z['id'],request),'42501')
        c.execute('reset role')
        l=current(c,l['id']);sm.correct(c,l,1,returned=True)
        l=current(c,l['id']);sm.correct(c,l,3)
        s=status(c,l['id'],request);assert s['superseded'] and s['current_qty']==3
        page=history(c,l['id'],limit=2);assert len(page['entries'])==2 and page['next_before']
        tail=history(c,l['id'],before=page['next_before'],limit=2)
        entries=page['entries']+tail['entries'];assert len(entries)==3 and tail['next_before'] is None
        assert len({e['id'] for e in entries})==3 and [e['after_qty'] for e in entries]==[3,1,2]
        assert entries[0]['actor']=='Store Reviewer' and entries[1]['before_qty']==2
        assert 'explicitly returned' in entries[1]['note']
        assert entries[0]['after_batches']==[{'batch_no':'0001','qty':3}]
        assert all('owner_id' not in str(e) and 'expiry_date' not in str(e) and 'actor_id' not in str(e) for e in entries)
        sm.correct(c,z,1);assert history(c,z['id'])['entries'][0]['after_batches']==[{'batch_no':'','qty':1}]
        for limit in [0,51]:b.expect_error(lambda:history(c,l['id'],limit=limit),'22023')
        b.expect_error(lambda:history(c,l['id'],before=0),'22023')
        b.expect_error(lambda:history(c,str(uuid.uuid4())),'42501')
        print('PASS opened-only versus real scan/paused, exact receipt replay, ownership, superseded results, cursor history, blank batches and sanitized fields')

        # The checker must wait for the write, then see its committed receipt.
        l=current(c,l['id']);request2=str(uuid.uuid4())
        writer=b.connect();auth(writer,b.USER_B);writer.execute('begin')
        try:
            result2=sm.correct(writer,l,4,request=request2)
            entered=threading.Event()
            def recover():
                cc=b.connect()
                try:
                    auth(cc,b.USER_B);entered.set();return status(cc,l['id'],request2)
                finally:cc.close()
            with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(recover);assert entered.wait(10)
                # Synchronize via actual pg_locks rather than time-dependent sleep.
                waiting=False
                for _ in range(30):
                    if c.execute("select exists(select 1 from pg_locks where locktype='advisory' and not granted)").fetchone()[0]:waiting=True;break
                assert waiting and not future.done()
                writer.execute('commit')
                recovered=future.result(timeout=15)
                assert recovered['state']=='saved' and recovered['response']==result2 and not recovered['superseded']
        finally:writer.execute('rollback');writer.close()
        assert len(history(c,l['id'])['entries'])==4
        print('PASS recovery blocks behind an in-flight correction and observes its committed receipt without another write')

        # Verify an index supports bounded history without scanning every event.
        c.execute(f"insert into {b.PRIVATE}.events(line_id,actor_id,action,before_state,after_state) select %s,%s,'store_correct','{{}}'::jsonb,'{{}}'::jsonb from generate_series(1,2000)",(z['id'],b.USER_B))
        c.execute(f'analyze {b.PRIVATE}.events')
        plan=c.execute(f"explain (analyze,format json) select * from {b.PRIVATE}.events where line_id=%s and action='store_correct' order by id desc limit 26",(l['id'],)).fetchone()[0][0]
        assert 'mobile_pick_correction_history_idx' in str(plan),plan
        print('PASS correction history uses its partial index and bounded page size')
        auth(c,b.USER_B);c.execute('set role anon')
        b.expect_error(lambda:history(c,l['id']),'42501');b.expect_error(lambda:status(c,l['id'],request),'42501');c.execute('reset role')
        c.execute(f'update {b.SOURCE}.app_users set is_active=false where user_id=%s',(b.USER_B,));c.execute('set role authenticated')
        b.expect_error(lambda:history(c,l['id']),'42501');b.expect_error(lambda:status(c,l['id'],request),'42501');c.execute('reset role')
        print('PASS anonymous/inactive accounts blocked from history and receipt recovery')
    finally:
        c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
