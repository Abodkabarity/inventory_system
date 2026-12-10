"""Integration checks in disposable, isolated database schemas (no business rows).

Uses the existing server-side SUPABASE_DB_* environment. Always drops only the
two generated test schemas. Source tables and production RPCs are never changed.
"""
import concurrent.futures
import json
import os
from pathlib import Path
import threading
import uuid
import psycopg

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = ROOT / 'supabase/migrations/20261126161408_mobile_picking_fefo_reservations.sql'
METADATA_MIGRATION = ROOT / 'supabase/migrations/20261126161901_mobile_picking_result_metadata.sql'
OUTCOMES_MIGRATION = ROOT / 'supabase/migrations/20261126163436_mobile_picking_completion_outcomes.sql'
SCAN_MIGRATION = ROOT / 'supabase/migrations/20261127092114_mobile_picking_scan_first_flow.sql'
SUFFIX = uuid.uuid4().hex[:12]
SOURCE = 'mobile_pick_test_' + SUFFIX
PRIVATE = 'mobile_pick_test_private_' + SUFFIX
USER_A, USER_B = str(uuid.uuid4()), str(uuid.uuid4())


def connect():
    return psycopg.connect(host=os.environ['SUPABASE_DB_HOST'],
        port=os.environ.get('SUPABASE_DB_PORT', '5432'),
        dbname=os.environ.get('SUPABASE_DB_NAME', 'postgres'),
        user=os.environ['SUPABASE_DB_USER'], password=os.environ['SUPABASE_DB_PASSWORD'],
        sslmode='require', autocommit=True, connect_timeout=15,
        keepalives=1, keepalives_idle=10, keepalives_interval=5,
        keepalives_count=3, tcp_user_timeout=30000,
        options='-c statement_timeout=20000 -c lock_timeout=5000')


def call(c, action, branch='A', item='TEST', picker='Picker A', user=USER_A,
         qty=None, revision=0, request=None, barcode=None, returned=False):
    c.execute("select set_config('request.jwt.claim.sub',%s,false)", (user,))
    c.execute("select set_config('request.jwt.claims',%s,false)", (json.dumps({'sub': user, 'role': 'authenticated'}),))
    return c.execute(f'''select {SOURCE}.mobile_pick_batch(%s,%s,
        (now() at time zone 'Asia/Dubai')::date,'Medicine',%s,%s,%s,%s,%s,%s,%s)''',
        (action, branch, picker, item, qty, revision, request or str(uuid.uuid4()), barcode, returned)).fetchone()[0]


def expect_error(fn, code):
    try:
        fn()
    except psycopg.Error as exc:
        assert exc.sqlstate == code, (exc.sqlstate, str(exc))
    else:
        raise AssertionError('Expected SQLSTATE ' + code)


def fixture(c, item='TEST', pools=(('0001', 5, 30), ('0002', 5, 60), ('0003', 20, 90))):
    for branch in ('A','B','C'):
        c.execute(f'''insert into {SOURCE}.product_movement_history
          (branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications)
          values(%s,(now() at time zone 'Asia/Dubai')::date,%s,'Test','daily_order',10,'01Medicine')''', (branch,item))
        c.execute(f'''insert into {SOURCE}.daily_order values
          (%s,(now() at time zone 'Asia/Dubai')::date,%s,'01Medicine',%s)''',(branch,item,item))
    for batch,qty,days in pools:
        c.execute(f'''insert into {SOURCE}.stk_ledger_batch values
          ('APG',68,'STORE',(now() at time zone 'Asia/Dubai')::date,%s,%s,
          case when %s::int is null then null else (now() at time zone 'Asia/Dubai')::date+%s::int end,
          %s,'hash',now())''',(item,batch,days,days,qty))


