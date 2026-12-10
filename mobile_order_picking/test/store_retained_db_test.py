"""Store-only retained reductions; all writes are in fresh disposable schemas."""
import concurrent.futures
import threading
import uuid
import store_monitor_db_test as m
import batch_reservations_db_test as b
from category_handoff_db_test import auth, claim, CLIENT_A, CLIENT_B
from branch_completion_db_test import action

MIGRATION = next((b.ROOT / 'supabase/migrations').glob('*_store_correction_retained_batches.sql'))
CLIENT_C = str(uuid.uuid4())

def line(c, code, branch='A'):
    return c.execute(f'select to_jsonb(l) from {b.PRIVATE}.lines l where item_code=%s and branch=%s', (code, branch)).fetchone()[0]

def stock(c, code):
    return c.execute(f'select batch_no,available_qty from {b.PRIVATE}.stock(%s) order by batch_no', (code,)).fetchall()

def held(c, code):
    return c.execute(f'select coalesce(sum(qty),0) from {b.PRIVATE}.store_retained_allocations where item_code=%s', (code,)).fetchone()[0]

def prepare_item(c, code, qty, branch='A', user=None, client=None):
    user = user or b.USER_A
    client = client or CLIENT_A
    token = claim(c, branch=branch, user=user, client=client)['claim_id']
    kw = dict(branch=branch, user=user, client=client)
    if qty:
        result = action(c, token, 'scan_reserve', code, **kw)['line']
        result = action(c, token, 'confirm_pick', code, qty=qty, revision=result['revision'], **kw)['line']
    else:
        result = action(c, token, 'not_found', code, **kw)['line']
    return action(c, token, 'submit', code, revision=result['revision'], **kw)['line']

