"""Exercise the export RPC and offline uploads in rollback-only test schemas."""
import psycopg
import batch_reservations_db_test as db
import export_batch_refresh_db_test as batches
import export_priority_db_test as priority
import export_priority_overbooked_db_test as overbooked
import export_positive_expiry_db_test as expiry
import mobile_retained_updates_db_test as updates
from category_handoff_db_test import claim
from store_monitor_db_test import install

MIGRATIONS = db.ROOT / 'supabase/migrations'
FIX = MIGRATIONS / '20261217084006_export_reclaim_not_found_on_shortage.sql'


def held(c):
    return c.execute(f"""select coalesce(sum(qty),0) from {db.PRIVATE}.store_retained_allocations
                         where item_code='P01'""").fetchone()[0]


def stock(c, code, qty):
    c.execute(f"""update {db.SOURCE}.stk_ledger_batch
                    set actual_qty=case when batch_no='0001' then %s else 0 end
                    where item_code=%s""", (qty, code))


def expect_shortage(c, code):
    try:
        with c.transaction():
            batches.export(c)
    except psycopg.Error as error:
        assert error.sqlstate == 'PT409' and code in str(error), str(error)
    else:
        raise AssertionError(f'Expected a shortage for {code}')


def run(c):
    priority.prepare_fixture(c)
    for path in (priority.MIGRATION, overbooked.MIGRATION, expiry.MIGRATION,
                 MIGRATIONS / '20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql',
                 MIGRATIONS / '20261215070409_shared_preparation_batch_capacity.sql',
                 MIGRATIONS / '20261215073021_shared_preparation_claim_lifecycle_fix.sql',
                 MIGRATIONS / '20261215082925_store_shared_preparation_correction.sql',
                 MIGRATIONS / '20261215094539_whole_box_batch_allocations.sql'):
        install(c, path)
    with c.transaction(force_rollback=True):
        install(c, FIX)
        stock(c, 'P01', 2)
        batches.publish(c, 'c')
        assert priority.donor(c, 'P01')['status'] == 'reserved'
        assert len(batches.export(c)['rows']) == 5
        print('PASS untouched reservations do not block approved exports', flush=True)
    token = claim(c, branch='B')['claim_id']
    batches.downloaded(c, token, 'B')
    rows = [updates.row(priority.donor(c, code), qty, reason) for code, qty, reason in [
        ('P01', 0, 'not_found'), ('P02', 0, 'barcode_unreadable'),
        ('P03', 1, 'prepared'), ('P04', 1, 'prepared'), ('P05', 1, 'prepared')]]
    assert batches.downloaded(c, token, 'B', 'sync', rows)['completed']
    stock(c, 'P01', 2)
    batches.publish(c, 'b')
    assert held(c) == 1
    expect_shortage(c, 'P01')
    install(c, FIX)
    for code in ('P02', 'P03'):
        with c.transaction(force_rollback=True):
            stock(c, code, 2)
            batches.publish(c, 'c')
            expect_shortage(c, code)
            assert held(c) == 1
    print('PASS unreadable and positive preparation protected, later failure rolls back release', flush=True)
    with c.transaction(force_rollback=True):
        batches.batch(c, 'P01', 'ALT', 1, 45)
        batches.publish(c, 'd')
        assert len(batches.export(c)['rows']) == 6
        assert held(c) == 1
    with c.transaction(force_rollback=True):
        stock(c, 'P01', 1.9)
        batches.publish(c, 'e')
        expect_shortage(c, 'P01')
        assert held(c) == 1
    with c.transaction(force_rollback=True):
        c.execute(f"update {db.PRIVATE}.category_claims set active=true,offline_pinned=true where branch='B'")
        expect_shortage(c, 'P01')
        assert held(c) == 1
    print('PASS alternative batch first, genuine shortage and offline protection', flush=True)
    for phase, counts in [('working', '[]'), ('completed', '[{"item_code":"P01","qty":1}]')]:
        with c.transaction(force_rollback=True):
            c.execute(f"""insert into {db.PRIVATE}.verifications(branch,movement_date,category,phase,counts)
                values('B',(now() at time zone 'Asia/Dubai')::date,'Medicine',%s,%s::jsonb)
                on conflict(branch,movement_date,category) do update
                set phase=excluded.phase, counts=excluded.counts""", (phase, counts))
            expect_shortage(c, 'P01')
            assert held(c) == 1
    with c.transaction(force_rollback=True):
        c.execute(f"update {db.PRIVATE}.lines set store_corrected_at=now() where branch='B' and item_code='P01'")
        expect_shortage(c, 'P01')
    with c.transaction(force_rollback=True):
        c.execute(f"update {db.PRIVATE}.store_retained_allocations set qty=4 where item_code='P01'")
        stock(c, 'P01', 2.5)
        batches.publish(c, 'f')
        assert batches.export(c)['rows'][0]['batch_qty'] == 2
        assert held(c) == 0
    print('PASS working scanner, scanned discrepancy, Store adjustment and negative available balance', flush=True)
    with c.transaction(force_rollback=True):
        c.execute(f"update {db.PRIVATE}.store_retained_allocations set qty=3 where item_code='P01'")
        stock(c, 'P01', 4)
        batches.publish(c, 'f')
        batches.export(c)
        assert held(c) == 2
    physical = priority.receiver(c)
    result = batches.export(c)
    assert held(c) == 0 and len(result['rows']) == 5
    assert priority.receiver(c) == physical
    assert priority.donor(c, 'P01')['not_found']
    before = batches.extra_state(c)
    assert batches.export(c) == result and batches.extra_state(c) == before
    assert c.execute(f"select count(*) from {db.PRIVATE}.events where action='export_not_found_release'").fetchone()[0] == 1
    print('PASS minimal release, both lines preserved, repeat export, single audit event', flush=True)


if __name__ == '__main__':
    with db.connect() as connection, connection.transaction(force_rollback=True):
        run(connection)
