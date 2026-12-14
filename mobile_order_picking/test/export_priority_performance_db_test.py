"""279-product/2-section full export and timeout paths, disposable schemas only."""
import json,time,uuid
from decimal import Decimal
import batch_reservations_db_test as b
import store_monitor_db_test as sm
import background_reservations_db_test as bg
import export_priority_db_test as priority
import export_batch_refresh_db_test as batches
from category_handoff_db_test import auth,CLIENT_B
from psycopg.types.json import Jsonb

OUT=b.ROOT/'outputs/export_priority_20261214'

def export(c):return batches.export(c,'PERF_TO','Both')

def main():
 OUT.mkdir(parents=True,exist_ok=True)
 (OUT/'performance_fixture.json').write_text(json.dumps({'source':b.SOURCE,'private':b.PRIVATE}),encoding='utf-8')
 print('Disposable performance fixture:',b.SOURCE,flush=True)
 c=b.connect()
 try:
  priority.prepare_fixture(c)
  with c.transaction():sm.install(c,priority.MIGRATION)
  with c.transaction():
   c.execute("set local mobile_picking.background_refresh='deferred'")
   c.execute(f"create index if not exists perf_order_lookup on {b.SOURCE}.daily_order(branch,run_date,item_code);create index if not exists perf_movement_lookup on {b.SOURCE}.product_movement_history(branch,movement_date,movement_type,item_code)")
   c.execute(f"insert into {b.SOURCE}.branches(branch_name,branch_group,is_active)values('PERF_TO','TEST',true),('PERF_FROM','TEST',true)")
   c.execute(f"insert into {b.SOURCE}.order_submissions(branch_name,run_date,status)values('PERF_TO',(now()at time zone 'Asia/Dubai')::date,'submitted'),('PERF_FROM',(now()at time zone 'Asia/Dubai')::date,'submitted')")
   c.execute(f"""insert into {b.SOURCE}.product_movement_history(branch,movement_date,item_code,item_name,movement_type,qty,store_item_classifications)
    select branch,(now()at time zone 'Asia/Dubai')::date,'LOAD'||lpad(i::text,4,'0'),'Performance product '||i,'daily_order',
     case when branch='PERF_TO'then 2 else 1 end,case when i<=118 then 'General'else '01Medicine'end
    from generate_series(1,279)i cross join(values('PERF_TO'),('PERF_FROM'))v(branch)""")
   c.execute(f"""insert into {b.SOURCE}.daily_order(branch,run_date,item_code,item_name,barcode,store_item_classifications,supplier,category)
    select branch,movement_date,item_code,item_name,item_code,store_item_classifications,'Test supplier','Test category'
     from {b.SOURCE}.product_movement_history where branch in('PERF_TO','PERF_FROM')""")
   c.execute(f"""insert into {b.SOURCE}.stk_ledger_batch(company,report_branch_id,branch_name,report_date,item_code,batch_no,expiry_date,actual_qty,source_file_sha256,imported_at,source_row_no)
    select 'APG',68,'STORE',(now()at time zone 'Asia/Dubai')::date,'LOAD'||lpad(i::text,4,'0'),'BATCH',(now()at time zone 'Asia/Dubai')::date+90,3,repeat('a',64),now(),10000+i from generate_series(1,279)i""")
   c.execute(f"""insert into {b.SOURCE}.mobile_order_pick_sessions(branch,movement_date,picker_name,category,status)
    values('PERF_TO',(now()at time zone 'Asia/Dubai')::date,'Performance preparer','General','completed'),
    ('PERF_TO',(now()at time zone 'Asia/Dubai')::date,'Performance preparer','Medicine','completed')""")
   c.execute(f"""insert into {b.SOURCE}.mobile_order_pick_results(session_id,branch,movement_date,category,picker_name,item_code,item_name,expected_qty,picked_qty,scanned_barcode,is_matched,product_movement_id,source_id,item_barcode)
    select s.id,m.branch,m.movement_date,s.category,'Performance preparer',m.item_code,m.item_name,2,2,m.item_code,true,m.id,m.source_id,m.item_code
    from {b.SOURCE}.product_movement_history m join {b.SOURCE}.mobile_order_pick_sessions s on s.branch=m.branch and s.category=case when m.store_item_classifications='General'then 'General'else 'Medicine'end where m.branch='PERF_TO'""")
   c.execute(f"""insert into {b.PRIVATE}.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,qty,status,scanned_barcode,result_id,handled_at,prepared_by)
    select r.branch,r.movement_date,r.category,r.item_code,%s,'Performance preparer',2,2,'submitted',r.item_code,r.id,now(),'Performance preparer'
    from {b.SOURCE}.mobile_order_pick_results r where r.branch='PERF_TO'""",(b.USER_A,))
   c.execute(f"""insert into {b.PRIVATE}.lines(branch,movement_date,category,item_code,owner_id,picker_name,expected_qty,qty,status,offline_prefetched)
    select branch,movement_date,case when store_item_classifications='General'then 'General'else 'Medicine'end,item_code,
    '00000000-0000-0000-0000-000000000000','Order reservation',1,1,'reserved',true
    from {b.SOURCE}.product_movement_history where branch='PERF_FROM'""")
   c.execute(f"""insert into {b.PRIVATE}.allocations(line_id,item_code,batch_no,expiry_date,qty)
    select id,item_code,'BATCH',(now()at time zone 'Asia/Dubai')::date+90,qty from {b.PRIVATE}.lines where branch in('PERF_TO','PERF_FROM')""")
  batches.publish(c,'b')
  c.execute(f"select {b.PRIVATE}.refresh_monitor('PERF_TO',(now()at time zone 'Asia/Dubai')::date),{b.PRIVATE}.refresh_monitor('PERF_FROM',(now()at time zone 'Asia/Dubai')::date)")
  c.execute(f"select {b.PRIVATE}.refresh_completion('PERF_TO',(now()at time zone 'Asia/Dubai')::date,'Performance preparer')")
  # Metadata for this set-based fixture: all matching allocations already exist.
  c.execute(f"""insert into {b.PRIVATE}.reservation_jobs(branch,movement_date,category,generation,status,processed)
   select branch,(now()at time zone 'Asia/Dubai')::date,category,p.generation,'done',case when category='General'then 118 else 161 end
   from(values('PERF_TO'),('PERF_FROM'))b(branch)cross join(values('General'),('Medicine'))s(category)cross join {b.PRIVATE}.ledger_publication p where p.singleton""")
  c.execute(f'delete from {b.PRIVATE}.reservation_signals')
  for category,indices in [('General',range(1,119)),('Medicine',range(119,280))]:
   v=c.execute(f"select {b.SOURCE}.mobile_verify('claim','PERF_TO',(now()at time zone 'Asia/Dubai')::date,%s,'Performance verifier',%s)",(category,CLIENT_B)).fetchone()[0]
   counts=[dict(item_code='LOAD'+str(i).zfill(4),qty=2,barcode='LOAD'+str(i).zfill(4))for i in indices]
   c.execute(f"select {b.SOURCE}.mobile_verify('finish','PERF_TO',(now()at time zone 'Asia/Dubai')::date,%s,'Performance verifier',%s,%s,%s,%s,%s)",(category,CLIENT_B,v['claim_id'],v['generation'],str(uuid.uuid4()),Jsonb(counts)))
  c.execute(f"update {b.SOURCE}.stk_ledger_batch set actual_qty=2 where item_code like 'LOAD%'")
  batches.publish(c,'c')
  print('279 positive products / General 118 + Medicine 161 ready; every SKU needs priority over a donor.',flush=True)
  # Force the same cancellation condition after the first real donor mutation.
  sig=f'{b.PRIVATE}.reclaim_export_batch(uuid,text,text,numeric,date,bigint[])'
  definition=c.execute('select pg_get_functiondef(%s::regprocedure)',(sig,)).fetchone()[0]
  patched=definition.replace('changed:=array_append(changed,l.id);',"raise query_canceled using message='Synthetic timeout after donor mutation';")
  assert patched!=definition
  c.execute(patched)
  before=c.execute(f"select sum(qty)from {b.PRIVATE}.lines where branch='PERF_FROM'").fetchone()[0]
  try: export(c)
  except Exception as e:assert e.sqlstate=='PT409'and 'No partial transfer was saved'in str(e)
  else:raise AssertionError('Synthetic cancellation not rejected')
  assert c.execute(f"select sum(qty)from {b.PRIVATE}.lines where branch='PERF_FROM'").fetchone()[0]==before
  assert not c.execute(f"select 1 from {b.PRIVATE}.events where action='export_priority_release'").fetchone()
  c.execute(definition)
  # A real lock wait uses the bounded friendly error and leaves no mutation.
  with b.connect()as blocked:
   with blocked.transaction():
    blocked.execute("select pg_advisory_xact_lock(hashtextextended('mobile_pick:APG:68:LOAD0001',0))")
    started=time.perf_counter()
    try:export(c)
    except Exception as e:assert e.sqlstate=='PT409'and 'Stock is busy'in str(e)
    else:raise AssertionError('Locked SKU accepted')
    lock_seconds=time.perf_counter()-started
    assert lock_seconds<8
  started=time.perf_counter();data=export(c);first=time.perf_counter()-started
  assert len(data['rows'])==279 and all(r['batch_no']=='BATCH'and r['batch_qty']==2 for r in data['rows'])
  assert c.execute(f"select sum(qty)from {b.PRIVATE}.lines where branch='PERF_FROM'").fetchone()[0]==0
  assert c.execute(f"select count(*)from {b.PRIVATE}.events where action='export_priority_release'").fetchone()[0]==279
  started=time.perf_counter();again=export(c);repeat=time.perf_counter()-started
  assert again==data
  assert c.execute(f"select count(*)from {b.PRIVATE}.events where action='export_priority_release'").fetchone()[0]==279
  assert c.execute("select current_setting('mobile_picking.background_refresh',true)").fetchone()[0]!='deferred'
  result={'products':279,'sections':{'General':118,'Medicine':161},'donations':279,'first_export_seconds':round(first,3),
   'repeat_export_seconds':round(repeat,3),'busy_lock_failure_seconds':round(lock_seconds,3),'timeout_after_mutation_rolled_back':True,
   'same_six_column_rows':True,'no_duplicate_donations':True}
  (OUT/'performance.json').write_text(json.dumps(result,indent=2),encoding='utf-8')
  (OUT/'performance_export.json').write_text(json.dumps(data,indent=2),encoding='utf-8')
  print(json.dumps(result,indent=2),flush=True)
 finally:
  if c.closed:c=b.connect()
  c.execute('reset role');c.execute(f'drop schema if exists {b.PRIVATE}cascade;drop schema if exists {b.SOURCE}cascade');c.close()
  print('Disposable performance fixture removed.',flush=True)
if __name__=='__main__':main()
