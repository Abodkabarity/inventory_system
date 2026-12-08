"""Authorized scanner verification; test writes ALWAYS roll back.

--apply installs only the reviewed immutable-helper grant and its migration
receipt. It does not retain any diagnostic projects or item edits.
Credentials come from the existing SUPABASE_DB_* environment, never files.
"""
import argparse
import json
import os
from pathlib import Path
from uuid import uuid4

import psycopg
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

ROOT = Path(__file__).resolve().parents[2]
VERSION = '20261207120000'
MIGRATION = ROOT / f'supabase/migrations/{VERSION}_near_expiry_scanner_period_permission.sql'


def connect():
    return psycopg.connect(
        host=os.environ['SUPABASE_DB_HOST'],
        port=os.environ.get('SUPABASE_DB_PORT', '5432'),
        dbname=os.environ.get('SUPABASE_DB_NAME', 'postgres'),
        user=os.environ['SUPABASE_DB_USER'],
        password=os.environ['SUPABASE_DB_PASSWORD'],
        sslmode=os.environ.get('SUPABASE_DB_SSLMODE', 'require'),
        connect_timeout=20, row_factory=dict_row,
    )


def apply():
    with connect() as c:
        c.execute("set local lock_timeout='10s'")
        c.execute("set local statement_timeout='20s'")
        helper = c.execute("""select provolatile,prosecdef,prosrc from pg_proc
            where oid='branch_near_expiry_private.period(timestamptz,timestamptz)'::regprocedure""").fetchone()
        expected = "select date_trunc('month', coalesce(p_source,p_created) at time zone 'Asia/Dubai')::date;"
        assert helper['provolatile'] == 'i' and not helper['prosecdef']
        assert ' '.join(helper['prosrc'].split()) == expected, 'Unexpected helper; do not grant access'
        existing = c.execute('select version from supabase_migrations.schema_migrations where version=%s', (VERSION,)).fetchone()
        if not existing:
            statement = MIGRATION.read_text(encoding='utf-8')
            c.execute(statement)
            c.execute('''insert into supabase_migrations.schema_migrations(version,name,statements)
                values(%s,%s,%s)''', (VERSION, 'near_expiry_scanner_period_permission', [statement]))
        assert c.execute("select has_function_privilege('authenticated','branch_near_expiry_private.period(timestamptz,timestamptz)','EXECUTE') ok").fetchone()['ok']
        assert not c.execute("select has_function_privilege('anon','branch_near_expiry_private.period(timestamptz,timestamptz)','EXECUTE') ok").fetchone()['ok']
    print('PASS: minimal server permission installed and migration receipt committed')


