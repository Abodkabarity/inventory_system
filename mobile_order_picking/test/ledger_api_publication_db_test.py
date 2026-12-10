"""Atomic API publication in isolated disposable schemas; no production report."""
import json,time,uuid
from datetime import datetime
from decimal import Decimal
import batch_reservations_db_test as b
API=b.ROOT/'supabase/migrations/20261210043949_stk_ledger_batch_api_publication.sql'
BASE=b.ROOT/'supabase/migrations/20261209110255_mobile_picking_background_activation.sql'


def call(c,**kw):
    return c.execute(f'''select {b.SOURCE}.publish_stk_ledger_batch(p_action=>%s,p_request_id=>%s,p_date=>%s,p_source_hash=>%s,p_rows=>%s::jsonb,p_expected_rows=>%s,p_totals=>%s::jsonb,p_expected_revision=>%s)''',
        (kw.get('p_action','publish'),kw.get('p_request_id'),kw.get('p_date'),kw.get('p_source_hash'),json.dumps(kw.get('p_rows',[])),kw.get('p_expected_rows'),json.dumps(kw.get('p_totals')),kw.get('p_expected_revision'))).fetchone()[0]


def main():
    c=b.connect()
    try:
        c.execute(f'create schema {b.SOURCE};create schema {b.PRIVATE};grant usage on schema {b.SOURCE} to service_role,authenticated,anon')
        def install(sql):c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
        install((b.ROOT/'supabase/migrations/20261126113625_stk_ledger_batch_apg.sql').read_text(encoding='utf-8'))
        base=BASE.read_text(encoding='utf-8');install(base[:base.index('create function mobile_picking_private.queue_submitted_reservation')])
        install(API.read_text(encoding='utf-8'))
        c.execute("select set_config('request.jwt.claim.role','service_role',false),set_config('request.jwt.claims','{\"role\":\"service_role\"}',false)")
        day=c.execute("select (now() at time zone 'Asia/Dubai')::date").fetchone()[0]
        rows=[dict(branch_name='STORE',item_code=f'{i:05}',bar_code='000123',bar_code2=None,item_name='Fixture',batch_no='00001' if i%2 else None,expiry_date='2030-12-31',category='Medicine',sub_category=None,qty='1.25',reserved='0',pending='-0.25',actual_qty='1') for i in range(4505)]
        rows[1]=dict(rows[0])
        p=dict(p_request_id=str(uuid.uuid4()),p_date=str(day),p_source_hash='a'*64,p_rows=rows,p_expected_rows=len(rows),p_totals=[str(Decimal(len(rows))*Decimal('1.25')),'0',str(Decimal(len(rows))*Decimal('-.25')),str(len(rows))],p_expected_revision=call(c,p_action='snapshot',p_date=str(day))['revision'])
        started=time.monotonic();result=call(c,**p);elapsed=time.monotonic()-started
        assert result['committed'] and result['rows']==4505
        footprint=c.execute(f'select md5(jsonb_agg(to_jsonb(s) order by source_row_no)::text) from {b.SOURCE}.stk_ledger_batch s').fetchone()[0]
        assert c.execute(f"select count(*) from {b.SOURCE}.stk_ledger_batch where item_code='00000' and batch_no is null").fetchone()[0]==2
        assert call(c,**p)==result
        assert call(c,p_action='status',p_request_id=p['p_request_id'])==result
        b.expect_error(lambda:call(c,**{**p,'p_source_hash':'b'*64}),'PT409')
        assert c.execute(f'select md5(jsonb_agg(to_jsonb(s) order by source_row_no)::text) from {b.SOURCE}.stk_ledger_batch s').fetchone()[0]==footprint
        print('PASS 4505 rows across 4000-row staging, duplicates/blank/leading-zero codes, exact commit receipt and frozen replay; seconds',round(elapsed,3))
        fresh={**p,'p_request_id':str(uuid.uuid4()),'p_source_hash':'b'*64,'p_expected_revision':call(c,p_action='snapshot',p_date=str(day))['revision']}
        call(c,**fresh)
        b.expect_error(lambda:call(c,**{**p,'p_request_id':str(uuid.uuid4())}),'PT409')
        assert call(c,**p)==result # An old receipt never republishes an older source.
        current=call(c,p_action='snapshot',p_date=str(day))['revision']
        bad={**fresh,'p_request_id':str(uuid.uuid4()),'p_source_hash':'c'*64,'p_expected_revision':current,'p_totals':['0','0','0','0']}
        b.expect_error(lambda:call(c,**bad),'22023')
        assert call(c,p_action='snapshot',p_date=str(day))['revision']==current
        original=c.execute("select pg_get_functiondef(oid) from pg_proc where pronamespace=%s::regnamespace and proname='publish_reservation_ledger'",(b.PRIVATE,)).fetchone()[0]
        c.execute(f"create or replace function {b.PRIVATE}.publish_reservation_ledger(p_date date,p_hash text,p_rows bigint) returns void language plpgsql set search_path='' as $$begin raise exception 'Injected publication failure';end$$")
        b.expect_error(lambda:call(c,**{**bad,'p_totals':p['p_totals']}),'P0001')
        assert call(c,p_action='snapshot',p_date=str(day))['revision']==current
        assert call(c,p_action='status',p_request_id=bad['p_request_id'])['status']=='not_found'
        c.execute(original)
        print('PASS source revision fence, later report preserved by old receipt replay, invalid totals and marker-failure atomic rollback')
        for role in ('anon','authenticated'):
            c.execute('set role '+role)
            b.expect_error(lambda:call(c,p_action='snapshot',p_date=str(day)),'42501')
            c.execute('reset role')
        c.execute('set role service_role')
        assert call(c,p_action='snapshot',p_date=str(day))['revision']==current
        b.expect_error(lambda:c.execute(f'select * from {b.PRIVATE}.ledger_api_receipts'),'42501')
        c.execute('reset role')
        print('PASS service-only RPC; no direct private receipt/client access; all fixtures removed')
    finally:
        c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade');c.close()


if __name__=='__main__':main()
