"""Completion milestones are derived from uploaded authoritative order items."""
import concurrent.futures
import json
import threading
import uuid
import batch_reservations_db_test as b
import amend_pick_db_test as a
from category_handoff_db_test import claim,CLIENT_A,CLIENT_B

MIGRATION=b.ROOT/'supabase/migrations/20261127122631_mobile_pick_branch_completion.sql'

def action(c,token,name,item,revision=0,qty=None,category='Medicine',branch='A',user=b.USER_A,client=CLIENT_A,picker='Picker A'):
    c.execute("select set_config('request.jwt.claim.sub',%s,false)",(user,))
    c.execute("select set_config('request.jwt.claims',%s,false)",(json.dumps({'sub':user,'role':'authenticated'}),))
    return c.execute(f"select {b.SOURCE}.mobile_pick_batch_claimed(%s,%s,%s,%s,(now() at time zone 'Asia/Dubai')::date,%s,%s,%s,%s::numeric,%s,%s,%s,false)",
      (client,token,name,branch,category,picker,item,qty,revision,str(uuid.uuid4()),item)).fetchone()[0]

def summary(c,branch='A'):
    return c.execute(f"select to_jsonb(s) from {b.SOURCE}.mobile_pick_branch_completion s where branch=%s",(branch,)).fetchone()[0]

