"""Real database concurrency tests in disposable schemas, never business rows."""
import concurrent.futures
import json
import uuid
from pathlib import Path
import batch_reservations_db_test as base
from batch_reservations_db_test import connect, SOURCE, PRIVATE, USER_A, USER_B, fixture, expect_error

CLIENT_A,CLIENT_B=str(uuid.uuid4()),str(uuid.uuid4())

def auth(c,user=USER_A):
    c.execute("select set_config('request.jwt.claim.sub',%s,false)",(user,))
    c.execute("select set_config('request.jwt.claims',%s,false)",(json.dumps({'sub':user,'role':'authenticated'}),))

def claim(c,action='acquire',category='Medicine',user=USER_A,client=CLIENT_A,picker='Picker A',token=None,branch='A'):
    auth(c,user)
    return c.execute(f"select {SOURCE}.mobile_pick_category(%s,%s,(now() at time zone 'Asia/Dubai')::date,%s,%s,%s,%s)",
        (action,branch,category,picker,client,token)).fetchone()[0]

def batch(c,token,action='restore',user=USER_A,client=CLIENT_A,picker='Picker A',item='TEST',revision=0,qty=None,barcode=None):
    auth(c,user)
    return c.execute(f"select {SOURCE}.mobile_pick_batch_claimed(%s,%s,%s,'A',(now() at time zone 'Asia/Dubai')::date,'Medicine',%s,%s,%s,%s,%s,%s,false)",
        (client,token,action,picker,item,qty,revision,str(uuid.uuid4()),barcode)).fetchone()[0]

