"""Readiness + notification regression in disposable schemas, no real orders."""
import background_reservations_db_test as bg
import batch_reservations_db_test as b
import store_monitor_db_test as sm
import offline_sessions_db_test as offline
from category_handoff_db_test import claim,auth

MIGRATION=b.ROOT/'supabase/migrations/20261209120502_mobile_reservation_readiness_live.sql'


def install(c):
    sql=MIGRATION.read_text(encoding='utf-8')
    sql=sql[:sql.index('-- Reuse the existing date-scoped')]
    c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))


def directory(c):
    return c.execute(f"select {b.SOURCE}.mobile_pick_directory((now() at time zone 'Asia/Dubai')::date)").fetchone()[0]


def states(c,branch='A'):
    return {x['category']:x['reservation_state'] for v in directory(c) if v['name']==branch for x in v['categories']}


def main():
    c=b.connect()
    try:
        bg.prepare(c);auth(c)
        c.execute(f'grant select on {b.SOURCE}.app_users to authenticated')
        c.execute(f"update {b.SOURCE}.order_submissions set status='pending' where branch_name='B'")
        # A real General item exercises independent per-section readiness.
        c.execute(f"insert into {b.SOURCE}.product_movement_history(branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications) values('A',(now() at time zone 'Asia/Dubai')::date,'GEN','General item','daily_order',2,'General')")
        c.execute(f"insert into {b.SOURCE}.daily_order(branch,run_date,item_code,store_item_classifications,barcode) values('A',(now() at time zone 'Asia/Dubai')::date,'GEN','General','GEN')")
        c.execute(f"insert into {b.SOURCE}.stk_ledger_batch(company,report_branch_id,branch_name,report_date,item_code,batch_no,expiry_date,actual_qty,source_file_sha256,imported_at,source_row_no) values('APG',68,'STORE',(now() at time zone 'Asia/Dubai')::date,'GEN','G',(now() at time zone 'Asia/Dubai')::date+30,10,repeat('a',64),now(),11)")
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
        assert states(c)=={'Medicine':'reserving','General':'reserving'}
        assert c.execute(f'select count(*) from {b.PRIVATE}.lines').fetchone()[0]==0
        bg.marker(c)
        # General sorts first and becomes ready independently of Medicine.
        for _ in range(4):
            if states(c)['General']=='ready':break
            bg.work(c,2)
        assert states(c)=={'Medicine':'reserving','General':'ready'},states(c)
        revision=c.execute(f"select revision from {b.SOURCE}.mobile_pick_reservation_updates where branch='A' and category='Medicine'").fetchone()[0]
        bg.work(c,1)
        assert c.execute(f"select revision from {b.SOURCE}.mobile_pick_reservation_updates where branch='A' and category='Medicine'").fetchone()[0]==revision,'Cursor progress must not emit redundant metadata'
        bg.drain(c)
        assert states(c)=={'Medicine':'ready','General':'ready'}
        after=c.execute(f"select revision from {b.SOURCE}.mobile_pick_reservation_updates where branch='A' and category='Medicine'").fetchone()[0]
        assert after==revision+1
        token=claim(c)['claim_id'];offline.offline(c,token)
        # New generation invalidates ready immediately on read but preserves pins.
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256=repeat('b',64),imported_at=now()")
        bg.marker(c)
        assert states(c)=={'Medicine':'ready','General':'reserving'}
        for _ in range(6):bg.work(c,2)
        assert states(c)=={'Medicine':'ready','General':'ready'}
        c.execute(f"update {b.PRIVATE}.reservation_jobs set status='failed' where branch='A' and category='General'")
        assert states(c)['General']=='attention'
        # A later Submit is visible at once without reserving synchronously.
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='B'")
        assert states(c,'B')['Medicine']=='reserving'
        assert states(c,'B')['General']=='not_required'
        print('PASS pending Submit, independent readiness, zero-noise page updates, terminal notification, generation invalidation and immutable pins')
        # Empty/old marker never falsely advertises readiness.
        c.execute(f"update {b.PRIVATE}.ledger_publication set source_hash=repeat('c',64)")
        assert states(c)['Medicine']=='ready' # Existing downloaded pin survives.
        c.execute(f"update {b.PRIVATE}.reservation_jobs set status='done' where branch='A' and category='General'")
        assert states(c)['General']=='reserving'
        c.execute('set role authenticated')
        assert directory(c)
        b.expect_error(lambda:c.execute(f"update {b.SOURCE}.mobile_pick_reservation_updates set revision=999"),'42501')
        b.expect_error(lambda:c.execute(f"select {b.PRIVATE}.directory_before_reservation_status(current_date)"),'42501')
        c.execute('reset role')
        c.execute(f"update {b.SOURCE}.app_users set is_active=false where user_id=%s",(b.USER_A,))
        c.execute('set role authenticated')
        b.expect_error(lambda:directory(c),'42501')
        assert c.execute(f'select count(*) from {b.SOURCE}.mobile_pick_reservation_updates').fetchone()[0]==0
        c.execute('reset role');c.execute('set role anon');b.expect_error(lambda:directory(c),'42501');c.execute('reset role')
        print('PASS active-account RLS, no client writes/private base access, anonymous denial and incoherent-ledger readiness fence')
    finally:
        c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()


if __name__=='__main__':main()
