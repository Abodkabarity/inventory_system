"""Read-only installed-server verification; no business writes or user IDs logged."""
import json
import uuid
import batch_reservations_db_test as b
from category_handoff_db_test import auth

def main():
    c=b.connect()
    try:
        c.execute('begin read only')
        uid=c.execute("select user_id from public.app_users where is_active and lower(btrim(role)) in ('store','inventory') order by lower(btrim(role)) desc limit 1").fetchone()[0]
        date=c.execute("select (mobile_picking_private.work_cycle_start() at time zone 'Asia/Dubai')::date+1").fetchone()[0]
        line=c.execute("select l.id from mobile_picking_private.lines l join public.order_submissions s on s.branch_name=l.branch and s.run_date=l.movement_date join public.branches b on b.branch_name=l.branch where s.status='submitted' and b.is_active order by l.updated_at desc limit 1").fetchone()
        invariant=c.execute("select count(*) from mobile_picking_private.lines l where l.status in ('confirmed','submitted') and (select coalesce(sum(a.qty),0) from mobile_picking_private.allocations a where a.line_id=l.id)<>l.qty").fetchone()[0]
        acl=c.execute("select proname,not has_function_privilege('anon',oid,'execute'),has_function_privilege('authenticated',oid,'execute'),prosecdef,proconfig from pg_proc where pronamespace='public'::regnamespace and proname in ('store_pick_correction_status','store_pick_correction_history') order by proname").fetchall()
        assert len(acl)==2 and all(row[1] and row[2] and row[3] and 'search_path=""' in row[4] for row in acl)
        auth(c,str(uid));c.execute('set local role authenticated')
        summary=c.execute('select public.store_pick_monitor(%s)',(date,)).fetchone()[0]
        assert all('work_started' in s and 'started_items' in s for br in summary['branches'] for s in br['sections'])
        def timing(query,params):
            c.execute(query,params).fetchone()
            return round(c.execute('explain (analyze,format json) '+query,params).fetchone()[0][0]['Execution Time'],3)
        times={'monitor_ms':timing('select public.store_pick_monitor(%s)',(date,))}
        if line:
            times['history_ms']=timing('select public.store_pick_correction_history(%s,null,25)',line)
            params=(line[0],str(uuid.uuid4()))
            assert c.execute('select public.store_pick_correction_status(%s,%s)',params).fetchone()[0]['state']=='unconfirmed'
            times['recovery_ms']=timing('select public.store_pick_correction_status(%s,%s)',params)
        c.execute('reset role')
        tests=c.execute("select count(*) from pg_namespace where nspname like 'mobile_pick_test%'").fetchone()[0]
        blocked=c.execute('select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid))>0').fetchone()[0]
        assert invariant==0
        print(json.dumps({'cycle_order_date':str(date),'branches':len(summary['branches']),'sections':sum(len(br['sections']) for br in summary['branches']),'new_rpc_acl':'authenticated clients only; active-role guards; empty search paths','allocation_mismatches':invariant,'blocked_sessions':blocked,'temporary_test_schemas':tests,'warm_database_timings':times},indent=2))
    finally:
        c.execute('rollback');c.close()
if __name__=='__main__':main()