def prepare(c):
    c.execute(f'''create schema {SOURCE};
      create table {SOURCE}.app_users(user_id uuid primary key,is_active bool,role text);
      create table {SOURCE}.mobile_order_pick_sessions(id uuid primary key default gen_random_uuid(),
        branch text,movement_date date,picker_name text,category text,status text);
      create table {SOURCE}.mobile_order_pick_results(id uuid primary key default gen_random_uuid(),
        session_id uuid,branch text,movement_date date,category text,picker_name text,item_code text,
        item_name text,expected_qty numeric,picked_qty numeric,scanned_barcode text,is_matched bool,product_movement_id bigint,
        source_id text,item_barcode text);
      create table {SOURCE}.stk_ledger_batch(company text,report_branch_id int,branch_name text,report_date date,
        item_code text,batch_no text,expiry_date date,actual_qty numeric,source_file_sha256 text,imported_at timestamptz);
      create table {SOURCE}.product_movement_history(id bigint generated always as identity,
        branch text,movement_date date,item_code text,item_name text,movement_type text,qty numeric,store_item_classifications text,source_id text default 'source-test');
      create table {SOURCE}.daily_order(branch text,run_date date,item_code text,store_item_classifications text,barcode text);
      create table {SOURCE}.item_report(item_code text,all_barcode jsonb);
      grant usage on schema {SOURCE} to authenticated,anon;''')
    sql = MIGRATION.read_text().replace('mobile_picking_private', PRIVATE).replace('public.', SOURCE+'.')
    c.execute(sql)
    c.execute(METADATA_MIGRATION.read_text(encoding='utf-8').replace('public.', SOURCE+'.'))
    c.execute(OUTCOMES_MIGRATION.read_text(encoding='utf-8').replace('mobile_picking_private', PRIVATE).replace('public.', SOURCE+'.'))
    c.execute(SCAN_MIGRATION.read_text(encoding='utf-8').replace('mobile_picking_private', PRIVATE).replace('public.', SOURCE+'.'))
    c.execute(f"insert into {SOURCE}.app_users values (%s,true,'Store'),(%s,true,'Inventory')",(USER_A,USER_B))

