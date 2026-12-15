"""Fast isolated real SQL tests for whole-box planning/materialization/retained reuse."""
import re,uuid,json
from pathlib import Path
import batch_reservations_db_test as b
M=b.ROOT/'supabase/migrations/20261215094539_whole_box_batch_allocations.sql'
def main():
 s='whole_boxes_'+uuid.uuid4().hex[:12];c=b.connect()
 try:
  c.execute(f'create schema {s}')
  for t in['lines','allocations','store_retained_allocations','category_claims','events']:
   c.execute(f'create table {s}.{t}(like mobile_picking_private.{t} including all)')
  c.execute(f'create table {s}.stk_ledger_batch(company text,report_branch_id int,branch_name text,report_date date,item_code text,item_name text,batch_no text,expiry_date date,actual_qty numeric,source_row_no int)')
  c.execute(f"create function {s}.retained_for_line(uuid,date)returns boolean language sql as 'select true'")
  c.execute(f"create function {s}.require_cycle_ledger()returns table(report_date date,source_hash text)language sql as 'select current_date,repeat(''a'',64)'")
  c.execute(f"create function {s}.line_json(uuid)returns jsonb language sql as 'select to_jsonb(l)from {s}.lines l where id=$1'")
  sql=M.read_text(encoding='utf-8').replace('mobile_picking_private',s).replace('public.stk_ledger_batch',s+'.stk_ledger_batch')
  table=sql[sql.index(f'create table {s}.whole_shared_batches'):sql.index(f'alter table {s}.whole_shared_batches')];c.execute(table)
  needed=['reuse_mobile_batches','whole_line_budget','plan_shared_preparation','shared_preparation_remaining','use_shared_preparation','offline_update_payload']
  for n in needed:
   match=re.search(r'create(?: or replace)? function '+s+r'\.'+n+r'\(.*?\$\$;',sql,re.S|re.I);assert match,n;c.execute(match.group())
  user,claim,client=[uuid.uuid4()for _ in range(3)];lid=uuid.uuid4()
  c.execute("select set_config('request.jwt.claim.sub',%s,false)",(str(user),))
  c.execute(f"insert into {s}.lines(id,branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,status,qty)values(%s,'TEST',current_date,'Medicine','P',%s,'Tester',3,'reserved',0)",(lid,user))
  c.execute(f"insert into {s}.category_claims(branch,movement_date,category,claim_id,owner_id,client_id,picker_name,active,offline_pinned,lease_until)values('TEST',current_date,'Medicine',%s,%s,%s,'Tester',true,true,now())",(claim,user,client))
  for i,(batch,qty)in enumerate([('TINY1',0.6),('TINY2',0.6),('WHOLE1',1.6),('WHOLE2',1.6)]):
   c.execute(f"insert into {s}.stk_ledger_batch(company,report_branch_id,branch_name,report_date,item_code,item_name,batch_no,expiry_date,actual_qty,source_row_no)values('APG',68,'STORE',current_date,'P','Synthetic product',%s,current_date+30,%s,%s)",(batch,qty,i+1))
  q=f"select {s}.plan_shared_preparation('TEST',current_date,'Medicine',%s)";c.execute(q,(claim,))
  plans=c.execute(f'select batch_no,qty from {s}.whole_shared_batches order by batch_no').fetchall();assert plans==[('WHOLE1',1),('WHOLE2',1)],plans
  c.execute(q,(claim,));assert c.execute(f'select count(*)from {s}.whole_shared_batches').fetchone()[0]==2
  payload=c.execute(f"select {s}.offline_update_payload('TEST',current_date,'Medicine')").fetchone()[0];assert payload['budgets']['P']['qty']==2,payload
  c.execute(f'select {s}.use_shared_preparation(%s,%s,2)',(lid,claim));c.execute(f'select {s}.use_shared_preparation(%s,%s,2)',(lid,claim))
  assert c.execute(f'select sum(qty),count(*)from {s}.allocations').fetchone()==(2,2)
  assert c.execute(f'select sum(used_qty)from {s}.whole_shared_batches').fetchone()[0]==2
  print('PASS shared multi-batch plans skip subunit stock, cap each real batch, repeat download/use idempotent, no double materialization',flush=True)
  # Same claim: legacy reserved fractions normalize only when actual whole Qty is saved.
  c.execute(f'delete from {s}.allocations');c.execute(f'delete from {s}.whole_shared_batches')
  c.execute(f"update {s}.stk_ledger_batch set actual_qty=case when batch_no='WHOLE1'then 4.5 else 0 end")
  c.execute(f"insert into {s}.allocations values(%s,'P','TINY1',current_date+30,0.4),(%s,'P','WHOLE1',current_date+30,2.6)",(lid,lid));c.execute(f'update {s}.lines set qty=3')
  c.execute(q,(claim,));c.execute(f'select {s}.use_shared_preparation(%s,%s,3)',(lid,claim))
  assert c.execute(f'select batch_no,qty from {s}.allocations').fetchall()==[('WHOLE1',3)]
  assert c.execute(f"select count(*)from {s}.events where action='whole_box_plan'").fetchone()[0]==1
  print('PASS legacy untouched tails get audited whole replacement with identical total, without revision changes',flush=True)
  c.execute(f'delete from {s}.allocations');c.execute(f"insert into {s}.store_retained_allocations(line_id,item_code,batch_no,held_cycle,qty)values(%s,'P','SAME',current_date,0.6),(%s,'P','SAME',current_date-1,0.6)",(lid,lid))
  assert c.execute(f"select {s}.reuse_mobile_batches(%s,'P',1)",(lid,)).fetchone()[0]==0
  assert c.execute(f'select qty from {s}.allocations').fetchone()[0]==1
  assert str(c.execute(f'select sum(qty)from {s}.store_retained_allocations').fetchone()[0])=='0.2'
  print('PASS same-batch exact retained backing consumes 1 and preserves 0.2 without rounding',flush=True)
 finally:c.execute(f'drop schema if exists {s}cascade');c.close()
if __name__=='__main__':main()
