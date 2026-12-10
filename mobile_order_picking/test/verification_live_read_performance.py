"""Read-only checks of installed hashes and production summary/stock latency."""
import json
import math
from pathlib import Path
import statistics
import time
import batch_reservations_db_test as b

OUT=b.ROOT/'outputs/verification_full_flow_20261210'

def main():
    c=b.connect()
    result={}
    try:
        with c.transaction():
            c.execute('set transaction read only')
            user=c.execute("select user_id from public.app_users where is_active and lower(btrim(role))='store' order by user_id limit 1").fetchone()[0]
            c.execute("select set_config('request.jwt.claim.sub',%s,true),set_config('request.jwt.claims',%s,true)",(str(user),json.dumps({'sub':str(user),'role':'authenticated'})))
            hashes=c.execute("select md5(pg_get_functiondef('mobile_picking_private.stock(text)'::regprocedure)),md5(pg_get_functiondef('public.store_pick_correct(uuid,bigint,numeric,text,boolean,uuid,text)'::regprocedure))").fetchone()
            installed=json.loads((b.ROOT/'outputs/store_correction_retained_20261210/activation_after.json').read_text(encoding='utf-8'))
            assert hashes==(installed['stock_definition'],installed['correction_definition'])
            date=c.execute("select ((now() at time zone 'Asia/Dubai')+interval '3 hours')::date").fetchone()[0]
            elapsed=[]
            for _ in range(5):
                start=time.perf_counter()
                snapshot=c.execute('select public.store_pick_monitor(%s)',(date,)).fetchone()[0]
                elapsed.append(round((time.perf_counter()-start)*1000,3))
            branches=snapshot['branches']
            stock_elapsed=[]
            for code in ['16-02-02664','16-02-03385','16-02-05942']:
                start=time.perf_counter()
                c.execute('select * from mobile_picking_private.stock(%s)',(code,)).fetchall()
                stock_elapsed.append(round((time.perf_counter()-start)*1000,3))
            summary_plan=c.execute('explain (analyze,buffers,format json) select public.store_pick_monitor(%s)',(date,)).fetchone()[0][0]
            stock_plan=c.execute("explain (analyze,buffers,format json) select * from mobile_picking_private.stock('16-02-02664')").fetchone()[0][0]
            result={'read_only':True,'installed_definitions_match':True,'branches':len(branches),
              'summary_roundtrip_ms':elapsed,'summary_median_ms':statistics.median(elapsed),
              'summary_max_ms':max(elapsed),'stock_roundtrip_ms':stock_elapsed,
              'summary_server_execution_ms':summary_plan['Execution Time'],
              'stock_server_execution_ms':stock_plan['Execution Time'],
              'retained_groups':c.execute('select count(*) from mobile_picking_private.store_retained_allocations').fetchone()[0],
              'duplicate_retained_groups':c.execute('select count(*) from (select line_id,batch_no,held_cycle from mobile_picking_private.store_retained_allocations group by 1,2,3 having count(*)>1)q').fetchone()[0]}
            assert result['duplicate_retained_groups']==0
        OUT.mkdir(parents=True,exist_ok=True)
        (OUT/'live_read_performance.json').write_text(json.dumps(result,indent=2),encoding='utf-8')
        print(json.dumps(result),flush=True)
    finally:
        c.close()

if __name__=='__main__':
    main()
