"""Verify installed scan-first RPCs without retaining any business/test writes."""
import json
import time
import uuid
import psycopg
from batch_reservations_db_test import connect

with connect() as c:
    uid=c.execute("select user_id from public.app_users where is_active is true and lower(btrim(role))='inventory' limit 1").fetchone()[0]
    row=c.execute("""select m.branch,m.movement_date,m.item_code,
      case when lower(coalesce((select d.store_item_classifications from public.daily_order d
        where d.branch=m.branch and d.run_date=m.movement_date and d.item_code=m.item_code limit 1),
        m.store_item_classifications,'')) like '%general%' then 'General' else 'Medicine' end
      from public.product_movement_history m where m.movement_type='daily_order' and m.qty>0
      and exists(select 1 from public.order_submissions s join public.branches b on b.branch_name=s.branch_name where s.branch_name=m.branch and s.run_date=m.movement_date and s.status='submitted' and b.is_active is true)
      and not exists(select 1 from mobile_picking_private.category_claims cl where cl.branch=m.branch and cl.movement_date=m.movement_date and cl.active and cl.lease_until>now())
      and not exists(select 1 from mobile_picking_private.lines l where l.branch=m.branch and l.movement_date=m.movement_date and l.item_code=m.item_code)
      and not exists(select 1 from public.mobile_order_pick_results r where r.branch=m.branch and r.movement_date=m.movement_date and r.item_code=m.item_code)
      order by m.movement_date desc limit 1""").fetchone()
    assert row is not None
    before=c.execute('select count(*) from mobile_picking_private.lines').fetchone()[0]
    cycle_start,ledger_valid=c.execute("select mobile_picking_private.work_cycle_start(),exists(select 1 from mobile_picking_private.cycle_ledger())").fetchone()
    picker='Rollback verification '+uuid.uuid4().hex
    device=str(uuid.uuid4())
    token=None
    def action(name,revision=0,qty=None,barcode=None):
        return c.execute('select public.mobile_pick_batch_claimed(%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,false)',
          (device,token,name,row[0],row[1],row[3],picker,row[2],qty,revision,str(uuid.uuid4()),barcode)).fetchone()[0]
    c.execute('begin')
    try:
        c.execute("select set_config('request.jwt.claim.sub',%s,true)",(str(uid),))
        c.execute("select set_config('request.jwt.claims',%s,true)",(json.dumps({'sub':str(uid),'role':'authenticated'}),))
        c.execute('set local role authenticated')
        directory=c.execute('select public.mobile_pick_directory(%s)',(row[1],)).fetchone()[0]
        assert any(b['name']==row[0] for b in directory)
        lease=c.execute("select public.mobile_pick_category('acquire',%s,%s,%s,%s,%s)",(row[0],row[1],row[3],picker,device)).fetchone()[0]
        token=lease['claim_id']
        read=action('view')
        assert all(x['available_qty']>=0 for x in read['stock']) and 'expiry_date' not in json.dumps(read)
        assert read['can_reconcile'] is True
        assert action('restore')['lines']==[]
        print('PASS installed directory, exclusive category claim, protected stock read and restore')
        try:
            with c.transaction(): action('scan_reserve',barcode='__WRONG_BARCODE__')
        except psycopg.Error as e: assert e.sqlstate=='22023'
        else: raise AssertionError('Mismatched barcode must be rejected')
        if not ledger_valid:
            try:
                with c.transaction(): action('scan_reserve',barcode=row[2])
            except psycopg.Error as e: assert e.sqlstate=='PT409' and 'ledger' in str(e).lower()
            else: raise AssertionError('An old ledger must not be used for a new reservation')
            print(f'PASS installed scan validation and 9 PM cycle freshness guard (cycle start {cycle_start})')
        started=time.perf_counter()
        result=action('barcode_unreadable')
        elapsed=(time.perf_counter()-started)*1000
        assert result['line']['barcode_unreadable'] and not result['line']['not_found']
        assert result['line']['qty']==0 and result['line']['allocations']==[]
        assert result['line']['handled_at'] is not None and 'expiry_date' not in json.dumps(result)
        result=action('submit',revision=result['revision'])
        assert result['line']['status']=='reconciled' and result['line']['barcode_unreadable']
        assert c.execute('select picked_qty,is_matched,not_found,barcode_unreadable from public.mobile_order_pick_results where picker_name=%s',(picker,)).fetchone()==(0,False,False,True)
        c.execute("select public.mobile_pick_category('release',%s,%s,%s,%s,%s,%s)",(row[0],row[1],row[3],picker,device,token))
        try:
            with c.transaction():action('restore')
        except psycopg.Error as e:assert e.sqlstate=='PT409'
        else:raise AssertionError('Released proof must be rejected')
        print(f'PASS installed unreadable outcome / upload / completion order; one RPC round trip {elapsed:.0f} ms in this environment')
    finally:
        c.execute('rollback')
    assert c.execute('select count(*) from mobile_picking_private.lines').fetchone()[0]==before
    assert c.execute('select count(*) from public.mobile_order_pick_results where picker_name=%s',(picker,)).fetchone()[0]==0
    print('PASS all live verification writes rolled back')
