"""Automatic deficit-only ERP batches in disposable schemas. No real stock writes."""
import concurrent.futures
import json
import threading
import time
import uuid
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import store_retained_db_test as retained
import mobile_retained_updates_db_test as updates
import offline_sessions_db_test as offline
import blind_verification_db_test as blind
import parallel_verification_db_test as parallel
import verification_count_limit_db_test as ceiling
import store_scanner_role_db_test as scanner
import verification_preparation_issues_db_test as issues
from category_handoff_db_test import auth, claim, CLIENT_A, CLIENT_B
from psycopg.types.json import Jsonb

MIGRATION = b.ROOT / 'supabase/migrations/20261214062544_export_invalid_batches_refresh.sql'
OUT = b.ROOT / 'outputs/export_batch_refresh_20261214'


def export(c, branch='A', category='Medicine'):
    return c.execute(f"select {b.SOURCE}.store_pick_transfer_export(%s,(now()at time zone 'Asia/Dubai')::date,%s)", (branch, category)).fetchone()[0]


def state(c):
    return {t: c.execute(f"select md5(coalesce(jsonb_agg(to_jsonb(x)order by to_jsonb(x))::text,''))from {b.PRIVATE}.{t} x").fetchone()[0]
            for t in ['lines', 'allocations', 'store_retained_allocations', 'verifications', 'verification_operations']}


def extra_state(c):
    return {t: c.execute(f"select md5(coalesce(jsonb_agg(to_jsonb(x)order by to_jsonb(x))::text,''))from {b.PRIVATE}.{t} x").fetchone()[0]
            for t in ['export_batch_holds', 'export_batch_plans', 'export_batch_receipts']}


def publish(c, letter):
    c.execute(f"update {b.SOURCE}.stk_ledger_batch set source_file_sha256=repeat(%s,64),imported_at=now()", (letter,))
    c.execute(f"with x as(select ctid,row_number()over(order by item_code,batch_no)::int n from {b.SOURCE}.stk_ledger_batch)update {b.SOURCE}.stk_ledger_batch s set source_row_no=x.n from x where s.ctid=x.ctid")
    bg.marker(c)


def batch(c, code, number, qty, days):
    c.execute(f"insert into {b.SOURCE}.stk_ledger_batch(company,report_branch_id,branch_name,report_date,item_code,batch_no,expiry_date,actual_qty,source_file_sha256,imported_at,source_row_no)values('APG',68,'STORE',(now()at time zone 'Asia/Dubai')::date,%s,%s,(now()at time zone 'Asia/Dubai')::date+%s,%s,repeat('a',64),now(),9999)", (code, number, days, qty))


