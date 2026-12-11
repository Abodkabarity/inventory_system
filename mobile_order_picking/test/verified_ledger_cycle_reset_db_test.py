"""Cycle reset and monotonic downloaded-budget repair in disposable schemas."""
import json,uuid
import batch_reservations_db_test as b
import background_reservations_db_test as bg
import store_monitor_db_test as sm
import store_retained_db_test as retained
import mobile_retained_updates_db_test as upd
import offline_sessions_db_test as offline
import blind_verification_db_test as blind
from category_handoff_db_test import auth,claim,CLIENT_A
MIGRATION=b.ROOT/'supabase/migrations/20261211061849_mobile_verified_ledger_cycle_reset.sql'
def current_line(c,code):
 return c.execute(f"select to_jsonb(l) from {b.PRIVATE}.lines l where branch='A' and item_code=%s and movement_date=(now() at time zone 'Asia/Dubai')::date",(code,)).fetchone()[0]
def main():
 c=b.connect()
 try:
  bg.prepare(c)
  sql=blind.MIGRATION.read_text(encoding='utf-8').split('-- Reuse date-scoped Realtime;')[0]
  c.execute(sql.replace('mobile_picking_private',b.PRIVATE).replace('public.',b.SOURCE+'.'))
  with c.transaction():
   sm.install(c,retained.MIGRATION);sm.install(c,upd.MIGRATION)
   sm.install(c,b.ROOT/'supabase/migrations/20261211093841_mobile_parallel_verification.sql')
  auth(c)
  c.execute(f"update {b.SOURCE}.order_submissions set status='pending' where branch_name='B'")
  c.execute(f"update {b.SOURCE}.order_submissions set status='submitted' where branch_name='A'")
  old_id=c.execute(f"""insert into {b.PRIVATE}.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty,offline_prefetched)
    values('A',(now() at time zone 'Asia/Dubai')::date-1,'Medicine','P01',%s,'Old picker',15,'reserved',15,true) returning id""",(b.USER_A,)).fetchone()[0]
  c.execute(f"insert into {b.PRIVATE}.allocations(line_id,item_code,batch_no,expiry_date,qty) values(%s,'P01','0001',(now() at time zone 'Asia/Dubai')::date+30,5),(%s,'P01','',(now() at time zone 'Asia/Dubai')::date+60,10)",(old_id,old_id))
  bg.marker(c);bg.drain(c)
  t=claim(c)['claim_id'];initial=offline.offline(c,t)
  assert initial['budgets']['P01']['qty']==0
  original=current_line(c,'P01');old_rows=c.execute(f'select to_jsonb(l) from {b.PRIVATE}.lines l where id=%s',(old_id,)).fetchone()[0]
  # A frozen zero count made before repair must remain valid after capacity grows.
  payload=[upd.row(original,0,'not_found')];rid=str(uuid.uuid4())
  with c.transaction():sm.install(c,MIGRATION)
  assert upd.pool(c,'P01')==[('',10),('0001',5)]
  bg.drain(c)
  repaired=current_line(c,'P01')
  assert repaired['qty']==10 and repaired['revision']==original['revision'], {'original':original,'repaired':repaired,'jobs':c.execute(f'select branch,movement_date,status,last_error from {b.PRIVATE}.reservation_jobs').fetchall()}
  assert c.execute(f'select to_jsonb(l) from {b.PRIVATE}.lines l where id=%s',(old_id,)).fetchone()[0]==old_rows
  assert sum(q for _,q in upd.pool(c,'P01'))==5
  before=c.execute(f'select count(*) from {b.PRIVATE}.allocations').fetchone()[0]
  bg.marker(c);bg.drain(c)
  assert c.execute(f'select count(*) from {b.PRIVATE}.allocations').fetchone()[0]==before
  assert current_line(c,'P01')['qty']==10
  saved=offline.offline(c,t,'sync',payload,rid)
  assert saved['budgets']['P01']['qty']==10 and upd.hold(c,'P01')==10
  assert offline.offline(c,t,'sync',payload,rid)==saved
  assert sum(q for _,q in upd.pool(c,'P01'))==5
  print('PASS prior-cycle consumption zero after verified publication; current pinned zero budget tops up without invalidating frozen offline count/replay',flush=True)
  # Guards reject attempts to reopen an old date even if its old device was pinned.
  c.execute(f"""insert into {b.PRIVATE}.category_claims(branch,movement_date,category,owner_id,client_id,claim_id,picker_name,lease_until,active,offline_pinned)
    values('A',(now() at time zone 'Asia/Dubai')::date-1,'Medicine',%s,%s,%s,'Old picker',now()+interval '1 hour',true,true)""",(b.USER_A,CLIENT_A,str(uuid.uuid4())))
  b.expect_error(lambda:c.execute(f"select {b.SOURCE}.mobile_pick_category('acquire','A',(now() at time zone 'Asia/Dubai')::date-1,'Medicine','Old picker',%s)",(CLIENT_A,)),'PT409')
  c.execute(f"insert into {b.PRIVATE}.store_retained_allocations(line_id,item_code,batch_no,expiry_date,held_cycle,qty) values(%s,'P01','',current_date+60,(now() at time zone 'Asia/Dubai')::date-1,2)",(old_id,))
  assert c.execute(f'select {b.PRIVATE}.retained_for_line(%s,(now() at time zone \'Asia/Dubai\')::date-1)',(old_id,)).fetchone()[0] is False
  assert sum(q for _,q in upd.pool(c,'P01'))==5
  print('PASS previous pinned work and retained differences cannot revive or consume the new-cycle report; old rows/history remain intact',flush=True)
  # No publication means no retirement. Bad/failed publication leaves cutoff unchanged.
  b.expect_error(lambda:c.execute(f'select {b.PRIVATE}.publish_reservation_ledger((now() at time zone \'Asia/Dubai\')::date,%s,999)',('b'*64,)),'22023')
  assert sum(q for _,q in upd.pool(c,'P01'))==5
  pub=c.execute(f'select to_jsonb(p) from {b.PRIVATE}.ledger_publication p').fetchone()[0]
  c.execute(f'delete from {b.PRIVATE}.ledger_publication')
  assert c.execute(f'select {b.PRIVATE}.reservation_cycle_active((now() at time zone \'Asia/Dubai\')::date-1)').fetchone()[0]
  c.execute(f'insert into {b.PRIVATE}.ledger_publication select * from jsonb_populate_record(null::{b.PRIVATE}.ledger_publication,%s::jsonb)',(json.dumps(pub),))
  assert not c.execute(f'select {b.PRIVATE}.reservation_cycle_active((now() at time zone \'Asia/Dubai\')::date-1)').fetchone()[0]
  assert c.execute(f'select {b.PRIVATE}.reservation_cycle_active((now() at time zone \'Asia/Dubai\')::date)').fetchone()[0]
  print('PASS same-cycle protection, no-publication protection and failed-upload rollback; no duplicate allocations',flush=True)
  c.execute(f'create table {b.SOURCE}.mock_messages(extension text);insert into {b.SOURCE}.mock_messages values(\'presence\'),(\'broadcast\');alter table {b.SOURCE}.mock_messages enable row level security;grant select on {b.SOURCE}.mock_messages,{b.SOURCE}.app_users to authenticated')
  policy=(b.ROOT/'supabase/migrations/20261211062825_mobile_realtime_role_channels.sql').read_text(encoding='utf-8')
  policy=policy.replace('realtime.messages',b.SOURCE+'.mock_messages').replace('realtime.topic()',"current_setting('realtime.topic',true)").replace('public.app_users',b.SOURCE+'.app_users')
  with c.transaction():c.execute(policy)
  auth(c);c.execute('set role authenticated')
  for topic in ['mobile-verify-live:2026-12-11','mobile-monitor-live:2026-12-11']:
   c.execute("select set_config('realtime.topic',%s,false)",(topic,))
   assert c.execute(f'select count(*) from {b.SOURCE}.mock_messages').fetchone()[0]==1
  c.execute("select set_config('realtime.topic','other-private-channel',false)")
  assert c.execute(f'select count(*) from {b.SOURCE}.mock_messages').fetchone()[0]==0
  b.expect_error(lambda:c.execute(f"insert into {b.SOURCE}.mock_messages values('presence')"),'42501')
  c.execute('reset role')
  print('PASS role-specific observer policy admits only authorized read-only Presence on exact date topics',flush=True)
 finally:
  c.execute('reset role')
  c.execute(f'drop schema if exists {b.PRIVATE} cascade');c.execute(f'drop schema if exists {b.SOURCE} cascade');c.close()
if __name__=='__main__':main()
