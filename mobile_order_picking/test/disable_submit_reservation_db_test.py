"""Submit stop regression: disposable schemas; never submit a real branch."""
import json
import time

import amend_pick_db_test as a
import batch_reservations_db_test as b
import offline_sessions_db_test as offline
import store_monitor_db_test as sm
from category_handoff_db_test import auth
from store_recovery_history_db_test import MIGRATION as HISTORY
from work_cycle_ledger_db_test import MIGRATION as CYCLE

MIGRATION = b.ROOT / 'supabase/migrations/20261207190458_disable_submit_time_batch_reservation.sql'


def snapshot(c):
    return (
        c.execute(f'select to_jsonb(l) from {b.PRIVATE}.lines l order by id').fetchall(),
        c.execute(f'select to_jsonb(a) from {b.PRIVATE}.allocations a order by to_jsonb(a)::text').fetchall(),
    )


def main():
    c = b.connect()
    try:
        a.prepare(c)
        for code in ('A1', 'A2', 'A3', 'A4', 'A5'):
            b.fixture(c, code, (('B1', 15, 30),))
        c.execute(f'alter table {b.SOURCE}.daily_order add column item_name text, add column supplier text, add column category text')
        c.execute(f'alter table {b.SOURCE}.app_users add column user_name text')
        for migration in (sm.COMPLETION, sm.EXPORT, sm.MIGRATION, CYCLE, HISTORY, offline.MIGRATION):
            sm.install(c, migration)
        sm.install(c, b.ROOT / 'supabase/migrations/20261207104831_mobile_offline_completion_fence.sql')
        c.execute(f'update {b.SOURCE}.stk_ledger_batch set imported_at=clock_timestamp()')
        auth(c)
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
        before = snapshot(c)
        assert len(before[1]) == 5

        sm.install(c, MIGRATION)
        sm.install(c, MIGRATION)  # Safe migration replay.
        assert snapshot(c) == before
        # A full-size branch remains cheap after removing only its Submit hook.
        c.execute(f"""insert into {b.SOURCE}.product_movement_history
          (branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications)
          select 'B',(now() at time zone 'Asia/Dubai')::date,'LARGE-'||n,'Test',
                 'daily_order',1,'Medicine' from generate_series(1,400) n""")
        c.execute(f"""insert into {b.SOURCE}.daily_order
          (branch,run_date,item_code,store_item_classifications,barcode)
          select 'B',(now() at time zone 'Asia/Dubai')::date,'LARGE-'||n,'Medicine','LARGE-'||n
          from generate_series(1,400) n""")
        c.execute("set statement_timeout='8s'")
        started = time.monotonic()
        c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='B'")
        elapsed = time.monotonic() - started
        assert snapshot(c) == before, 'Submit changed existing reservations or created new ones'
        assert c.execute(f"select status from {b.SOURCE}.order_submissions where branch_name='B'").fetchone()[0] == 'submitted'
        assert not c.execute("select 1 from pg_trigger where tgrelid=%s::regclass and tgname='zzzz_mobile_pick_submit_reserve'", (b.SOURCE+'.order_submissions',)).fetchone()
        print(json.dumps({'passed': True, 'submitted_products': 405, 'seconds': round(elapsed, 3),
                          'new_reservations': 0, 'existing_reservations_unchanged': True}))
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade; drop schema if exists {b.SOURCE} cascade')
        c.close()


if __name__ == '__main__':
    main()