def main():
    c=b.connect()
    try:
        a.prepare(c)
        c.execute(MIGRATION.read_text(encoding='utf-8').replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
        for item in ('MED1','MED2','GEN1','GEN2'): b.fixture(c,item,(('POOL',100,30),))
        c.execute(f"update {b.SOURCE}.daily_order set store_item_classifications='General' where item_code like 'GEN%'")
        c.execute(f"update {b.SOURCE}.product_movement_history set store_item_classifications='General' where item_code like 'GEN%'")
        med=claim(c)['claim_id'];gen=claim(c,category='General',user=b.USER_B,client=CLIENT_B,picker='Picker B')['claim_id']
        general={'category':'General','user':b.USER_B,'client':CLIENT_B,'picker':'Picker B'}
        m1=action(c,med,'not_found','MED1')['line']
        action(c,med,'submit','MED1',revision=m1['revision'])
        assert summary(c)['completion_status']=='partial_medicine' and summary(c)['medicine_partially_completed']
        m2=action(c,med,'barcode_unreadable','MED2')['line']
        action(c,med,'submit','MED2',revision=m2['revision'])
        s=summary(c);assert s['medicine_completed'] and not s['fully_completed'] and s['completion_status']=='medicine_completed'
        assert c.execute(f"select is_completed,completed_at is not null from {b.SOURCE}.mobile_pick_category_status where category='Medicine' and branch='A'").fetchone()==(True,True)
        claim(c,'release',token=med)
        med=claim(c)['claim_id']
        assert c.execute(f"select status,is_completed from {b.SOURCE}.mobile_pick_category_status where category='Medicine' and branch='A'").fetchone()==('completed',True)
        print('PASS partial upload marks Partial Medicine; zero Not found/unreadable count; completed category persists on review')
        g1=action(c,gen,'scan_reserve','GEN1',**general)['line']
        g1=action(c,gen,'confirm_pick','GEN1',revision=g1['revision'],qty=4,**general)['line']
        action(c,gen,'submit','GEN1',revision=g1['revision'],**general)
        assert not summary(c)['fully_completed']
        g2=action(c,gen,'not_found','GEN2',**general)['line']
        action(c,gen,'submit','GEN2',revision=g2['revision'],**general)
        s=summary(c);assert s['fully_completed'] and s['completion_status']=='fully_completed' and s['completed_at']
        assert s['medicine_required']==2 and s['general_required']==2
        c.execute(f"select {b.PRIVATE}.refresh_completion('A',(now() at time zone 'Asia/Dubai')::date,'Repeat')")
        again=summary(c);assert s==again
        print('PASS both sections mark branch fully completed, short Qty counts, time/revision are stable on repeat')
        # Resubmission after an authoritative Qty change invalidates the old completion.
        c.execute(f"update {b.SOURCE}.product_movement_history set qty=11 where branch='A' and item_code='MED1'")
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
        s=summary(c);assert not s['medicine_completed'] and s['general_completed'] and s['completion_status']=='general_completed' and s['completed_at'] is None
        claim(c,'release',token=med)
        assert c.execute(f"select status,is_completed from {b.SOURCE}.mobile_pick_category_status where category='Medicine' and branch='A'").fetchone()==('available',False)
        print('PASS changed order/resubmission cannot retain stale completion even on old-client exit')
        # Empty categories do not block a branch with only one required section.
        c.execute(f"delete from {b.SOURCE}.product_movement_history where branch='B' and item_code like 'GEN%'")
        only=claim(c,branch='B')['claim_id']
        for item in ('MED1','MED2'):
            line=action(c,only,'not_found',item,branch='B')['line']
            action(c,only,'submit',item,revision=line['revision'],branch='B')
        assert summary(c,'B')['fully_completed'] and not summary(c,'B')['general_completed']
        c.execute(f"select {b.PRIVATE}.refresh_completion('EMPTY',(now() at time zone 'Asia/Dubai')::date,'')")
        assert not summary(c,'EMPTY')['fully_completed']
        print('PASS single-section branch finishes; empty branch is never completed')
        c.execute(f"insert into {b.SOURCE}.branches values('D','APG',true)")
        c.execute(f"insert into {b.SOURCE}.order_submissions values('D',(now() at time zone 'Asia/Dubai')::date,'submitted')")
        c.execute(f"insert into {b.SOURCE}.product_movement_history(branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications) select 'D',movement_date,item_code,item_name,movement_type,qty,store_item_classifications from {b.SOURCE}.product_movement_history where branch='A' and item_code like 'GEN%'")
        c.execute(f"insert into {b.SOURCE}.daily_order select 'D',run_date,item_code,store_item_classifications,barcode from {b.SOURCE}.daily_order where branch='A' and item_code like 'GEN%'")
        dg=claim(c,branch='D',category='General',user=b.USER_B,client=CLIENT_B,picker='Picker B')['claim_id']
        d1=action(c,dg,'not_found','GEN1',branch='D',**general)['line']
        action(c,dg,'submit','GEN1',revision=d1['revision'],branch='D',**general)
        assert summary(c,'D')['completion_status']=='partial_general'
        print('PASS partial General has its own explicit persisted status')

        # Concurrent final uploads in independently claimed sections share one milestone lock.
        cm=claim(c,branch='C')['claim_id'];cg=claim(c,branch='C',category='General',user=b.USER_B,client=CLIENT_B,picker='Picker B')['claim_id']
        last=[]
        for token,items,opts in [(cm,('MED1','MED2'),{}),(cg,('GEN1','GEN2'),general)]:
            first=action(c,token,'not_found',items[0],branch='C',**opts)['line']
            action(c,token,'submit',items[0],revision=first['revision'],branch='C',**opts)
            final=action(c,token,'not_found',items[1],branch='C',**opts)['line']
            last.append((token,items[1],final['revision'],opts))
        assert summary(c,'C')['completion_status']=='partial_both'
        barrier=threading.Barrier(2)
        def finish(args):
            token,item,revision,opts=args
            with b.connect() as conn:
                barrier.wait()
                return action(conn,token,'submit',item,revision=revision,branch='C',**opts)
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:list(pool.map(finish,last))
        assert summary(c,'C')['fully_completed']
        print('PASS simultaneous final Medicine/General uploads produce one correct full-branch state')
        c.execute(f"grant select on {b.SOURCE}.app_users to authenticated")
        c.execute('set role authenticated')
        b.expect_error(lambda:c.execute(f"update {b.SOURCE}.mobile_pick_branch_completion set fully_completed=true"),'42501')
        b.expect_error(lambda:c.execute(f"select {b.PRIVATE}.refresh_completion('A',current_date,'Forged')"),'42501')
        directory=c.execute(f"select {b.SOURCE}.mobile_pick_directory((now() at time zone 'Asia/Dubai')::date)").fetchone()[0]
        assert next(x for x in directory if x['name']=='C')['completion_status']=='fully_completed'
        c.execute('reset role')
        print('PASS server-derived completion metadata, read-only RLS and live directory')
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
        c.close()
if __name__=='__main__':main()