def main():
    c = b.connect()
    try:
        m.a.prepare(c)
        m.install(c, m.COMPLETION)
        b.fixture(c, 'RETAIN', (('B1', 2, 30), ('B2', 3, 60), ('B3', 15, 90)))
        b.fixture(c, 'ZERO', (('', 20, None),))
        b.fixture(c, 'RACE', (('R1', 3, 30),))
        c.execute(f'alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text')
        c.execute(f'alter table {b.SOURCE}.app_users add column user_name text')
        c.execute(f"update {b.SOURCE}.app_users set user_name='Store Reviewer'")
        m.install(c, m.EXPORT)
        m.install(c, m.MIGRATION)
        c.execute(f'''create table {b.PRIVATE}.ledger_publication(
          singleton boolean primary key,generation bigint,report_date date,source_hash text,row_count bigint,
          imported_at timestamptz,published_at timestamptz);
          insert into {b.PRIVATE}.ledger_publication values(true,1,(now() at time zone 'Asia/Dubai')::date,'hash',1,now(),clock_timestamp());''')
        auth(c)
        legacy_line = prepare_item(c, 'ZERO', 2)
        legacy_request = str(uuid.uuid4())
        legacy_response = m.correct(c, legacy_line, 0, outcome='not_found', returned=True, request=legacy_request)
        with c.transaction():
            m.install(c, MIGRATION)
        assert m.correct(c, legacy_line, 0, outcome='not_found', returned=True, request=legacy_request) == legacy_response
        assert held(c, 'ZERO') == 0
        original = prepare_item(c, 'RETAIN', 5)
        prepare_item(c, 'RACE', 0)
        before = stock(c, 'RETAIN')
        request = str(uuid.uuid4())
        reduced = m.correct(c, original, 2, returned=False, request=request)
        assert reduced['qty'] == 2 and reduced['retained_qty'] == 3
        assert stock(c, 'RETAIN') == before and held(c, 'RETAIN') == 3
        assert m.correct(c, original, 2, returned=False, request=request) == reduced
        assert held(c, 'RETAIN') == 3
        b.expect_error(lambda: m.correct(c, original, 1), 'PT409')
        other = prepare_item(c, 'RETAIN', 10, branch='B', user=b.USER_B, client=CLIENT_B)
        assert other['allocations'] == [{'batch_no': 'B3', 'qty': 10}]
        auth(c)
        restored = m.correct(c, line(c, 'RETAIN'), 5)
        assert restored['retained_qty'] == 0 and held(c, 'RETAIN') == 0
        assert restored['batches'] == [{'batch_no': 'B1', 'qty': 2}, {'batch_no': 'B2', 'qty': 3}]
        assert line(c, 'RETAIN')['prepared_by'] == original['prepared_by']
        zero = m.correct(c, line(c, 'RETAIN'), 0, outcome='not_found')
        assert zero['qty'] == 0 and zero['batches'] == [] and zero['retained_qty'] == 5
        assert held(c, 'RETAIN') == 5
        exported = c.execute(f"select {b.SOURCE}.store_pick_transfer_export('A',(now() at time zone 'Asia/Dubai')::date,'Medicine')").fetchone()[0]
        assert exported['rows'] == []
        audit = c.execute(f"select note,before_state,after_state from {b.PRIVATE}.events where line_id=%s and action='store_correct' order by id desc limit 1", (original['id'],)).fetchone()
        assert 'retained for this branch' in audit[0] and 'retained_batches' in audit[2]
        print('PASS reduction/zero retains FEFO budgets, own increase reuses them, duplicate receipts do not duplicate holds, zero is absent from export')

        # Midnight/clock alone does not release anything, nor does a same-cycle upload.
        c.execute(f'update {b.PRIVATE}.ledger_publication set generation=generation+1')
        assert held(c, 'RETAIN') == 5 and dict(stock(c, 'RETAIN'))['B1'] == 0
        c.execute(f"update {b.PRIVATE}.store_retained_allocations set held_cycle=held_cycle-1 where item_code='RETAIN'")
        publication = c.execute(f'select row_to_json(p) from {b.PRIVATE}.ledger_publication p').fetchone()[0]
        c.execute(f'delete from {b.PRIVATE}.ledger_publication')
        assert dict(stock(c, 'RETAIN'))['B1'] == 0
        c.execute(f'''insert into {b.PRIVATE}.ledger_publication values(true,2,(now() at time zone 'Asia/Dubai')::date,'hash',1,now(),clock_timestamp())''')
        assert dict(stock(c, 'RETAIN'))['B1'] == 2 and held(c, 'RETAIN') == 5
        prepare_item(c, 'RETAIN', 10, branch='C', user=b.USER_B, client=CLIENT_C)
        auth(c)
        b.expect_error(lambda: m.correct(c, line(c, 'RETAIN'), 5), 'PT409')
        assert line(c, 'RETAIN')['qty'] == 0 and held(c, 'RETAIN') == 5
        print('PASS later verified cycle retires only retained differences; old history survives and retired holds cannot be reclaimed twice')

        race_original = m.correct(c, line(c, 'RACE'), 2)
        m.correct(c, line(c, 'RACE'), 1, returned=True)
        assert held(c, 'RACE') == 1
        candidates = [prepare_item(c, 'RACE', 0, branch=br, user=b.USER_B, client=CLIENT_B if br == 'B' else CLIENT_C) for br in ['B', 'C']]
        gate = threading.Barrier(2)
        def compete(row):
            cc = b.connect()
            try:
                auth(cc, b.USER_B)
                gate.wait(timeout=10)
                try:
                    m.correct(cc, row, 1)
                    return 'ok'
                except Exception as e:
                    return e.sqlstate
            finally:
                cc.close()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(compete, candidates))
        assert sorted(results) == ['PT409', 'ok'], results
        assert sum(q for _, q in stock(c, 'RACE')) == 0
        print('PASS simultaneous Store corrections cannot consume another branch retained stock or allocate the same last unit')
        c.execute('set role authenticated')
        b.expect_error(lambda: c.execute(f'select * from {b.PRIVATE}.store_retained_allocations'), '42501')
        b.expect_error(lambda: c.execute(f'select {b.PRIVATE}.store_retained_cycle_active(current_date)'), '42501')
        c.execute('reset role')
        current = line(c, 'RACE')
        c.execute('set role anon')
        b.expect_error(lambda: m.correct(c, current, 0, outcome='not_found'), '42501')
        c.execute('reset role')
        print('PASS private hold data/helpers remain inaccessible to clients and anonymous correction is denied')
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
        c.close()

if __name__ == '__main__':
    main()
