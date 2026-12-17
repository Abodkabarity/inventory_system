"""Check STORE ledger rollover with the real upload RPC in rollback-only schemas."""
from datetime import timedelta
from uuid import uuid4

import batch_reservations_db_test as b
from ledger_api_publication_db_test import API, BASE, call

MIGRATIONS = b.ROOT / 'supabase/migrations'
RETENTION = MIGRATIONS / '20261217074509_keep_latest_verified_store_ledger.sql'


def check(c):
    def install(sql):
        c.execute(sql.replace('mobile_picking_private', b.PRIVATE).replace('public.', b.SOURCE + '.'))

    def load(path):
        return path.read_text(encoding='utf-8')

    c.execute(f'create schema {b.SOURCE}; create schema {b.PRIVATE}')
    install(load(MIGRATIONS / '20261126113625_stk_ledger_batch_apg.sql'))
    install(load(BASE).split('create function mobile_picking_private.queue_submitted_reservation')[0])
    install(load(MIGRATIONS / '20261127150213_mobile_pick_work_cycle_ledger.sql')
            .split('create function mobile_picking_private.require_cycle_ledger')[0])
    install(load(API))
    install(load(RETENTION))
    c.execute("select set_config('request.jwt.claim.role','service_role',true)")
    day = c.execute("select (now() at time zone 'Asia/Dubai')::date").fetchone()[0]
    row = dict(branch_name='STORE', item_code='00042', bar_code='012', bar_code2=None,
               item_name='Fixture', batch_no='00004', expiry_date='2030-01-01',
               category='Medicine', sub_category=None, qty='4.5', reserved='0',
               pending='-1', actual_qty='3.5')

    def request(date, digest):
        rev = call(c, p_action='snapshot', p_date=date)['revision']
        return dict(p_date=date, p_source_hash=digest * 64, p_request_id=str(uuid4()),
                    p_expected_revision=rev, p_rows=[row], p_expected_rows=1,
                    p_totals=['4.5', '0', '-1', '3.5'])

    def state():
        return c.execute(f"""select array_agg(report_date order by report_date),
            (select generation from {b.PRIVATE}.ledger_publication),
            (select count(*) from {b.PRIVATE}.reservation_signals)
            from {b.SOURCE}.stk_ledger_batch""").fetchone()

    def reject(params, code):
        with c.transaction(force_rollback=True):
            b.expect_error(lambda: call(c, **params), code)

    def upload(params):
        result = call(c, **params)
        # Emulate ON COMMIT DROP between calls while keeping the fixture rollback-only.
        c.execute('drop table pg_temp.batch_ledger_api_stage')
        return result

    yesterday = day - timedelta(days=1)
    old = request(yesterday, 'a')
    receipt = upload(old)
    today = request(day, 'b')
    reject({**today, 'p_totals': ['0'] * 4}, '22023')
    reject(request(day + timedelta(days=1), 'c'), '22023')
    assert state() == ([yesterday], 1, 1)
    with c.transaction(force_rollback=True):
        upload(today)
        assert state() == ([day], 2, 2)
    assert state() == ([yesterday], 1, 1)
    assert call(c, p_action='status', p_request_id=today['p_request_id'])['status'] == 'not_found'
    upload(today)
    assert call(c, **old) == receipt
    reject(request(yesterday, 'd'), 'PT409')
    assert upload(request(day, 'b'))['status'] == 'already_identical'
    assert state() == ([day], 2, 2)
    assert upload(request(day, 'c'))['status'] == 'published'
    assert state() == ([day], 3, 3)
    assert c.execute(f'select source_hash from {b.PRIVATE}.cycle_ledger()').fetchone() == ('c' * 64,)


if __name__ == '__main__':
    with b.connect() as connection, connection.transaction(force_rollback=True):
        check(connection)
    print('PASS rollover, rollback, totals, future/stale dates, replay, same-day refresh and signal counts')
