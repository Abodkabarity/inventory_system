"""Install/verify the Inventory reopening capability without reopening a branch.

--apply installs the additive migration and records its receipt. Ordinary checks
only read existing data and exercise rejected actions in rolled-back savepoints.
Full successful-write tests use isolated PGlite fixtures, never real branches.
"""
import argparse
import json
from uuid import uuid4

import psycopg
from psycopg.types.json import Jsonb
from scanner_permissions_live_check import ROOT, connect

VERSION = '20261208095515'
NAME = 'inventory_near_expiry_reopen_month'
MIGRATION = ROOT / f'supabase/migrations/{VERSION}_{NAME}.sql'


def fingerprints(c):
    return c.execute("""select n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,
        md5(p.prosrc) hash,p.prosecdef,p.proconfig
        from pg_proc p join pg_namespace n on n.oid=p.pronamespace
        where (n.nspname='branch_near_expiry_private' and p.proname<>'workspace'
          and p.proname not in ('inventory_reopen','workspace_before_inventory_reopen_20261208'))
        or (n.nspname='public' and p.proname='branch_near_expiry_workspace')
        order by 1,2,3""").fetchall()


def apply():
    with connect() as c:
        c.execute("set local lock_timeout='10s'")
        c.execute("set local statement_timeout='30s'")
        before = fingerprints(c)
        receipt = c.execute('select version from supabase_migrations.schema_migrations where version=%s', (VERSION,)).fetchone()
        if not receipt:
            original = c.execute("select prosrc from pg_proc where oid='branch_near_expiry_private.workspace(text,text,jsonb)'::regprocedure").fetchone()['prosrc']
            statement = MIGRATION.read_text(encoding='utf-8')
            c.execute(statement)
            assert c.execute("select prosrc from pg_proc where oid='branch_near_expiry_private.workspace_before_inventory_reopen_20261208(text,text,jsonb)'::regprocedure").fetchone()['prosrc'] == original
            c.execute('insert into supabase_migrations.schema_migrations(version,name,statements) values(%s,%s,%s)', (VERSION, NAME, [statement]))
        assert fingerprints(c) == before, 'An original guard/wrapper changed; roll back installation'
    print('PASS: additive Inventory reopening installed; original guards/public wrapper unchanged')


def verify():
    with connect() as c:
        c.execute("set local statement_timeout='30s'")
        c.execute("set local lock_timeout='10s'")
        identities = c.execute("""select user_id,role from public.app_users where is_active=true
            and (role='inventory' or (role='branch' and branch_name='SAMA')) order by role""").fetchall()
        actors = {r['role']: r['user_id'] for r in identities}
        assert 'inventory' in actors and 'branch' in actors
        month = c.execute("select date_trunc('month',now() at time zone 'Asia/Dubai')::date as period").fetchone()['period']
        before = c.execute('select * from branch_near_expiry_private.months order by branch_name,month').fetchall()
        count = c.execute("select count(*) n from branch_near_expiry_private.operations where action='inventory_reopen'").fetchone()['n']
        for function in ('inventory_reopen','workspace_before_inventory_reopen_20261208'):
            signature = f'branch_near_expiry_private.{function}(text,jsonb)' if function == 'inventory_reopen' else f'branch_near_expiry_private.{function}(text,text,jsonb)'
            for role in ('anon','authenticated'):
                assert not c.execute('select has_function_privilege(%s,%s,\'EXECUTE\') ok', (role,signature)).fetchone()['ok']

        def actor(uid):
            c.execute('reset role')
            c.execute("select set_config('request.jwt.claim.sub',%s,true),set_config('request.jwt.claim.role','authenticated',true),set_config('request.jwt.claims',%s,true)", (str(uid),json.dumps({'sub':str(uid),'role':'authenticated'})))
            c.execute('set local role authenticated')

        def rpc(action, payload):
            return c.execute('select public.branch_near_expiry_workspace(%s,%s,%s) result', ('SAMA',action,Jsonb(payload))).fetchone()['result']

        def denied(action, payload, expected):
            c.execute('savepoint rejected_action')
            try:
                rpc(action,payload)
            except psycopg.Error as error:
                c.execute('rollback to rejected_action')
                assert error.sqlstate == expected, (error.sqlstate,error.diag.message_primary)
            else:
                raise AssertionError('A test action unexpectedly succeeded; transaction must roll back')
            c.execute('release savepoint rejected_action')

        actor(actors['branch'])
        snap = rpc('load', {'month':str(month),'offset':0,'limit':1})
        assert snap['inventory_reopen_ready'] is True and snap['save_recovery_ready'] is True
        denied('inventory_reopen', {'month':str(month),'operation_id':str(uuid4()),'reason':'Diagnostic denial only'}, '42501')
        actor(actors['inventory'])
        snap = rpc('load', {'month':str(month),'offset':0,'limit':1})
        assert snap['inventory_reopen_ready'] is True
        denied('inventory_reopen', {'month':str(month),'operation_id':str(uuid4()),'reason':'Diagnostic denial only'}, 'PT409')
        c.execute('reset role')
        assert c.execute('select * from branch_near_expiry_private.months order by branch_name,month').fetchall() == before
        assert c.execute("select count(*) n from branch_near_expiry_private.operations where action='inventory_reopen'").fetchone()['n'] == count
        c.rollback()
    print('PASS: authenticated Inventory/branch load; branch cancellation denied; Inventory version guard; private helpers denied; no real month/receipt changed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    if args.apply:
        apply()
    verify()
