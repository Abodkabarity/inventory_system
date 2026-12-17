"""Real reservation/export chain in disposable schemas, always rolled back."""
import json
import time
import uuid
from pathlib import Path
import store_import_db_test as fixture
from store_import_db_test import db, S, P, MIGRATIONS, batches
from psycopg.types.json import Jsonb

FIX = MIGRATIONS / '20261217105000_finished_branch_erp_stock.sql'

def run(c):
    fixture.setup(c)
    def install(path):
        c.execute(path.read_text(encoding='utf-8').replace('mobile_picking_private', P)
                  .replace('public.', S+'.'))
    install(MIGRATIONS / '20261216065609_finish_picking_branch.sql')
    # The fixture predates manual receipts. Give it the real current receipt
    # table and install the read-only retirement policy against its real readers.
    c.execute(f'create table {P}.ledger_api_receipts (like mobile_picking_private.ledger_api_receipts including all)')
    install(FIX)
    one=lambda sql,args=None:c.execute(sql,args).fetchone()[0]
    day=one("select (now()at time zone 'Asia/Dubai')::date")
    key=one(f"select id from {P}.lines where branch='A' and item_code='P01'")
    other=one(f"select id from {P}.lines where branch='B' and item_code='P01'")
    def active(line=key):
        return one(f"select {P}.erp_finished_line(%s)",(line,))
    def state():
        return [one(f"select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text),'[]') from {P}.{t} t")
                for t in ('lines','allocations','store_retained_allocations','export_batch_holds','export_batch_plans','verifications')]
    before=state()
    saved=batches.export(c)
    exported=state()
    # Use the existing guarded Finish RPC, not a synthetic acknowledgement.
    finish=one(f"select {S}.store_pick_finish_branch('A',%s)",(day,))
    assert one(f"select {S}.store_pick_finish_branch('A',%s)",(day,))==finish
    assert not active() and not active(other)
    # Before a renewal, a finished file is still a read-only historical download.
    assert batches.export(c)==saved
    assert state()==exported
    print('PASS guarded Finish, idempotent Finish, unchanged stock before renewal, exact read-only re-export',flush=True)
    # This source was downloaded before Finish, but imported after it.
    c.execute(f"update {P}.ledger_publication set imported_at=clock_timestamp(),published_at=clock_timestamp()")
    source=one(f"select source_hash from {P}.ledger_publication")
    c.execute(f"insert into {P}.ledger_api_receipts(request_id,payload_hash,response) values(%s,'fixture',%s)",
       (uuid.uuid4(),Jsonb({'source_sha256':source,'committed':True,'file_time':'2000-01-01T00:00:00Z'})))
    assert not active()
    print('PASS older manual download cannot retire a finished branch',flush=True)
    # PostgreSQL now() is fixed at transaction start. Model the chronological
    # events before that instant rather than inventing a future publication.
    c.execute(f"update {P}.lines set updated_at=now()-interval '2 minutes' where branch='A'")
    c.execute(f"update {P}.verifications set completed_at=now()-interval '2 minutes',approved_at=case when approved_at is not null then now()-interval '2 minutes' end where branch='A'")
    c.execute(f"update {P}.branch_finishes set finished_at=now()-interval '1 minute' where branch='A'")
    c.execute(f"update {P}.ledger_api_receipts set response=response||jsonb_build_object('file_time',now()-interval '30 seconds')")
    c.execute(f"update {P}.ledger_publication set imported_at=now(),published_at=now()")
    exported=state()
    assert active() and not active(other)
    assert state()==exported
    for fn in ('stock','export_stock','export_stock_unclamped'):
        args="'P01'" if fn=='stock' else f"'{other}','P01','{day}'"
        result=c.execute(f"select * from {P}.{fn}({args})").fetchall()
        assert result
    after=state()
    assert batches.export(c)==saved and state()==after
    print('PASS finished-only stock retirement in all readers, exact saved batches, no duplicate holds/history changes',flush=True)
    with c.transaction(force_rollback=True):
        c.execute(f"update {P}.lines set revision=revision+1,updated_at=clock_timestamp() where id=%s",(key,))
        assert not active()
        print('PASS a post-Finish quantity revision is protected again',flush=True)
    # Trusted legacy scheduled uploads have no manual file timestamp.
    c.execute(f"delete from {P}.ledger_api_receipts")
    assert active()
    print('PASS existing automatic publication remains compatible',flush=True)
    started=time.monotonic()
    for _ in range(5):
        c.execute(f"select * from {P}.export_stock(%s,'P01',%s)",(other,day)).fetchall()
    print('Five stock reads seconds',round(time.monotonic()-started,3),flush=True)

if __name__=='__main__':
    # Fixture branch names A/B are shared by other integration suites. Namespace
    # advisory locks too, so a concurrent fixture cannot block this rehearsal.
    class IsolatedConnection:
        def __init__(self, raw):
            self.raw=raw
        def __getattr__(self, key):
            return getattr(self.raw,key)
        def execute(self, sql, *args, **kwargs):
            if isinstance(sql,str):
                for prefix in ('mobile-monitor:','mobile-category:','mobile_pick:','stk-ledger-publication:'):
                    sql=sql.replace(prefix,P+':'+prefix)
            return self.raw.execute(sql,*args,**kwargs)
    with db.connect() as c,c.transaction(force_rollback=True):
        run(IsolatedConnection(c))
