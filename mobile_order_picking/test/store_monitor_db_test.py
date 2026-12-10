"""Store monitor/corrections: isolated real PostgreSQL transactions only."""
import uuid
import json
import concurrent.futures
import threading
import batch_reservations_db_test as b
import amend_pick_db_test as a
from branch_completion_db_test import MIGRATION as COMPLETION,action
from category_handoff_db_test import claim,auth,CLIENT_A,CLIENT_B
EXPORT=b.ROOT/'supabase/migrations/20261127132925_mobile_pick_transfer_excel_export.sql'
MIGRATION=b.ROOT/'supabase/migrations/20261127142920_store_picking_monitor.sql'

def install(c,p):
    sql=p.read_text(encoding='utf-8')
    if p==MIGRATION:
        start=sql.index('do $publication$');end=sql.index('revoke all on function',start);sql=sql[:start]+sql[end:]
    c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
def correct(c,l,qty,outcome='prepared',returned=False,request=None):
    return c.execute(f"select {b.SOURCE}.store_pick_correct(%s,%s,%s,%s,%s,%s,'Manual review')",(l['id'],l['revision'],qty,outcome,returned,request or str(uuid.uuid4()))).fetchone()[0]
def monitor(c):
    return c.execute(f"select {b.SOURCE}.store_pick_monitor((now() at time zone 'Asia/Dubai')::date)").fetchone()[0]
def section(c,branch='A',category='Medicine'):
    return next(s for v in monitor(c)['branches'] if v['branch']==branch for s in v['sections'] if s['category']==category)
def items(c,branch='A'):
    return c.execute(f"select {b.SOURCE}.store_pick_items(%s,(now() at time zone 'Asia/Dubai')::date)",(branch,)).fetchone()[0]
