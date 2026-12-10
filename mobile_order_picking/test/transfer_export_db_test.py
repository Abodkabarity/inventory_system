"""ERP export runs against disposable schemas; never modifies business rows."""
import batch_reservations_db_test as b
import amend_pick_db_test as a
from branch_completion_db_test import MIGRATION as COMPLETION, action
from category_handoff_db_test import claim, auth

MIGRATION=b.ROOT/'supabase/migrations/20261127132925_mobile_pick_transfer_excel_export.sql'

def export(c,category='Medicine',branch='A'):
    return c.execute(f"select {b.SOURCE}.mobile_pick_transfer_export(%s,(now() at time zone 'Asia/Dubai')::date,%s)",(branch,category)).fetchone()[0]

def main():
    c=b.connect()
    try:
        a.prepare(c)
        c.execute(COMPLETION.read_text(encoding='utf-8').replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
        # Fixtures insert by position, so add details only after loading fixtures.
        for item,pools in [('00001',(('001',3,30),('002',20,60))),('NOBATCH',(('',20,None),)),('MISSING',(('X',20,30),)),('UNREADABLE',(('Y',20,30),)),('GENERAL',(('G',20,30),))]:
            b.fixture(c,item,pools)
        c.execute(f"alter table {b.SOURCE}.daily_order add column item_name text,add column supplier text,add column category text")
        c.execute(MIGRATION.read_text(encoding='utf-8').replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
        c.execute(f"update {b.SOURCE}.daily_order set item_name='Example & name',supplier='Supplier',category='Group'")
        c.execute(f"update {b.SOURCE}.daily_order set store_item_classifications='General' where item_code='GENERAL'")
        token=claim(c)['claim_id']
        b.expect_error(lambda:export(c),'PT409')
        for code,qty in [('00001',7),('NOBATCH',2)]:
            l=action(c,token,'scan_reserve',code)['line']
            l=action(c,token,'confirm_pick',code,revision=l['revision'],qty=qty)['line']
            action(c,token,'submit',code,revision=l['revision'])
        b.expect_error(lambda:export(c),'PT409') # still incomplete
        for code,kind in [('MISSING','not_found'),('UNREADABLE','barcode_unreadable')]:
            l=action(c,token,kind,code)['line']
            action(c,token,'submit',code,revision=l['revision'])
        before=c.execute(f"select jsonb_agg(to_jsonb(l)) from {b.PRIVATE}.lines l").fetchone()[0]
        auth(c);c.execute('set role authenticated')
        result=export(c);rows=result['rows']
        assert len(rows)==3 and all(r['item_code'] not in ('GENERAL','MISSING','UNREADABLE') for r in rows)
        split=[r for r in rows if r['item_code']=='00001']
        assert [r['quantity'] for r in split]==[7,7] and [r['batch_qty'] for r in split]==[3,4]
        assert [r['batch_no'] for r in split]==['001','002'] and all(r['expiry_date'] for r in split)
        blank=next(r for r in rows if r['item_code']=='NOBATCH')
        assert blank['batch_no']=='' and blank['expiry_date'] is None and blank['batch_qty']==2
        b.expect_error(lambda:export(c,'General'),'PT409')
        b.expect_error(lambda:export(c,'Wrong'),'22023')
        b.expect_error(lambda:export(c,branch='ABSENT'),'42501')
        print('PASS completed section independently exports actual total Qty, split batches, original codes, blank batch/expiry; excludes zero issues')
        c.execute('reset role')
        after=c.execute(f"select jsonb_agg(to_jsonb(l)) from {b.PRIVATE}.lines l").fetchone()[0]
        assert before==after
        # Ledger refresh cannot rewrite already physically picked batch evidence.
        c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=0,batch_no='REPLACED'")
        assert export(c)==result
        c.execute(f"update {b.SOURCE}.product_movement_history set qty=11 where branch='A' and item_code='00001'")
        b.expect_error(lambda:export(c),'PT409')
        c.execute(f"update {b.SOURCE}.product_movement_history set qty=10 where branch='A' and item_code='00001'")
        c.execute(f"update {b.PRIVATE}.allocations set qty=qty+1 where item_code='NOBATCH'")
        b.expect_error(lambda:export(c),'PT409')
        c.execute(f"update {b.PRIVATE}.allocations set qty=qty-1 where item_code='NOBATCH'")
        print('PASS read-only export survives ledger replacement, rejects changed source and allocation mismatch')
        for role in ['Pharmacist','Store']:
            c.execute(f"update {b.SOURCE}.app_users set role=%s,is_active=%s where user_id=%s",(role,role!='Store',b.USER_A))
            c.execute('set role authenticated')
            b.expect_error(lambda:export(c),'42501');c.execute('reset role')
        c.execute('set role anon');b.expect_error(lambda:export(c),'42501');c.execute('reset role')
        print('PASS anonymous, wrong-role and inactive accounts rejected')
    finally:
        c.execute('reset role')
        c.execute(f'drop schema if exists {b.PRIVATE} cascade;drop schema if exists {b.SOURCE} cascade')
        c.close()
if __name__=='__main__': main()
