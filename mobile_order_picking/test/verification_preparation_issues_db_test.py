"""Missing/unreadable review gates in generated schemas, never real orders."""
import json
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
from category_handoff_db_test import auth, claim
from psycopg.types.json import Jsonb

MIGRATION = b.ROOT / 'supabase/migrations/20261214061203_verification_preparation_issues_review.sql'
OUT = b.ROOT / 'outputs/verification_issues_review_20261214'


def allocation_hash(c):
    return c.execute(f"select md5(coalesce(jsonb_agg(to_jsonb(a)order by a.line_id,a.batch_no)::text,'')) from {b.PRIVATE}.allocations a").fetchone()[0]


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
            for p in [retained.MIGRATION, updates.MIGRATION, parallel.MIGRATION, ceiling.MIGRATION]:
                sm.install(c, p)
        c.execute(f'alter table {b.SOURCE}.app_users add column branch_name text,add column zone text')
        sql = scanner.MIGRATION.read_text(encoding='utf-8').split('create function public.store_scanner_request_guard()')[0]
        with c.transaction():
            c.execute(sql.replace('mobile_picking_private', b.PRIVATE).replace('public.', b.SOURCE + '.'))
        auth(c)
        c.execute(f"update {b.SOURCE}.order_submissions set status='pending' where branch_name='B'")
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
        bg.marker(c)
        bg.drain(c)
        t = claim(c)['claim_id']
        offline.offline(c, t)
        rows = [updates.row(updates.line(c, 'P01'), 0, 'not_found'),
                updates.row(updates.line(c, 'P02'), 0, 'barcode_unreadable')]
        rows += [updates.row(updates.line(c, f'P{i:02d}'), 2) for i in range(3, 6)]
        assert offline.offline(c, t, 'sync', rows, str(uuid.uuid4()))['completed']
        auth(c, b.USER_B)
        v = blind.verify(c)
        counts = [{'item_code': f'P{i:02d}', 'qty': 2, 'barcode': f'P{i:02d}'} for i in range(3, 6)]
        request = str(uuid.uuid4())
        receipt = blind.verify(c, 'finish', v, counts, request)
        assert blind.review(c)['review'] == 'matched'
        assert len(blind.export(c)['rows']) == 3  # Demonstrate the pre-fix bypass only in this fixture.
        tables = ['lines', 'allocations', 'verifications', 'verification_operations', 'store_retained_allocations']
        before = {t: c.execute(f"select md5(coalesce(jsonb_agg(to_jsonb(x)order by to_jsonb(x))::text,'')) from {b.PRIVATE}.{t} x").fetchone()[0] for t in tables}
        wrapper = c.execute('select pg_get_functiondef(%s::regprocedure)', (f'{b.SOURCE}.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)',)).fetchone()[0]
        with c.transaction():
            sm.install(c, MIGRATION)
        after = {t: c.execute(f"select md5(coalesce(jsonb_agg(to_jsonb(x)order by to_jsonb(x))::text,'')) from {b.PRIVATE}.{t} x").fetchone()[0] for t in tables}
        assert before == after
        assert c.execute('select pg_get_functiondef(%s::regprocedure)', (f'{b.SOURCE}.mobile_verify(text,text,date,text,text,uuid,uuid,bigint,uuid,jsonb)',)).fetchone()[0] == wrapper
        allocated = allocation_hash(c)
        assert blind.verify(c, 'finish', v, counts, request) == receipt
        assert blind.review(c)['review'] == 'pending'
        assert not sm.section(c)['verification']['export_allowed']
        b.expect_error(lambda: blind.export(c), 'PT409')
        detail = blind.review(c)
        flags = {x['item_code']: x for x in detail['items']}
        assert flags['P01']['not_found'] and flags['P02']['barcode_unreadable']
        assert allocation_hash(c) == allocated
        approve = str(uuid.uuid4())
        assert blind.review(c, 'approve', detail, approve)['received']
        assert blind.review(c, 'approve', detail, approve)['received']
        assert sm.section(c)['verification']['export_allowed']
        assert len(blind.export(c)['rows']) == 3
        assert allocation_hash(c) == allocated
        print('PASS legacy zero/zero flags remain reviewable and block export without rewriting history; explicit approval/replay unlocks only positive rows', flush=True)

        # A source correction invalidates approval; new finishes still require
        # explicit review even when every independently counted Qty matches.
        sm.correct(c, updates.line(c, 'P03'), 3)
        b.expect_error(lambda: blind.export(c), 'PT409')
        v = blind.verify(c)
        counts[0]['qty'] = 3
        request = str(uuid.uuid4())
        receipt = blind.verify(c, 'finish', v, counts, request)
        assert blind.verify(c, 'finish', v, counts, request) == receipt
        assert blind.review(c)['review'] == 'pending'
        b.expect_error(lambda: blind.export(c), 'PT409')
        print('PASS new matching finish with missing/unreadable flags requires Store review; correction invalidates earlier approval', flush=True)

        # Clearing the flags by a legitimate Store correction restores the
        # existing automatic-match path, without broadening scanner authority.
        for code in ['P01', 'P02']:
            sm.correct(c, updates.line(c, code), 1)
        v = blind.verify(c)
        bad = [{'item_code': 'P01', 'qty': 11, 'barcode': 'P01'}]
        b.expect_error(lambda: blind.verify(c, 'finish', v, bad, str(uuid.uuid4())), 'PT422')
        counts += [{'item_code': code, 'qty': 1, 'barcode': code} for code in ['P01', 'P02']]
        allocated = allocation_hash(c)
        blind.verify(c, 'finish', v, counts, str(uuid.uuid4()))
        assert blind.review(c)['review'] == 'matched'
        assert len(blind.export(c)['rows']) == 5
        assert allocation_hash(c) == allocated
        c.execute('set role authenticated')
        b.expect_error(lambda: c.execute(f"select {b.PRIVATE}.verification_has_preparation_issues('[]')"), '42501')
        c.execute('reset role')
        started = time.perf_counter()
        many = [{'item_code': str(i), 'not_found': False, 'barcode_unreadable': False} for i in range(4000)]
        many[-1]['not_found'] = True
        assert c.execute(f'select {b.PRIVATE}.verification_has_preparation_issues(%s)', (Jsonb(many),)).fetchone()[0]
        print(f'PASS cleared flags restore matching export; cap/private ACL/unchanged allocations; 4000-row flag check incl network {(time.perf_counter()-started)*1000:.0f}ms', flush=True)
    finally:
        if c.closed:
            c = b.connect()
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
        c.close()
        print('Disposable fixture removed.', flush=True)


if __name__ == '__main__':
    main()
