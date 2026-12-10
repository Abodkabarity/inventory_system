"""Amend confirmed Qty using disposable schemas and real concurrent sessions."""
import concurrent.futures
import json
import threading
import uuid
import batch_reservations_db_test as b
from category_handoff_db_test import claim, CLIENT_A, CLIENT_B

MIGRATION=b.ROOT/'supabase/migrations/20261127120611_mobile_pick_amend_confirmed_qty.sql'

def action(c,token,name,item='EDIT',qty=None,revision=0,returned=False,user=b.USER_A,client=CLIENT_A,picker='Picker A',branch='A',request=None,barcode=None):
    c.execute("select set_config('request.jwt.claim.sub',%s,false)",(user,))
    c.execute("select set_config('request.jwt.claims',%s,false)",(json.dumps({'sub':user,'role':'authenticated'}),))
    return c.execute(f"select {b.SOURCE}.mobile_pick_batch_claimed(%s,%s,%s,%s,(now() at time zone 'Asia/Dubai')::date,'Medicine',%s,%s,%s::numeric,%s,%s,%s,%s)",
      (client,token,name,branch,picker,item,qty,revision,request or str(uuid.uuid4()),barcode or item,returned)).fetchone()[0]

def prepare(c):
    b.prepare(c)
    c.execute(f"create table {b.SOURCE}.branches(branch_name text primary key,branch_group text,is_active bool);create table {b.SOURCE}.order_submissions(branch_name text,run_date date,status text);")
    sql=(b.ROOT/'supabase/migrations/20261127095314_mobile_pick_branch_workspace.sql').read_text(encoding='utf-8')
    start=sql.index('-- Presence is a private');end=sql.index('revoke all on all functions',start)
    c.execute((sql[:start]+sql[end:]).replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
    c.execute(MIGRATION.read_text(encoding='utf-8').replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
    c.execute(f"insert into {b.SOURCE}.branches values('A','APG',true),('B','APG',true),('C','APG',true)")
    c.execute(f"insert into {b.SOURCE}.order_submissions select branch_name,(now() at time zone 'Asia/Dubai')::date,'submitted' from {b.SOURCE}.branches")

def confirmed(c,token,item,amount,**kw):
    line=action(c,token,'scan_reserve',item,**kw)['line']
    return action(c,token,'confirm_pick',item,qty=amount,revision=line['revision'],**kw)['line']

def main():
    c=b.connect()
    try:
        prepare(c)
        ta=claim(c)['claim_id']
        tb=claim(c,branch='B',user=b.USER_B,client=CLIENT_B,picker='Picker B')['claim_id']
        b.fixture(c,'EDIT',(('FIRST',1,30),('SECOND',20,60)))
        line=confirmed(c,ta,'EDIT',1)
        assert line['allocations']==[{'batch_no':'FIRST','qty':1}]
        rescanned=action(c,ta,'scan_reserve')['line']
        assert rescanned['status']=='confirmed' and rescanned['qty']==1
        assert rescanned['allocations']==line['allocations']
        request=str(uuid.uuid4())
        updated=action(c,ta,'amend_pick',qty=2,revision=line['revision'],request=request)
        assert updated['line']['allocations']==[{'batch_no':'FIRST','qty':1},{'batch_no':'SECOND','qty':1}]
        assert updated['line']['status']=='confirmed' and updated['line']['qty']==2
        assert action(c,ta,'amend_pick',qty=2,revision=line['revision'],request=request)==updated
        b.expect_error(lambda:action(c,ta,'amend_pick',qty=3,revision=line['revision']),'PT409')
        line=updated['line']
        for qty in (0,11,float('nan')):
            b.expect_error(lambda qty=qty:action(c,ta,'amend_pick',qty=qty,revision=line['revision']),'22023' if qty!=11 else 'PT409')
        b.expect_error(lambda:action(c,ta,'amend_pick',qty=3,revision=line['revision'],barcode='WRONG'),'22023')
        b.expect_error(lambda:action(c,ta,'amend_pick',qty=1,revision=line['revision']),'22023')
        line=action(c,ta,'amend_pick',qty=1,revision=line['revision'],returned=True)['line']
        assert line['allocations']==[{'batch_no':'FIRST','qty':1}]
        print('PASS previous Qty and batches preserved; delta-only FEFO, idempotency, stale/wrong barcode, explicit returned delta')
        b.fixture(c,'SHORT',(('ONE',1,30),('TWO',1,60)))
        short=confirmed(c,ta,'SHORT',1)
        b.expect_error(lambda:action(c,ta,'amend_pick',item='SHORT',qty=3,revision=short['revision']),'PT409')
        unchanged=action(c,ta,'view',item='SHORT')['line']
        assert unchanged==short
        print('PASS shortage rolls back all tentative allocations, Qty and revisions')
        # Two branches increasing against the same three-unit pool: each already
        # holds one, so only one of the additional two requests may succeed.
        b.fixture(c,'RACE',(('POOL',3,30),))
        a=confirmed(c,ta,'RACE',1)
        opts={'branch':'B','user':b.USER_B,'client':CLIENT_B,'picker':'Picker B'}
        bb=confirmed(c,tb,'RACE',1,**opts)
        barrier=threading.Barrier(2)
        def compete(token,revision,kw):
            with b.connect() as conn:
                barrier.wait()
                try: return action(conn,token,'amend_pick','RACE',qty=2,revision=revision,**kw)['line']['qty']
                except __import__('psycopg').Error as e:return e.sqlstate
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            results=[f.result() for f in [pool.submit(compete,ta,a['revision'],{}),pool.submit(compete,tb,bb['revision'],opts)]]
        assert results.count('PT409')==1 and results.count(2)==1,results
        assert c.execute(f"select sum(qty) from {b.PRIVATE}.allocations where item_code='RACE'").fetchone()[0]==3
        print('PASS real concurrent amendments cannot double-allocate the last unit')
        uploaded=action(c,ta,'submit','EDIT',revision=line['revision'])['line']
        b.expect_error(lambda:action(c,ta,'amend_pick',qty=2,revision=uploaded['revision']),'PT409')
        claim(c,'release',token=ta)
        b.expect_error(lambda:action(c,ta,'amend_pick',item='SHORT',qty=2,revision=short['revision']),'PT409')
        c.execute('set role authenticated')
        b.expect_error(lambda:c.execute(f'select {b.PRIVATE}.amend_pick(null,null,null,null,null,null,null,null,null,null)'),'42501')
        c.execute('reset role')
        print('PASS uploaded picks, released claims and direct private calls remain blocked')
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
        c.close()

if __name__=='__main__':main()
