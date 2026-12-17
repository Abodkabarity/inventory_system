"""Two independently verified branches compete for the same last boxes in disposable schemas."""
from concurrent.futures import ThreadPoolExecutor
import threading
import time
import uuid
from psycopg.types.json import Jsonb
import psycopg
from store_import_db_test import S,P,db,setup,batches,priority,claim,stock,auth

def run():
    with db.connect() as c:
        try:
            with c.transaction():
                setup(c)
                token=claim(c,branch='B')['claim_id']
                batches.downloaded(c,token,'B')
                rows=[priority.updates.row(priority.donor(c,f'P{i:02d}'),1) for i in range(1,6)]
                assert batches.downloaded(c,token,'B','sync',rows)['completed']
                v=c.execute(f"select {S}.mobile_verify('claim','B',(now() at time zone 'Asia/Dubai')::date,'Medicine','Verifier',%s)",(priority.CLIENT_B,)).fetchone()[0]
                counts=[dict(item_code=f'P{i:02d}',qty=1,barcode=f'P{i:02d}')for i in range(1,6)]
                c.execute(f"select {S}.mobile_verify('finish','B',(now() at time zone 'Asia/Dubai')::date,'Medicine','Verifier',%s,%s,%s,%s,%s)",
                    (priority.CLIENT_B,v['claim_id'],v['generation'],str(uuid.uuid4()),Jsonb(counts)))
                stock(c,'P01',0)
                batches.batch(c,'P01','RACE',2,30)
                batches.publish(c,'b')
                c.execute(f'revoke all on schema {S},{P} from public,anon,authenticated,service_role')
            before=batches.state(c)
            barrier=threading.Barrier(2)
            def compete(branch):
                with db.connect() as session:
                    auth(session)
                    barrier.wait(timeout=20)
                    started=time.monotonic()
                    try:
                        batches.export(session,branch)
                        return 'ok',branch,round(time.monotonic()-started,3)
                    except psycopg.Error as ex:
                        assert 'P01' in str(ex),str(ex)
                        return ex.sqlstate,branch,round(time.monotonic()-started,3)
            with ThreadPoolExecutor(2) as pool:
                results=list(pool.map(compete,['A','B']))
            assert sorted(x[0] for x in results)==['PT409','ok'],results
            assert batches.state(c)==before
            print('PASS only one competing export committed, no overdraw',results,flush=True)
            batches.batch(c,'P01','RESTOCK',4.5,40)
            batches.publish(c,'c')
            assert batches.export(c,'A') and batches.export(c,'B')
            assert before==batches.state(c)
            print('PASS new stock restores export without reallocation or changing submitted data')
        finally:
            c.execute(f'drop schema if exists {S},{P} cascade')
if __name__=='__main__':run()