def downloaded(c, token, branch, action='prepare', rows=None):
    return c.execute(f"select {b.SOURCE}.mobile_pick_offline(%s,%s,(now()at time zone 'Asia/Dubai')::date,'Medicine','Picker A',%s,%s,%s,%s)",
      (action, branch, CLIENT_A, token, str(uuid.uuid4()), Jsonb(rows or []))).fetchone()[0]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / 'fixture.json').write_text(json.dumps({'source': b.SOURCE, 'private': b.PRIVATE}), encoding='utf-8')
    print('Disposable fixture:', b.SOURCE, flush=True)
    c = b.connect()
    try:
        bg.prepare(c)
        sql = blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
        c.execute(sql.replace('mobile_picking_private', b.PRIVATE).replace('public.', b.SOURCE + '.'))
        with c.transaction():
            for p in [retained.MIGRATION, updates.MIGRATION, parallel.MIGRATION,
                      b.ROOT/'supabase/migrations/20261211061849_mobile_verified_ledger_cycle_reset.sql',
                      ceiling.MIGRATION]: sm.install(c, p)
        c.execute(f'alter table {b.SOURCE}.app_users add column branch_name text,add column zone text')
        sql = scanner.MIGRATION.read_text(encoding='utf-8').split('create function public.store_scanner_request_guard()')[0]
        with c.transaction():
            c.execute(sql.replace('mobile_picking_private', b.PRIVATE).replace('public.', b.SOURCE + '.'))
            sm.install(c, issues.MIGRATION)
        c.execute(f"update {b.SOURCE}.product_movement_history set qty=2 where movement_type='daily_order'")
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name in('A','B')")
        auth(c)
        bg.marker(c); bg.drain(c)
        for branch in ['A', 'B']:
            token = claim(c, branch=branch)['claim_id']
            downloaded(c, token, branch)
            rows = [updates.row(c.execute(f'select to_jsonb(l)from {b.PRIVATE}.lines l where branch=%s and item_code=%s', (branch, f'P{i:02d}')).fetchone()[0], 2) for i in range(1, 6)]
            assert downloaded(c, token, branch, 'sync', rows)['completed']
            verifier = c.execute(f"select {b.SOURCE}.mobile_verify('claim',%s,(now()at time zone 'Asia/Dubai')::date,'Medicine','Verifier',%s)", (branch, CLIENT_B)).fetchone()[0]
            counts = [dict(item_code=f'P{i:02d}', qty=2, barcode=f'P{i:02d}') for i in range(1, 6)]
            c.execute(f"select {b.SOURCE}.mobile_verify('finish',%s,(now()at time zone 'Asia/Dubai')::date,'Medicine','Verifier',%s,%s,%s,%s,%s)", (branch, CLIENT_B, verifier['claim_id'], verifier['generation'], str(uuid.uuid4()), Jsonb(counts)))
        physical = state(c)
        with c.transaction():
            sm.install(c, MIGRATION)
            sm.install(c, b.ROOT/'supabase/migrations/20261214073120_export_priority_unstarted_reservations.sql')
        assert state(c) == physical
        first = export(c)
        assert len(first['rows']) == 5 and all(x['batch_no'] == '0001' and x['batch_qty'] == 2 for x in first['rows'])
        assert c.execute(f'select count(*)from {b.PRIVATE}.export_batch_holds').fetchone()[0] == 0
        before = extra_state(c)
        assert export(c) == first and extra_state(c) == before
        assert export(c, category='Both')['rows'] == first['rows']
        print('PASS covered batches unchanged; repeat exports do not duplicate holds/plans/receipts; Both uses same rows', flush=True)

        c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P01' and batch_no='0001'")
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=3 where item_code='P02' and batch_no='0001'")
        batch(c, 'P01', 'NEW', 10, 40)
        batch(c, 'P02', 'NEW', 1, 40)  # Exactly enough across both branches: no double charging the moved budget.
        batch(c, 'P03', 'EARLIER', 100, 5)  # Must not reshuffle the valid original.
        batch(c, 'P01', 'EXPIRED', 100, -1)
        publish(c, 'b')
        started = time.perf_counter(); result = export(c)
        export_ms = round(1000*(time.perf_counter()-started),2)
        (OUT/'timing.json').write_text(json.dumps({'five_products_round_trip_ms':export_ms}),encoding='utf-8')
        rows = result['rows']
        (OUT/'refreshed_export.json').write_text(json.dumps(result,indent=2),encoding='utf-8')
        p1 = [x for x in rows if x['item_code'] == 'P01']
        p2 = [x for x in rows if x['item_code'] == 'P02']
        assert [(x['batch_no'], x['batch_qty'])for x in p1] == [('NEW', 2)]
        assert [(x['batch_no'], x['batch_qty'])for x in p2] == [('0001', 1), ('NEW', 1)]
        assert next(x for x in rows if x['item_code'] == 'P03')['batch_no'] == '0001'
        assert all(set(x) == {'item_code','description','quantity','batch_no','expiry_date','batch_qty'} for x in rows)
        assert state(c) == physical
        before = extra_state(c)
        assert export(c) == result and extra_state(c) == before
        assert blind.export(c) == result  # Legacy export cannot bypass refresh.
        other = export(c, 'B')
        assert [(x['batch_no'],x['batch_qty'])for x in other['rows']if x['item_code']=='P02']==[('0001',2)]
        assert c.execute(f"select sum(qty)from {b.PRIVATE}.export_batch_holds where item_code='P02'and batch_no='NEW'").fetchone()[0] == 1
        assert c.execute(f"select sum(qty)from {b.PRIVATE}.export_batch_holds where item_code='P01'and batch_no='NEW'").fetchone()[0] == 4
        assert c.execute(f"select available_qty from {b.PRIVATE}.stock('P01')where batch_no='NEW'").fetchone()[0] == 6
        assert export(c) == result
        print(f'PASS removed batch replaced, partial coverage kept, valid batch untouched despite earlier FEFO, expired excluded, shared holds and physical/scan evidence intact; export round-trip {export_ms}ms', flush=True)

        # A later item fails after earlier products were processed: all effects
        # roll back together and there is no partial/downloadable file.
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P04'")
        publish(c, 'c')
        before = extra_state(c)
        b.expect_error(lambda: export(c), 'PT409')
        assert extra_state(c) == before and state(c) == physical
        batch(c, 'P04', 'AVAILABLE', 30, 30); publish(c, 'd')
        assert next(x for x in export(c)['rows']if x['item_code']=='P04')['batch_no'] == 'AVAILABLE'
        print('PASS shortage aborts the entire file/holds/receipt transaction; a fresh verified report permits export', flush=True)

        # Independent branches contend for 3 pieces while each needs 2.
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0 where item_code='P05'")
        batch(c, 'P05', 'RACE', 3, 30); publish(c, 'e')
        barrier = threading.Barrier(2)
        def compete(branch):
            with b.connect() as cc:
                auth(cc); barrier.wait(timeout=10)
                try: export(cc, branch); return 'ok'
                except Exception as e: return e.sqlstate
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            raced = list(pool.map(compete, ['A', 'B']))
        assert sorted(raced) == ['PT409', 'ok'], raced
        assert c.execute(f"select sum(qty)from {b.PRIVATE}.export_batch_holds where item_code='P05'and batch_no='RACE'").fetchone()[0] == 2
        assert c.execute(f"select available_qty from {b.PRIVATE}.stock('P05')where batch_no='RACE'").fetchone()[0] == 1
        c.execute('set role authenticated')
        b.expect_error(lambda:c.execute(f'select *from {b.PRIVATE}.export_batch_holds'), '42501')
        c.execute('reset role')
        c.execute(f"update {b.SOURCE}.app_users set role='store_scanner'where user_id=%s", (b.USER_A,))
        b.expect_error(lambda:export(c), '42501')
        c.execute(f"update {b.SOURCE}.app_users set role='Store'where user_id=%s", (b.USER_A,))
        assert state(c) == physical
        print('PASS parallel exports cannot overallocate; shared allocator sees extra holds; private/scanner access denied; business evidence unchanged', flush=True)
    finally:
        if c.closed: c=b.connect()
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
        c.close()
        print('Disposable fixture removed.', flush=True)


if __name__ == '__main__': main()
