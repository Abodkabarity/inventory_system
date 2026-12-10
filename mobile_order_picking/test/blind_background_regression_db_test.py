"""Install verification alongside background reservations in isolated schemas."""
import time
import background_reservations_db_test as bg
import batch_reservations_db_test as b
from category_handoff_db_test import auth
from blind_verification_db_test import MIGRATION

def footprint(c):
 return c.execute(f"select (select jsonb_agg(to_jsonb(l) order by id) from {b.PRIVATE}.lines l),(select jsonb_agg(to_jsonb(a) order by line_id,batch_no) from {b.PRIVATE}.allocations a)").fetchone()
def helpers(c):
 return c.execute("select p.proname,md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname=%s and (p.proname like '%%reservation%%' or p.proname like '%%offline%%') order by 1",(b.PRIVATE,)).fetchall()
def main():
 c=b.connect()
 try:
  bg.prepare(c);bg.marker(c);bg.drain(c);auth(c)
  before=footprint(c);functions=helpers(c)
  triggers=c.execute("select tgname,pg_get_triggerdef(t.oid) from pg_trigger t join pg_class r on r.oid=t.tgrelid join pg_namespace n on n.oid=r.relnamespace where n.nspname=%s and r.relname in ('order_submissions','stk_ledger_batch') order by tgname",(b.SOURCE,)).fetchall()
  sql=MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  assert footprint(c)==before and helpers(c)==functions
  after=c.execute("select tgname,pg_get_triggerdef(t.oid) from pg_trigger t join pg_class r on r.oid=t.tgrelid join pg_namespace n on n.oid=r.relnamespace where n.nspname=%s and r.relname in ('order_submissions','stk_ledger_batch') order by tgname",(b.SOURCE,)).fetchall()
  assert after==triggers
  begin=time.monotonic();c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
  print('PASS unchanged Submit/import triggers, reservation/offline helpers and existing lines/allocations; Submit seconds',round(time.monotonic()-begin,3))
  bg.drain(c);assert footprint(c)==before
  directory=c.execute(f"select {b.SOURCE}.mobile_verify_directory((now() at time zone 'Asia/Dubai')::date)").fetchone()[0]
  assert directory['branches']==[]
  print('PASS existing background worker idles normally; unprepared branches never appear for verification')
 finally:
  c.execute(f'drop schema if exists {b.PRIVATE} cascade');c.execute(f'drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