def main():
    c=b.connect()
    try:
        a.prepare(c);install(c,COMPLETION)
        for code,pools in [('MISSING',(('',20,None),)),('UNREAD',(('001',1,30),('002',20,60))),('GEN',(('G',20,30),))]:b.fixture(c,code,pools)
        c.execute(f"alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text")
        c.execute(f"alter table {b.SOURCE}.app_users add column user_name text")
        c.execute(f"update {b.SOURCE}.app_users set user_name='Store Reviewer'")
        c.execute(f"update {b.SOURCE}.daily_order set store_item_classifications='General' where item_code='GEN'")
        install(c,EXPORT);install(c,MIGRATION);auth(c)
        assert section(c)['uploaded']==0 and not section(c)['started']
        token=claim(c)['claim_id'];assert section(c)['connection']=='working'
        rows=[]
        for code,kind in [('MISSING','not_found'),('UNREAD','barcode_unreadable')]:
            l=action(c,token,kind,code)['line'];l=action(c,token,'submit',code,revision=l['revision'])['line'];rows.append(l)
        assert section(c)['uploaded']==2 and section(c)['not_found']==1 and section(c)['unreadable']==1
        assert len(items(c))==3 and all('owner_id' not in x for x in items(c))
        l=rows[0];auth(c,b.USER_B);c.execute('set role authenticated')
        request=str(uuid.uuid4());r=correct(c,l,2,request=request);assert r['qty']==2 and r['batches']==[{'batch_no':'','qty':2}]
        assert correct(c,l,2,request=request)==r
        b.expect_error(lambda:correct(c,l,3),'PT409')
        c.execute('reset role')
        current=c.execute(f"select to_jsonb(l) from {b.PRIVATE}.lines l where id=%s",(l['id'],)).fetchone()[0]
        assert current['prepared_by']==l['prepared_by'] and current['owner_id']==b.USER_A and current['store_corrected_by']=='Store Reviewer'
        assert section(c)['not_found']==0
        b.expect_error(lambda:correct(c,current,1),'22023')
        corrected=correct(c,current,1,returned=True);assert corrected['qty']==1
        print('PASS live progress, guarded cross-owner correction, blank batches, original preparer, idempotency and explicit returned-stock release')
        u=rows[1];auth(c,b.USER_B)
        r=correct(c,u,3);assert r['batches']==[{'batch_no':'001','qty':1},{'batch_no':'002','qty':2}]
        after=next(x for x in items(c) if x['item_code']=='UNREAD');assert after['qty']==3 and not after['barcode_unreadable']
        c.execute(f"update {b.PRIVATE}.category_claims set lease_until=now()-interval '1 second' where branch='A' and category='Medicine'")
        assert section(c)['connection']=='disconnected'
        c.execute(f"update {b.PRIVATE}.category_claims set active=false where branch='A'")
        assert section(c)['connection']=='paused'
        # Combined output remains one strict template row set, no metadata columns.
        b.expect_error(lambda:c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Both')"),'PT409')
        gen=claim(c,category='General')['claim_id']
        g=action(c,gen,'not_found','GEN',category='General')['line'];action(c,gen,'submit','GEN',revision=g['revision'],category='General')
        both=c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Both')").fetchone()[0]
        assert len(both['rows'])==3 and all(x['item_code']!='GEN' for x in both['rows'])
        print('PASS lost connection versus intentional exit, manual unreadable recovery and exact combined positive-only export')
        # Posted positive Transfers are immutable; failed corrections are atomic.
        current=c.execute(f"select to_jsonb(l) from {b.PRIVATE}.lines l where item_code='UNREAD' and branch='A'").fetchone()[0]
        b.expect_error(lambda:correct(c,current,11),'PT409')
        c.execute(f"update {b.PRIVATE}.lines set status='reconciled' where id=%s",(current['id'],))
        b.expect_error(lambda:correct(c,current,4),'PT409')
        # Two reviewers at different branches cannot allocate the same units.
        for br in ['A','B']:
            c.execute(f"insert into {b.SOURCE}.product_movement_history(branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications) values(%s,(now() at time zone 'Asia/Dubai')::date,'RACE','Race item','daily_order',10,'Medicine')",(br,))
            c.execute(f"insert into {b.SOURCE}.daily_order(branch,run_date,item_code,store_item_classifications,barcode) values(%s,(now() at time zone 'Asia/Dubai')::date,'RACE','Medicine','RACE')",(br,))
        c.execute(f"insert into {b.SOURCE}.stk_ledger_batch values('APG',68,'STORE',(now() at time zone 'Asia/Dubai')::date,'RACE','POOL',(now() at time zone 'Asia/Dubai')::date+30,3,'hash',now())")
        race=[]
        for br,usr,client in [('A',b.USER_A,CLIENT_A),('B',b.USER_B,CLIENT_B)]:
            t=claim(c,branch=br,user=usr,client=client)['claim_id']
            kw={'branch':br,'user':usr,'client':client}
            l=action(c,t,'not_found','RACE',**kw)['line'];l=action(c,t,'submit','RACE',revision=l['revision'],**kw)['line'];race.append((l,usr))
        gate=threading.Barrier(2)
        def compete(pair):
            cc=b.connect()
            try:
                auth(cc,pair[1]);gate.wait(timeout=10)
                try:correct(cc,pair[0],2);return 'ok'
                except Exception as e:return e.sqlstate
            finally:cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            results=list(pool.map(compete,race))
        assert sorted(results)==['PT409','ok'],results
        assert c.execute(f"select sum(qty) from {b.PRIVATE}.allocations where item_code='RACE'").fetchone()[0]==2
        print('PASS simultaneous reviewers reserve a shared SKU atomically without double allocation')
        auth(c);c.execute('set role anon');b.expect_error(lambda:monitor(c),'42501');c.execute('reset role')
        c.execute(f"update {b.SOURCE}.app_users set is_active=false where user_id=%s",(b.USER_A,));c.execute('set role authenticated')
        b.expect_error(lambda:items(c),'42501');c.execute('reset role')
        print('PASS settled/source/Qty fences and inactive/anonymous authorization')
    finally:
        c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
