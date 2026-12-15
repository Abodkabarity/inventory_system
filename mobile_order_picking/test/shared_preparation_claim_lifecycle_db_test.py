"""Reproduce rotating-claim FK failure in a disposable schema, never live claims."""
import json, uuid
import batch_reservations_db_test as b
BASE=b.ROOT/'supabase/migrations/20261215070409_shared_preparation_batch_capacity.sql'
FIX=b.ROOT/'supabase/migrations/20261215073021_shared_preparation_claim_lifecycle_fix.sql'

def main():
 schema='shared_claim_test_'+uuid.uuid4().hex[:12]
 c=b.connect()
 try:
  c.execute(f'create schema {schema}')
  c.execute(f'create table {schema}.category_claims(claim_id uuid unique,active boolean,offline_pinned boolean)')
  c.execute(f'create table {schema}.lines(id uuid primary key)')
  sql=BASE.read_text(encoding='utf-8')
  definition=sql[sql.index('create table '):sql.index('alter table mobile_picking_private.shared_preparation_capacity enable')]
  c.execute(definition.replace('mobile_picking_private',schema))
  old,new,line=uuid.uuid4(),uuid.uuid4(),uuid.uuid4()
  c.execute(f'insert into {schema}.category_claims values(%s,true,true)',(old,))
  c.execute(f'insert into {schema}.lines values(%s)',(line,))
  c.execute(f"insert into {schema}.shared_preparation_capacity(line_id,claim_id,batch_no,report_date,source_hash,qty)values(%s,%s,'REAL',current_date,repeat('a',64),1)",(line,old))
  try:c.execute(f'update {schema}.category_claims set claim_id=%s where claim_id=%s',(new,old))
  except Exception as e:assert e.sqlstate=='23503'
  else:raise AssertionError('Original FK failure was not reproduced')
  before=c.execute(f'select to_jsonb(s)from {schema}.shared_preparation_capacity s').fetchall()
  with c.transaction():c.execute(FIX.read_text(encoding='utf-8').replace('mobile_picking_private',schema))
  c.execute(f'update {schema}.category_claims set claim_id=%s where claim_id=%s',(new,old))
  assert c.execute(f'select to_jsonb(s)from {schema}.shared_preparation_capacity s').fetchall()==before
  assert c.execute(f'select count(*)from {schema}.shared_preparation_capacity s join {schema}.category_claims c on c.claim_id=s.claim_id and c.active and c.offline_pinned').fetchone()[0]==0
  c.execute(f'delete from {schema}.category_claims where claim_id=%s',(new,))
  assert c.execute(f'select to_jsonb(s)from {schema}.shared_preparation_capacity s').fetchall()==before
  print('PASS old 23503 reproduced; rotation/deletion succeed; old evidence remains fenced and unchanged')
 finally:
  c.execute(f'drop schema if exists {schema}cascade');c.close()
if __name__=='__main__':main()
