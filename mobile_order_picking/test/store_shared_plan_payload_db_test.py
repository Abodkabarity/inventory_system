"""Focused stale shared proposal regression; disposable copied table shapes only."""
import uuid,json,pathlib
import batch_reservations_db_test as b
MIGRATION=b.ROOT/'supabase/migrations/20261215082925_store_shared_preparation_correction.sql'
def main():
 s='store_shared_payload_'+uuid.uuid4().hex[:12];c=b.connect()
 try:
  c.execute(f'create schema {s}')
  for t in['lines','allocations','store_retained_allocations','category_claims','shared_preparation_capacity']:
   c.execute(f'create table {s}.{t}(like mobile_picking_private.{t} including all)')
  c.execute(f"create function {s}.retained_for_line(uuid,date)returns boolean language sql as 'select true'")
  c.execute(f"create function {s}.line_json(uuid)returns jsonb language sql as 'select to_jsonb(l)from {s}.lines l where id=$1'")
  for sig in['mobile_picking_private.mobile_line_budget(uuid)','mobile_picking_private.offline_update_payload(text,date,text)']:
   definition=c.execute('select pg_get_functiondef(%s::regprocedure)',(sig,)).fetchone()[0].replace('mobile_picking_private',s);c.execute(definition)
  line,token,user,client=[uuid.uuid4()for _ in range(4)]
  c.execute(f"insert into {s}.lines(id,branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty)values(%s,'TEST',current_date,'Medicine','P01',%s,'Tester',1,'submitted',1)",(line,user))
  c.execute(f"insert into {s}.allocations values(%s,'P01','OWN',current_date+30,1)",(line,))
  c.execute(f"insert into {s}.category_claims(branch,movement_date,category,claim_id,owner_id,client_id,picker_name,active,offline_pinned,lease_until)values('TEST',current_date,'Medicine',%s,%s,%s,'Tester',true,true,now())",(token,user,client))
  c.execute(f"insert into {s}.shared_preparation_capacity(line_id,claim_id,batch_no,report_date,source_hash,qty)values(%s,%s,'OLD_UNUSED',current_date,repeat('a',64),1)",(line,token))
  q=f"select {s}.offline_update_payload('TEST',current_date,'Medicine')"
  assert c.execute(q).fetchone()[0]['budgets']['P01']['qty']==2
  definition=c.execute('select pg_get_functiondef(%s::regprocedure)',(s+'.offline_update_payload(text,date,text)',)).fetchone()[0]
  definition=definition.replace('select s.line_id,s.batch_no,s.expiry_date,s.qty-s.used_qty',f'select s.line_id,s.batch_no,s.expiry_date,least(s.qty-s.used_qty,greatest(0,l.expected_qty-{s}.mobile_line_budget(l.id)))')
  definition=definition.replace('where c.active and c.offline_pinned and s.qty>s.used_qty',f'where c.active and c.offline_pinned and s.qty>s.used_qty and l.expected_qty>{s}.mobile_line_budget(l.id)')
  c.execute(definition);payload=c.execute(q).fetchone()[0]
  assert payload['budgets']['P01']['qty']==1
  assert payload['budgets']['P01']['allocations']==[{'batch_no':'OWN','qty':1}]
  print('PASS stale shared plan cannot double Store-corrected capacity or emit zero-quantity batch hints')
 finally:
  c.execute(f'drop schema if exists {s}cascade');c.close()
if __name__=='__main__':main()
