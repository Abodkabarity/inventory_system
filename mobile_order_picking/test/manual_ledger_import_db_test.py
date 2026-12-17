"""Validate the real publisher with large synthetic ERP data in rolled-back schemas."""
import time
import json
import uuid
from datetime import timedelta
from psycopg.types.json import Jsonb
from store_import_db_test import S, P, db, IMPORT, RULES, auth, API, MIGRATIONS, RETENTION, install, call
from ledger_api_publication_db_test import BASE

def run(c):
    def sql(text):
        c.execute(text.replace('mobile_picking_private',P).replace('public.',S+'.')
                  .replace('stk_ledger_batch:APG:68:',P+'-import:').replace('stk-ledger-publication:APG:68',P+'-publication'))
    c.execute(f'create schema {S};create schema {P}')
    install(c,MIGRATIONS/'20261126113625_stk_ledger_batch_apg.sql')
    sql(BASE.read_text().split('create function mobile_picking_private.queue_submitted_reservation')[0])
    sql((MIGRATIONS/'20261127150213_mobile_pick_work_cycle_ledger.sql').read_text().split(
         'create function mobile_picking_private.require_cycle_ledger')[0])
    sql(API.read_text(encoding='utf-8'))
    sql(RETENTION.read_text(encoding='utf-8'))
    sql(RULES.read_text(encoding='utf-8').split('do $migration$')[0])
    c.execute(f"""create table {S}.app_users(user_id uuid,role text,is_active boolean);
       insert into {S}.app_users values ('{db.USER_A}','store',true),('{db.USER_B}','store_scanner',true);
       create function {S}.store_pick_monitor(p_date date) returns jsonb language plpgsql as $$
        declare base jsonb:='{{}}';branches jsonb:='[]';
        begin return base||jsonb_build_object('branches',branches);end $$;""")
    sql(IMPORT.read_text().split('notify pgrst')[0].replace(
        'actor uuid:=auth.uid();',"""start_time timestamptz:=clock_timestamp(); actor uuid:=auth.uid();""")
        .replace('set response=answer||',"set response=answer||jsonb_build_object('db_seconds',extract(epoch from clock_timestamp()-start_time))||"))
    auth(c,db.USER_A)
    preview=lambda:c.execute(f"select {S}.store_pick_stock_import('preview')").fetchone()[0]
    snap=preview()
    day=snap['day']
    now=c.execute("select now()").fetchone()[0]
    row=dict(branch_name='STORE', item_code='00042', bar_code='012', bar_code2=None,
          item_name='Fixture',batch_no='00004',expiry_date='2030-01-01',category='Medicine',
          sub_category=None,qty='4.5',reserved='0',pending='-1',actual_qty='3.5')
    def send(rows=None,when=now,totals=None,rev=snap['revision'],key=None,digest='d'):
        rows=rows if rows is not None else [row]
        return c.execute(f"""select {S}.store_pick_stock_import('publish',%s,%s,%s,%s,%s,%s,%s,%s)""",
             (key or uuid.uuid4(),day,when,digest*64,json.dumps([list(r.values()) for r in rows],separators=(',',':')),len(rows),
              Jsonb(totals or ['4.5','0','-1','3.5']),rev)).fetchone()[0]
    def reject(fn,code):
        with c.transaction(force_rollback=True):
            db.expect_error(fn,code)
    auth(c,db.USER_B)
    reject(preview,'42501')
    auth(c,db.USER_A)
    reject(lambda:call(c,p_action='snapshot',p_date=day),'42501')
    for args in [dict(rows=[]),dict(rows=[{**row,'branch_name':'A'}]),dict(when=now-timedelta(days=1)),
                 dict(totals=['0']*4),dict(rows=[{**row,'actual_qty':8}]),dict(rows=[{'item_code':'X'}])]:
        reject(lambda:send(**args),'22023')
    reject(lambda:send(rev='stale'),'PT409')
    with db.connect() as competing, competing.transaction(force_rollback=True):
        competing.execute("select pg_advisory_xact_lock(hashtext(%s))",(P+'-import:'+day,))
        reject(lambda:send(),'PT409')
    print('PASS concurrent same-date upload rejected without a partial change')
    assert preview()['revision']==snap['revision']
    print('PASS scanner denied, automation protected, malformed, stale, wrong branch, incorrect totals rejected')
    n=11270
    # Keep the network out of the database measurement.
    c.execute("""create temporary table payload on commit drop as select
        jsonb_agg(jsonb_build_array('STORE',lpad(i::text,8,'0'),'012',null,'Test product','00004',
         '2030-01-01','Medicine',null,'4.5','0','-1','3.5') order by i)::text data
        from generate_series(1,11270) i""")
    key=uuid.uuid4()
    def large():
        return c.execute(f"""select {S}.store_pick_stock_import('publish',%s,%s,%s,repeat('d',64),
             data,11270,'["50715","0","-11270","39445"]',%s) from pg_temp.payload""",
             (key,day,now,snap['revision'])).fetchone()[0]
    c.execute("set local statement_timeout='8s'")
    start=time.monotonic()
    reply=large()
    print('PASS 11270 synthetic rows, seconds',round(time.monotonic()-start,3))
    print("Function seconds",reply['db_seconds'])
    assert reply['committed'] and reply['rows']==n and large()==reply
    assert c.execute(f"select {S}.store_pick_stock_import('status',%s)",(key,)).fetchone()[0]==reply
    assert c.execute(f"select {S}.store_pick_monitor(current_date)").fetchone()[0]['stock_updated_at']
    reject(lambda:send(),'PT409')
    assert c.execute(f'select count(*) from {S}.stk_ledger_batch').fetchone()[0]==n
    c.execute("drop table pg_temp.batch_ledger_api_stage")
    c.execute("select set_config('request.jwt.claim.role','service_role',true)")
    rev=call(c,p_action='snapshot',p_date=day)['revision']
    assert call(c,p_action='publish',p_date=day,p_request_id=str(uuid.uuid4()),p_expected_revision=rev,
         p_source_hash='e'*64,p_totals=['4.5','0','-1','3.5'],p_expected_rows=1,p_rows=[row])['committed']
    print('PASS immutable retry, duplicate rejected, timestamp, scheduled uploader still works')
if __name__=='__main__':
    with db.connect() as c,c.transaction(force_rollback=True):
        run(c)