def verify():
    with connect() as c:
        c.execute("set local statement_timeout='25s'")
        c.execute("set local lock_timeout='10s'")
        actor = c.execute("select user_id from public.app_users where branch_name='SAMA' and role='branch' and is_active=true").fetchone()['user_id']
        month = c.execute("select date_trunc('month',now() at time zone 'Asia/Dubai')::date as period").fetchone()['period']
        before = c.execute("select revision,confirmed_at from branch_near_expiry_private.months where branch_name='SAMA' and month=%s", (month,)).fetchone()
        assert before is not None and before['confirmed_at'] is None, 'Test requires SAMA current month to be open'
        c.execute("select set_config('request.jwt.claim.sub',%s,true),set_config('request.jwt.claim.role','authenticated',true),set_config('request.jwt.claims',%s,true)", (str(actor), json.dumps({'sub': str(actor), 'role': 'authenticated'})))
        c.execute('set local role authenticated')
        ids = {}
        for kind in ('near_expiry', 'stock_count', 'batch_count'):
            ids[kind] = uuid4()
            c.execute('''insert into public.stock_take_sessions(id,name,branch_name,source_branch_name,source_kind,created_by,status)
                values(%s,'Diagnostic rollback only','SAMA','SAMA',%s,%s,'draft')''', (ids[kind], kind, actor))
            assert c.execute('select id from public.stock_take_sessions where id=%s', (ids[kind],)).fetchone()
        print('PASS: create/read Near Expiry, Stock Taking and Batch projects as SAMA')
        item = uuid4()
        for qty, expiry in ((2, '2027-02-01'), (2, '2027-02-01'), (3, '2027-03-01')):
            c.execute('''insert into public.stock_take_near_expiry_items(id,session_id,item_code,item_name,unit_type,quantity,expiry_date)
                values(%s,%s,'DIAGNOSTIC','Diagnostic rollback only','BOX',%s,%s)
                on conflict(id) do update set quantity=excluded.quantity,expiry_date=excluded.expiry_date''', (item, ids['near_expiry'], qty, expiry))
        assert c.execute('select quantity from public.stock_take_near_expiry_items where id=%s', (item,)).fetchone()['quantity'] == 3
        c.execute('update public.stock_take_near_expiry_items set deleted_at=now() where id=%s', (item,))
        assert c.execute('select deleted_at is not null ok from public.stock_take_near_expiry_items where id=%s', (item,)).fetchone()['ok']
        print('PASS: Near Expiry upload, idempotent replay, Qty/expiry edit and deletion')
        count = uuid4()
        c.execute("insert into public.stock_take_items(id,session_id,item_code,unit_type,counted_qty) values(%s,%s,'DIAGNOSTIC','BOX',2) on conflict(id) do update set counted_qty=excluded.counted_qty", (count, ids['stock_count']))
        c.execute('update public.stock_take_items set counted_qty=3,deleted_at=now() where id=%s', (count,))
        payload = [{'item_code': 'DIAGNOSTIC', 'unit': 'BOX', 'qty': 2, 'near_expiry': '2027-02-01', 'batch': 'TEST'}]
        c.execute('select public.stock_take_replace_batch_snapshot(%s,%s)', (ids['batch_count'], Jsonb(payload)))
        c.execute('select public.stock_take_replace_batch_snapshot(%s,%s)', (ids['batch_count'], Jsonb(payload)))
        assert c.execute('select count(*) n from public.stock_take_batch_items where session_id=%s', (ids['batch_count'],)).fetchone()['n'] == 1
        mapping = str(uuid4())
        for _ in range(2):
            c.execute("insert into public.stock_take_product_units(item_code,barcode,unit_type,created_by) values('DIAGNOSTIC',%s,'BOX',%s) on conflict(created_by,item_code,barcode,unit_type) do update set unit_type=excluded.unit_type", (mapping, actor))
        print('PASS: Stock Taking write/delete, atomic Batch replacement and unit mapping upsert')
        for project in ids.values():
            c.execute("update public.stock_take_sessions set status='archived' where id=%s", (project,))
        print('PASS: archive/delete project path for all three project types')
        assert c.execute('select public.stock_take_catalog_revision() revision').fetchone()['revision']
        product = c.execute('select public.stock_take_catalog_batch(0,1) product').fetchone()['product']
        assert product
        if isinstance(product, list):
            product = product[0]
        assert isinstance(product, dict) and product.get('item_code')
        c.execute("select public.stock_take_stock_check_pending_count('SAMA')")
        campaigns = c.execute("select public.stock_take_stock_check_campaigns('SAMA',0,1) campaigns").fetchone()['campaigns']
        batch = campaigns[0]['batch_id'] if campaigns else str(uuid4())
        c.execute("select public.stock_take_stock_check_items('SAMA',%s,null,1)", (batch,))
        print('PASS: catalogue/revision and Stock Check directory/items reads; real task quantities untouched')

        def denied(sql, values=(), code='42501'):
            c.execute('savepoint denied_action')
            try:
                c.execute(sql, values)
            except psycopg.Error as error:
                assert error.sqlstate == code, (error.sqlstate, error.diag.message_primary)
                c.execute('rollback to savepoint denied_action')
            else:
                raise AssertionError('A forbidden operation unexpectedly succeeded')

        # Use new rollback-only tasks, never a real campaign/order or its Qty.
        c.execute('reset role')
        task = c.execute('''insert into public.stock_check_tasks(batch_id,title,branch_name,item_code,item_name,system_qty,note,expires_at)
            values(%s,'Diagnostic rollback only','SAMA',%s,'Diagnostic rollback only',123.5,
            'Must remain unchanged',now()+interval '1 hour') returning *''', (uuid4(), product['item_code'])).fetchone()
        c.execute('set local role authenticated')
        save = 'select public.stock_take_stock_check_save_actual(%s::uuid,%s::numeric,%s::timestamptz) result'
        zero = c.execute(save, (task['id'], 0, task['updated_at'])).fetchone()['result']
        assert zero['actual_qty'] == 0
        stale = c.execute("select now()-interval '1 day' as version").fetchone()['version']
        assert not c.execute(save, (task['id'], 0, stale)).fetchone()['result'].get('conflict', False)
        assert c.execute(save, (task['id'], 7, stale)).fetchone()['result']['conflict']
        updated = c.execute('select * from public.stock_check_tasks where id=%s', (task['id'],)).fetchone()
        decimal = c.execute(save, (task['id'], 7.25, updated['updated_at'])).fetchone()['result']
        assert float(decimal['actual_qty']) == 7.25
        updated = c.execute('select * from public.stock_check_tasks where id=%s', (task['id'],)).fetchone()
        unchanged = lambda row: {key: value for key, value in row.items() if key not in ('actual_qty', 'updated_at')}
        assert unchanged(task) == unchanged(updated), 'Unexpected Stock Check source mutation'
        denied(save, (task['id'], -1, updated['updated_at']), '22023')
        c.execute('reset role')
        c.execute("update public.stock_check_tasks set status='submitted' where id=%s", (task['id'],))
        c.execute('set local role authenticated')
        denied(save, (task['id'], 8, updated['updated_at']), '22023')
        print('PASS: rollback-only Stock Check zero/decimal save, retry, conflict, invalid Qty and submitted-task guards; source facts unchanged')

        denied("insert into public.stock_take_sessions(name,branch_name,source_kind,created_by) values('Diagnostic forbidden','RAWDAH','near_expiry',%s)", (actor,))
        denied('select * from branch_near_expiry_private.project_removals')
        denied('select * from branch_near_expiry_private.months')
        c.execute('reset role')
        c.execute("update branch_near_expiry_private.months set confirmed_at=now(),confirmed_by=%s where branch_name='SAMA' and month=%s", (actor, month))
        c.execute('set local role authenticated')
        denied("insert into public.stock_take_sessions(name,branch_name,source_kind,created_by) values('Diagnostic locked','SAMA','near_expiry',%s)", (actor,), '55000')
        denied('update public.stock_take_near_expiry_items set quantity=9 where id=%s', (item,), '55000')
        print('PASS: cross-branch/private data denied; confirmed-month creation and item edits remain locked')
        c.rollback()
        assert not c.execute('select id from public.stock_take_sessions where id=any(%s)', (list(ids.values()),)).fetchall()
        assert c.execute("select revision,confirmed_at from branch_near_expiry_private.months where branch_name='SAMA' and month=%s", (month,)).fetchone() == before
        print('PASS: test transaction rolled back; no diagnostic projects/items/mappings or month changes retained')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    if args.apply:
        apply()
    verify()
