"""Partial exports in rollback-only isolated schemas."""
import json,uuid
import store_import_db_test as fixture
from store_import_db_test import db,S,P,MIGRATIONS,batches
from finished_erp_stock_db_test import FIX

PARTIAL=MIGRATIONS/'20261217123500_export_without_shortage_products.sql'
def run(c):
    fixture.setup(c)
    def install(path):
        c.execute(path.read_text(encoding='utf-8').replace('mobile_picking_private',P).replace('public.',S+'.'))
    install(MIGRATIONS/'20261216065609_finish_picking_branch.sql')
    c.execute(f'create table {P}.ledger_api_receipts(like mobile_picking_private.ledger_api_receipts including all)')
    install(FIX)
    install(MIGRATIONS/'20261217114000_exact_erp_export_batch_text.sql')
    install(PARTIAL)
    day=c.execute("select (now()at time zone 'Asia/Dubai')::date").fetchone()[0]
    def selected(codes):
        return c.execute(f"select {S}.store_pick_transfer_export_excluding('A',%s,'Medicine',%s)",(day,codes)).fetchone()[0]
    def reject(fn,code='PT409'):
        try:
            with c.transaction():fn()
            raise AssertionError('Unexpected success')
        except db.psycopg.Error as e:assert e.sqlstate==code,str(e)
    c.execute(f"update {S}.stk_ledger_batch set actual_qty=0 where item_code='P01'")
    batches.publish(c,'d')
    before=batches.state(c)
    reject(lambda:batches.export(c))
    assert batches.state(c)==before
    result=selected(['P01'])
    assert result['excluded_products']==['P01']
    assert {r['item_code']for r in result['rows']}=={'P02','P03','P04','P05'}
    assert all(r['quantity']==2 and r['batch_qty']>0 and r['batch_qty']%1==0 for r in result['rows'])
    state=batches.extra_state(c)
    assert selected(['P01'])==result and batches.extra_state(c)==state
    assert batches.state(c)==before
    print('PASS complete export blocked, partial excludes only requested SKU, whole Qty, immutable repeat, physical history unchanged',flush=True)
    for codes in ([],['MISSING'],['P01','P02','P03','P04','P05'],[None]):
        reject(lambda:selected(codes))
    print('PASS empty/all/unknown/null exclusions rejected',flush=True)
    c.execute(f"update {S}.stk_ledger_batch set actual_qty=0 where item_code='P02'")
    batches.publish(c,'e')
    state=batches.extra_state(c)
    reject(lambda:selected(['P01']))
    assert batches.extra_state(c)==state
    result=selected(['P01','P02'])
    assert {r['item_code']for r in result['rows']}=={'P03','P04','P05'}
    print('PASS new shortage requires another explicit exclusion and failed attempt rolls back',flush=True)
    with c.transaction(force_rollback=True):
        c.execute(f"update {P}.verifications set review='pending'where branch='A'")
        reject(lambda:selected(['P01','P02']))
    with c.transaction(force_rollback=True):
        c.execute(f"select set_config('request.jwt.claim.sub',%s,true)",(str(uuid.uuid4()),))
        reject(lambda:selected(['P01','P02']),'42501')
    assert not c.execute(f"select has_function_privilege('anon','{S}.store_pick_transfer_export_excluding(text,date,text,text[])','execute')").fetchone()[0]
    print('PASS review and authenticated role gates retained; anonymous export denied',flush=True)

if __name__=='__main__':
    class Isolated:
        def __init__(self,raw):self.raw=raw
        def __getattr__(self,key):return getattr(self.raw,key)
        def execute(self,sql,*args,**kwargs):
            if isinstance(sql,str):
                for prefix in ('mobile-monitor:','mobile-category:','mobile_pick:','stk-ledger-publication:'):
                    sql=sql.replace(prefix,P+':'+prefix)
            return self.raw.execute(sql,*args,**kwargs)
    with db.connect()as c,c.transaction(force_rollback=True):
        run(Isolated(c))
