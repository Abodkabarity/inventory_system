"""Exact ERP batch identifiers. All fixture changes are rolled back."""
import uuid
from psycopg.types.json import Jsonb
import batch_reservations_db_test as db
MIGRATION=db.ROOT/'supabase/migrations/20261217114000_exact_erp_export_batch_text.sql'
with db.connect() as c,c.transaction(force_rollback=True):
    text=MIGRATION.read_text(encoding='utf-8')
    c.execute(text)
    schema='exact_batch_'+uuid.uuid4().hex[:12]
    c.execute(f'create schema {schema}')
    c.execute(f"""create table {schema}.stk_ledger_batch(company text,report_branch_id int,
      branch_name text,report_date date,item_code text,batch_no text,expiry_date date,actual_qty numeric);
      create table {schema}.ledger_publication(singleton boolean,report_date date);
      insert into {schema}.ledger_publication values(true,(now()at time zone 'Asia/Dubai')::date)""")
    helper=text[text.index('create function'):text.index('do $migration$')]
    c.execute(helper.replace('mobile_picking_private',schema).replace('public.stk_ledger_batch',schema+'.stk_ledger_batch'))
    date=c.execute("select ((now()at time zone 'Asia/Dubai')+interval '3 hours')::date").fetchone()[0]
    report=c.execute("select (now()at time zone 'Asia/Dubai')::date").fetchone()[0]
    def stock(raw,qty=79,expiry='2028-12-01'):
        c.execute(f"insert into {schema}.stk_ledger_batch values('APG',68,'STORE',%s,'16-02-06334',%s,%s,%s)",
                  (report,raw,expiry,qty))
    def run(raw='55125 A',expiry='2028-12-01'):
        row=dict(item_code='16-02-06334',description='Test',quantity=1,batch_qty=1,batch_no=raw,expiry_date=expiry)
        result=c.execute(f'select {schema}.exact_erp_export_batches(%s,%s)',(Jsonb({'rows':[row]}),date)).fetchone()[0]
        assert {k:v for k,v in result['rows'][0].items() if k!='batch_no'}=={k:v for k,v in row.items() if k!='batch_no'}
        return result['rows'][0]['batch_no']
    stock('55125 A ')
    stock('55125A',45)
    assert run()=='55125 A ' and run('55125A')=='55125A'
    stock(' 000042  ')
    assert run('000042')==' 000042  '
    print('PASS outer/internal spaces and leading zeroes; quantities and dates unchanged',flush=True)
    stock('55125 A',0)
    assert run()=='55125 A '
    stock('55125 A',2,'2030-01-01')
    assert run(expiry='2030-01-01')=='55125 A'
    assert run('OLD')=='OLD'
    print('PASS zero rows, separate expiry buckets, historical identifier retained',flush=True)
    stock('55125 A',1)
    try:
        with c.transaction():run()
        raise AssertionError('Ambiguous raw names were merged')
    except db.psycopg.Error as e:assert e.sqlstate=='PT409'
    assert not c.execute("select has_function_privilege('authenticated','mobile_picking_private.exact_erp_export_batches(jsonb,date)','execute')").fetchone()[0]
    live={'rows':[dict(item_code='16-02-06334',quantity=1,batch_qty=1,batch_no='55125 A',expiry_date='2028-12-01')]}
    reply=c.execute('select mobile_picking_private.exact_erp_export_batches(%s,%s)',(Jsonb(live),date)).fetchone()[0]
    assert reply['rows'][0]['batch_no']=='55125 A ',reply
    print('PASS ambiguity rollback, private ACL, real ADNOC text matches exactly',flush=True)
