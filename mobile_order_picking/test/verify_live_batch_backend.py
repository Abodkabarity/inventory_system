"""Read-only installed authorization and live directory checks; no claims or writes."""
import json
from batch_reservations_db_test import connect, expect_error

with connect() as c:
    uid=c.execute("select user_id from public.app_users where is_active is true and lower(btrim(role))='inventory' limit 1").fetchone()[0]
    order_date=c.execute("select ((mobile_picking_private.work_cycle_start()+interval '1 day') at time zone 'Asia/Dubai')::date").fetchone()[0]
    with c.transaction():
        c.execute("select set_config('request.jwt.claim.sub',%s,true)",(str(uid),))
        c.execute("select set_config('request.jwt.claims',%s,true)",(json.dumps({'sub':str(uid),'role':'authenticated'}),))
        c.execute('set local role authenticated')
        directory=c.execute("select public.mobile_pick_directory(%s)",(order_date,)).fetchone()[0]
        assert isinstance(directory,list)
        assert all({'name','branch_group','categories','completion_status','fully_completed','completed_at'} <= set(row) for row in directory)
        assert all('claim_id' not in json.dumps(row) and 'client_id' not in json.dumps(row) for row in directory)
        print('PASS installed active Inventory directory; display-only metadata, no lease proofs')
    with c.transaction():
        c.execute("select set_config('request.jwt.claim.sub','',true)")
        c.execute("select set_config('request.jwt.claims','{}',true)")
        expect_error(lambda:c.execute("select public.mobile_pick_directory(current_date)"),'42501')
    assert not c.execute("select has_function_privilege('anon','public.mobile_pick_category(text,text,date,text,text,uuid,uuid)','EXECUTE')").fetchone()[0]
    assert not c.execute("select has_table_privilege('authenticated','public.mobile_order_pick_results','INSERT')").fetchone()[0]
    assert not c.execute("select has_table_privilege('authenticated','public.mobile_pick_category_status','UPDATE')").fetchone()[0]
    assert not c.execute("select has_schema_privilege('authenticated','mobile_picking_private','USAGE')").fetchone()[0]
    print('PASS installed grants: anonymous claims, direct results/status writes, private proof reads denied')