def main():
    c=connect()
    try:
        base.prepare(c)
        c.execute(f"create table {SOURCE}.branches(branch_name text primary key,branch_group text,is_active bool);create table {SOURCE}.order_submissions(branch_name text,run_date date,status text);")
        sql=(base.ROOT/'supabase/migrations/20261127095314_mobile_pick_branch_workspace.sql').read_text(encoding='utf-8')
        start=sql.index('-- Presence is a private')
        end=sql.index('revoke all on all functions',start)
        sql=sql[:start]+sql[end:]
        sql=sql.replace('mobile_picking_private',PRIVATE).replace('public.',SOURCE+'.')
        c.execute(sql)
        c.execute(f"insert into {SOURCE}.branches values('A','71',true),('B','APG',true),('C','APG',false)")
        c.execute(f"insert into {SOURCE}.order_submissions select branch_name,(now() at time zone 'Asia/Dubai')::date,'submitted' from {SOURCE}.branches")
        fixture(c)
        fixture(c,'PENDING',(('SAME',20,30),))
        auth(c)
        c.execute('set role authenticated')
        expect_error(lambda:base.call(c,'view'),'PT409')
        c.execute('reset role')
        a=claim(c);ta=a['claim_id']
        expect_error(lambda:claim(c,'release',token=None),'PT409')
        expect_error(lambda:claim(c,user=USER_B,client=CLIENT_B,picker='Picker B'),'PT409')
        general=claim(c,category='General',user=USER_B,client=CLIENT_B,picker='Picker B')
        print('PASS exclusive Medicine, independent General, old API cannot bypass claim')
        line=batch(c,ta,'scan_reserve',barcode='TEST')['line']
        line=batch(c,ta,'confirm_pick',qty=7,barcode='TEST',revision=line['revision'])['line']
        pending=batch(c,ta,'scan_reserve',item='PENDING',barcode='PENDING')['line']
        revision=c.execute(f"select revision from {SOURCE}.mobile_pick_category_status where category='Medicine'").fetchone()[0]
        claim(c,'heartbeat',token=ta)
        assert c.execute(f"select revision from {SOURCE}.mobile_pick_category_status where category='Medicine'").fetchone()[0]==revision
        claim(c,'release',token=ta)
        expect_error(lambda:batch(c,ta),'PT409')
        b=claim(c,user=USER_B,client=CLIENT_B,picker='Picker B');tb=b['claim_id']
        lines=batch(c,tb,user=USER_B,client=CLIENT_B,picker='Picker B')['lines']
        restored={x['item_code']:x for x in lines}
        assert restored['TEST']['allocations']==line['allocations'] and restored['TEST']['qty']==7
        assert restored['TEST']['handled_at']==line['handled_at'] and restored['TEST']['prepared_by']=='Picker A'
        assert restored['PENDING']['allocations']==pending['allocations'] and restored['PENDING']['status']=='reserved'
        assert restored['TEST']['revision']>line['revision']
        expect_error(lambda:claim(c,'heartbeat',token=ta),'PT409')
        expect_error(lambda:batch(c,ta,'confirm_pick',revision=line['revision'],qty=7,barcode='TEST'),'PT409')
        submitted=batch(c,tb,'submit',revision=restored['TEST']['revision'],user=USER_B,client=CLIENT_B,picker='Picker B')['line']
        assert c.execute(f"select picker_name,picked_qty from {SOURCE}.mobile_order_pick_results where item_code='TEST'").fetchone()==('Picker A',7)
        assert submitted['prepared_by']=='Picker A'
        print('PASS handoff preserves batches, partial Qty, pending reservation, completion order and original preparer; stale device fenced')
        auth(c)
        directory=c.execute(f"select {SOURCE}.mobile_pick_directory((now() at time zone 'Asia/Dubai')::date)").fetchone()[0]
        assert [x['name'] for x in directory]==['A','B'] and directory[0]['branch_group']=='71'
        c.execute(f"update {PRIVATE}.category_claims set lease_until=now()-interval '1 second' where claim_id=%s",(tb,))
        directory=c.execute(f"select {SOURCE}.mobile_pick_directory((now() at time zone 'Asia/Dubai')::date)").fetchone()[0]
        assert next(x for x in directory[0]['categories'] if x['category']=='Medicine')['status']=='available'
        new=claim(c)
        expect_error(lambda:claim(c,'heartbeat',user=USER_B,client=CLIENT_B,picker='Picker B',token=tb),'PT409')
        print('PASS expired lease takeover, active submitted directory only, authoritative group 71 metadata')
        claim(c,'release',token=new['claim_id'])
        claim(c,'release',category='General',user=USER_B,client=CLIENT_B,picker='Picker B',token=general['claim_id'])
        assert c.execute(f"select status from {SOURCE}.mobile_pick_category_status where category='General'").fetchone()[0]=='available'
        barrier=__import__('threading').Barrier(2)
        def race(user,client,picker):
            with connect() as conn:
                barrier.wait()
                try:return claim(conn,user=user,client=client,picker=picker)['claim_id']
                except __import__('psycopg').Error as e:return e.sqlstate
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            results=list(pool.map(lambda x:race(*x),[(USER_A,CLIENT_A,'Picker A'),(USER_B,CLIENT_B,'Picker B')]))
        assert results.count('PT409')==1,results
        print('PASS simultaneous acquisition: exactly one winner; empty category is never completed')
        c.execute(f"grant select on {SOURCE}.app_users to authenticated")
        auth(c)
        c.execute('set role authenticated')
        assert c.execute(f'select count(*) from {SOURCE}.mobile_pick_category_status').fetchone()[0]==2
        expect_error(lambda:c.execute(f"update {SOURCE}.mobile_pick_category_status set picker_name='BYPASS'"),'42501')
        expect_error(lambda:c.execute(f'select * from {PRIVATE}.category_claims'),'42501')
        c.execute('reset role')
        c.execute(f"update {SOURCE}.app_users set is_active=false where user_id=%s",(USER_A,))
        expect_error(lambda:claim(c),'42501')
        c.execute('set role authenticated')
        assert c.execute(f'select count(*) from {SOURCE}.mobile_pick_category_status').fetchone()[0]==0
        c.execute('reset role')
        print('PASS private proofs, read-only status metadata, inactive account denied')
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {SOURCE} cascade;drop schema if exists {PRIVATE} cascade')
        c.close()
if __name__=='__main__':main()