def main():
    c=connect()
    try:
        prepare(c)
        fixture(c)
        # Run the API with the actual authenticated database role too.
        c.execute('set role authenticated')
        call(c,'view')
        expect_error(lambda:c.execute(f'select * from {PRIVATE}.lines'),'42501')
        expect_error(lambda:c.execute(f'insert into {SOURCE}.mobile_order_pick_results(item_code) values(\'BYPASS\')'),'42501')
        c.execute('reset role')
        a=call(c,'reserve',qty=10)
        assert [(x['batch_no'],x['qty']) for x in a['line']['allocations']]==[('0001',5),('0002',5)]
        assert [x['available_qty'] for x in a['stock']]==[0,0,20]
        print('PASS FEFO split, exact Qty, leading zeros, immediate remaining stock')
        expect_error(lambda:call(c,'reserve',picker='Picker B',user=USER_B,qty=10,revision=a['revision']),'PT409')
        expect_error(lambda:call(c,'release',revision=0,returned=True),'PT409')
        expect_error(lambda:call(c,'release',revision=a['revision']),'22023')
        print('PASS same-order ownership, stale version, explicit return protection')
        request=str(uuid.uuid4())
        b=call(c,'reserve',branch='B',qty=10,user=USER_B,picker='Picker B',request=request)
        assert b['line']['allocations']==[{'batch_no':'0003','qty':10}]
        assert call(c,'reserve',branch='B',qty=10,user=USER_B,picker='Picker B',request=request)==b
        print('PASS second branch receives remaining batches, idempotent retry')
        a=call(c,'resize',qty=7,revision=a['revision'])
        assert [x['qty'] for x in a['line']['allocations']]==[5,2]
        expect_error(lambda:call(c,'confirm',revision=a['revision'],barcode='WRONG'),'22023')
        a=call(c,'confirm',revision=a['revision'],barcode='TEST')
        a=call(c,'submit',revision=a['revision'])
        assert a['line']['status']=='submitted'
        assert call(c,'restore')['lines'][0]['status']=='submitted'
        call(c,'submit',revision=a['revision'])
        assert c.execute(f'select count(*) from {SOURCE}.mobile_order_pick_results').fetchone()[0]==1
        assert c.execute(f'select source_id,item_barcode from {SOURCE}.mobile_order_pick_results').fetchone()==('source-test','TEST')
        expect_error(lambda:call(c,'release',revision=a['revision'],returned=True),'PT409')
        print('PASS trim keeps physical batches, barcode, restart, upload deduplication, no early stock release')
        c.execute(f"update {SOURCE}.stk_ledger_batch set source_file_sha256='newhash',imported_at=clock_timestamp()")
        view=call(c,'view')
        assert view['stock'][0]['available_qty']==0 and view['stock'][1]['available_qty']==3
        print('PASS outstanding reservations survive a full ledger refresh')
        expect_error(lambda:c.execute(f'select {SOURCE}.mobile_pick_reconcile(%s,%s,%s,%s)',
            (a['line']['id'],a['revision'],'Verified transfer T-1','newhash')),'42501')
        call(c,'view',user=USER_B)
        c.execute(f'select {SOURCE}.mobile_pick_reconcile(%s,%s,%s,%s)',(a['line']['id'],a['revision'],'Verified transfer T-1','newhash'))
        assert call(c,'view')['stock'][0]['available_qty']==5
        print('PASS explicit verified transfer reconciliation')
        fixture(c,'BLANK',((None,4,None),('0004',20,30),('EXPIRED',100,-1)))
        blank=call(c,'reserve',item='BLANK',qty=10)
        assert blank['line']['allocations']==[{'batch_no':'0004','qty':10}]
        blank=call(c,'reserve',branch='B',item='BLANK',qty=10)
        blank=call(c,'reserve',branch='C',item='BLANK',qty=10)
        assert blank['line']['allocations']==[{'batch_no':'','qty':4}]
        print('PASS expired exclusion, unknown expiry last, blank batch retained, partial shortage')
        fixture(c,'NEG',(('N',20,30),('N',-15,30),('ZERO',0,10)))
        neg=call(c,'reserve',item='NEG',qty=10)
        assert neg['line']['qty']==5
        print('PASS duplicate rows netted with negative/zero Actual Qty')
        neg=call(c,'release',item='NEG',revision=neg['revision'],returned=True)
        neg=call(c,'reserve',item='NEG',qty=5,revision=neg['revision'])
        c.execute(f'insert into {SOURCE}.item_report values(%s,%s::jsonb)',('NEG','["0000123.0","ABC-123"]'))
        neg=call(c,'confirm',item='NEG',revision=neg['revision'],barcode='0000123')
        assert neg['line']['status']=='confirmed'
        print('PASS released line can be reserved again; JSON barcode normalization preserves zeros')
        fixture(c,'MISSING',())
        missing_request=str(uuid.uuid4())
        missing=call(c,'not_found',item='MISSING',request=missing_request)
        assert missing['line']['not_found'] is True and missing['line']['qty']==0
        assert missing['line']['allocations']==[] and missing['line']['handled_at'] is not None
        assert call(c,'not_found',item='MISSING',request=missing_request)==missing
        expect_error(lambda:call(c,'not_found',item='MISSING',user=USER_B,picker='Other',revision=missing['revision']),'PT409')
        completed_at=missing['line']['handled_at']
        missing=call(c,'submit',item='MISSING',revision=missing['revision'])
        assert missing['line']['not_found'] and missing['line']['status']=='reconciled'
        assert missing['line']['handled_at']==completed_at
        assert c.execute(f"select picked_qty,is_matched,not_found,scanned_barcode from {SOURCE}.mobile_order_pick_results where item_code='MISSING'").fetchone()==(0,False,True,None)
        assert any(x['item_code']=='MISSING' and x['not_found'] for x in call(c,'restore')['lines'])
        expect_error(lambda:call(c,'reserve',item='MISSING',qty=1,revision=missing['revision']),'PT409')
        print('PASS no-stock/not-found: zero Qty, no barcode, durable outcome/order, upload, no Transfer or repicking')
        fixture(c,'RETURNED',(('POOL',20,30),))
        physical=call(c,'reserve',item='RETURNED',qty=10)
        expect_error(lambda:call(c,'not_found',item='RETURNED',revision=physical['revision']),'22023')
        expect_error(lambda:call(c,'not_found',item='RETURNED',revision=physical['revision'],returned=None),'22023')
        physical=call(c,'confirm',item='RETURNED',revision=physical['revision'],barcode='RETURNED')
        earlier=physical['line']['handled_at']
        physical=call(c,'not_found',item='RETURNED',revision=physical['revision'],returned=True)
        assert physical['line']['allocations']==[] and physical['stock'][0]['available_qty']==20
        assert physical['line']['handled_at']>earlier
        physical=call(c,'release',item='RETURNED',revision=physical['revision'],returned=True)
        physical=call(c,'reserve',item='RETURNED',revision=physical['revision'],qty=10)
        assert physical['line']['not_found'] is False and physical['line']['handled_at'] is None
        expect_error(lambda:call(c,'not_found',item='NO_ORDER'),'PT409')
        print('PASS not-found releases only explicitly returned stock; resuming clears completion flag; invalid item rejected')
        fixture(c,'FAST',(('FIRST',5,30),('NEXT',20,60)))
        expect_error(lambda:call(c,'scan_reserve',item='FAST',barcode='WRONG'),'22023')
        assert not c.execute(f"select exists(select 1 from {PRIVATE}.lines where item_code='FAST')").fetchone()[0]
        scan_request=str(uuid.uuid4())
        fast=call(c,'scan_reserve',item='FAST',barcode='FAST',request=scan_request)
        assert fast['line']['qty']==10 and [x['qty'] for x in fast['line']['allocations']]==[5,5]
        assert call(c,'scan_reserve',item='FAST',barcode='FAST',request=scan_request)==fast
        resumed=call(c,'scan_reserve',item='FAST',barcode='FAST')
        assert resumed['line']['revision']==fast['line']['revision']
        expect_error(lambda:call(c,'confirm_pick',item='FAST',qty=7,revision=fast['revision'],barcode='WRONG'),'22023')
        assert call(c,'view',item='FAST')['line']['qty']==10
        confirm_request=str(uuid.uuid4())
        done=call(c,'confirm_pick',item='FAST',qty=7,revision=fast['revision'],barcode='FAST',request=confirm_request)
        assert done['line']['qty']==7 and done['line']['status']=='confirmed'
        assert [x['qty'] for x in done['line']['allocations']]==[5,2]
        assert call(c,'confirm_pick',item='FAST',qty=7,revision=fast['revision'],barcode='FAST',request=confirm_request)==done
        print('PASS scan-first: wrong barcode reserves nothing; single-call FEFO, resume/idempotency, atomic trim/confirm')
        fixture(c,'UNREADABLE',(('B',20,30),))
        held=call(c,'scan_reserve',item='UNREADABLE',barcode='UNREADABLE')
        expect_error(lambda:call(c,'barcode_unreadable',item='UNREADABLE',revision=held['revision']),'22023')
        unreadable=call(c,'barcode_unreadable',item='UNREADABLE',revision=held['revision'],returned=True)
        assert unreadable['line']['barcode_unreadable'] and not unreadable['line']['not_found']
        assert unreadable['line']['qty']==0 and unreadable['line']['allocations']==[]
        assert unreadable['stock'][0]['available_qty']==20
        handled=unreadable['line']['handled_at']
        unreadable=call(c,'submit',item='UNREADABLE',revision=unreadable['revision'])
        assert unreadable['line']['status']=='reconciled' and unreadable['line']['handled_at']==handled
        assert c.execute(f"select picked_qty,is_matched,not_found,barcode_unreadable from {SOURCE}.mobile_order_pick_results where item_code='UNREADABLE'").fetchone()==(0,False,False,True)
        fixture(c,'RETRY',(('B',20,30),))
        retry=call(c,'barcode_unreadable',item='RETRY')
        retry=call(c,'scan_reserve',item='RETRY',barcode='RETRY')
        assert retry['line']['status']=='reserved' and not retry['line']['barcode_unreadable'] and retry['line']['handled_at'] is None
        print('PASS unreadable: separate durable zero outcome, explicit return only, upload, successful re-scan before upload')
        fixture(c,'RACE',(('ONLY',15,30),))
        gate=threading.Barrier(2)
        def race(branch):
            with connect() as other:
                gate.wait()
                return call(other,'scan_reserve',branch=branch,item='RACE',barcode='RACE')
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            results=list(pool.map(race,('A','B')))
        assert sorted(x['line']['qty'] for x in results)==[5,10]
        assert sum(x['line']['qty'] for x in results)==15
        print('PASS true simultaneous connections cannot over-reserve (10 + 5 from 15)')
        fixture(c,'SAME',(('ONLY',20,30),))
        gate=threading.Barrier(2)
        def same(picker):
            with connect() as other:
                gate.wait()
                try:return call(other,'reserve',item='SAME',picker=picker,qty=10)
                except psycopg.Error as exc:return exc.sqlstate
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            results=list(pool.map(same,('One','Two')))
        assert len([x for x in results if x=='PT409'])==1
        print('PASS simultaneous same-order claim has exactly one winner')
        c.execute(f"update {SOURCE}.app_users set is_active=false where user_id=%s",(USER_A,))
        expect_error(lambda:call(c,'view'),'42501')
        c.execute(f"update {SOURCE}.app_users set is_active=true,role='zone' where user_id=%s",(USER_A,))
        expect_error(lambda:call(c,'restore'),'42501')
        assert not c.execute("select has_function_privilege('anon',%s,'EXECUTE')",(f'{SOURCE}.mobile_pick_batch(text,text,date,text,text,text,numeric,bigint,uuid,text,boolean)',)).fetchone()[0]
        assert not c.execute("select has_table_privilege('authenticated',%s,'INSERT')",(SOURCE+'.mobile_order_pick_results',)).fetchone()[0]
        print('PASS active role checks, anon denial, direct-write bypass blocked')
        print('ALL DATABASE CHECKS PASSED')
    finally:
        # Identifiers consist only of a literal prefix and generated hex digits.
        assert SOURCE=='mobile_pick_test_'+SUFFIX and PRIVATE=='mobile_pick_test_private_'+SUFFIX
        assert len(SUFFIX)==12 and all(ch in '0123456789abcdef' for ch in SUFFIX)
        c.execute(f'drop schema if exists {PRIVATE} cascade')
        c.execute(f'drop schema if exists {SOURCE} cascade')
        c.close()


if __name__=='__main__':
    main()
