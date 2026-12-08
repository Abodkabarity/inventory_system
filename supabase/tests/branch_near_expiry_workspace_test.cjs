// Real isolated PostgreSQL (PGlite). Never connects to Supabase or source data.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {PGlite} = require(path.resolve('validation/stock_cache_sql_runtime/node_modules/@electric-sql/pglite'));

(async () => {
  const db = new PGlite();
  try {
    await db.exec(`
      create role anon; create role authenticated; create role service_role bypassrls;
      create schema auth;
      create function auth.uid() returns uuid language sql stable as
        $$select nullif(current_setting('test.uid',true),'')::uuid$$;
      create function auth.role() returns text language sql stable as
        $$select current_setting('test.role',true)$$;
      grant usage on schema auth to authenticated,anon,service_role;
      create table public.branches(branch_name text primary key,branch_group text,zone text);
      create table public.app_users(user_id uuid primary key,role text,branch_name text,is_active boolean);
      create function public.get_my_effective_zones() returns table(zone text) language sql as $$select 'A'::text$$;
      insert into public.branches values('Asharej Branch','71','A'),('NATIONAL','APG','B'),
        ('Ayla Branch','71','A'),('Zakher Branch','71','A'),('RAWDAH','APG','B');
      insert into public.app_users values
        ('11111111-1111-1111-1111-111111111111','branch','Asharej Branch',true),
        ('22222222-2222-2222-2222-222222222222','branch','NATIONAL',true);
      create table public.item_report_apg(item_code text primary key,item_name text,unit text,unit_type text,
        subunit text,subunit_count numeric,status text,is_block text);
      insert into public.item_report_apg values('P1','Test product','BOX','BOX','TABLET',10,'active','unchecked');
      set test.uid='11111111-1111-1111-1111-111111111111'; set test.role='authenticated';
    `);
    await db.exec(fs.readFileSync('supabase/migrations/20261013202906_stock_take_foundation.sql','utf8'));
    await db.exec(fs.readFileSync('local_development/branch_near_expiry/workspace.sql','utf8'));
    await db.exec(fs.readFileSync('supabase/migrations/20261130155140_branch_near_expiry_excel_and_save_recovery.sql','utf8'));
    await db.exec(fs.readFileSync('supabase/migrations/20261201160707_branch_near_expiry_project_removal.sql','utf8'));
    const scalar = async (sql,params=[]) => Object.values((await db.query(sql,params)).rows[0])[0];
    const rpc = async (action='load',payload={},branch='Asharej Branch') => scalar(
      'select public.branch_near_expiry_workspace($1,$2,$3::jsonb)',[branch,action,JSON.stringify(payload)]);
    const write = async (action,payload={}) => {
      const snapshot = await rpc();
      return rpc(action,{...payload,revision:snapshot.revision});
    };
    // Mobile writes session headers directly, unlike the definer workspace.
    // Reproduce the production failure before applying its narrow repair.
    const scannerProject='abababab-abab-4bab-8bab-abababababab';
    const scannerItem='acacacac-acac-4cac-8cac-acacacacacac';
    const insertScanner=() => db.query(`insert into public.stock_take_sessions
      (id,name,branch_name,source_branch_name,source_kind,created_by,status)
      values($1,'Scanner direct test','Asharej Branch','Asharej Branch','near_expiry',
      '11111111-1111-1111-1111-111111111111','draft')`,[scannerProject]);
    await db.exec('set role authenticated');
    await assert.rejects(insertScanner,/permission denied for function period/);
    await db.exec('reset role');
    await db.exec(fs.readFileSync('supabase/migrations/20261207120000_near_expiry_scanner_period_permission.sql','utf8'));
    assert.equal(await scalar("select has_function_privilege('anon','branch_near_expiry_private.period(timestamptz,timestamptz)','execute')"),false);
    await db.exec('set role authenticated');
    await insertScanner();
    await db.query(`insert into public.stock_take_near_expiry_items
      (id,session_id,item_code,unit_type,quantity,expiry_date)
      values($1,$2,'P1','BOX',2,'2027-02-01') on conflict(id) do update set quantity=excluded.quantity`,[scannerItem,scannerProject]);
    await db.query(`insert into public.stock_take_near_expiry_items
      (id,session_id,item_code,unit_type,quantity,expiry_date)
      values($1,$2,'P1','BOX',3,'2027-03-01') on conflict(id) do update
      set quantity=excluded.quantity,expiry_date=excluded.expiry_date`,[scannerItem,scannerProject]);
    assert.equal(Number(await scalar('select quantity from public.stock_take_near_expiry_items where id=$1',[scannerItem])),3);
    await db.query('update public.stock_take_near_expiry_items set deleted_at=now() where id=$1',[scannerItem]);
    await db.query("update public.stock_take_sessions set status='archived' where id=$1",[scannerProject]);
    await assert.rejects(()=>db.exec(`insert into public.stock_take_sessions(name,branch_name,source_kind,created_by)
      values('Wrong branch','NATIONAL','near_expiry','11111111-1111-1111-1111-111111111111')`),/row-level security/);
    await assert.rejects(()=>db.exec('select * from branch_near_expiry_private.project_removals'),/permission denied/);
    console.log('PASS: actual scanner INSERT/upsert/edit/delete/archive paths; narrow helper grant retains branch isolation and private tables.');
    await db.exec('set role authenticated');
    const empty = await rpc();
    assert.equal(empty.total,0);
    await assert.rejects(() => rpc('confirm',{revision:empty.revision}),/no entries/);
    await assert.rejects(() => rpc('load',{},'NATIONAL'),/access denied/);
    await write('create_project',{name:'Morning count'});
    await write('create_project',{name:'Evening count'});
    let snapshot = await rpc();
    const [one,two] = snapshot.projects.map(p=>p.id);
    const operation='12121212-1212-4212-8212-121212121212';
    const request={operation_id:operation,revision:snapshot.revision,session_id:one,item_code:'P1',unit_type:'BOX',quantity:2,expiry_date:'2027-11-01'};
    await rpc('add',request);
    await rpc('add',request);
    assert.equal((await rpc()).rows.find(r=>r.expiry_date==='2027-11-01').quantity,2,'identical retry must not add twice');
    assert.equal((await rpc('operation_status',{operation_id:operation})).committed,true);
    await assert.rejects(()=>rpc('add',{...request,quantity:3}),/different changes/);
    const recoveryRow=(await rpc()).rows.find(r=>r.expiry_date==='2027-11-01');
    await write('delete',{id:recoveryRow.id});
    await rpc('add',request);
    assert.equal((await rpc()).rows.some(r=>r.id===recoveryRow.id),false,'receipt replay does not resurrect deleted rows');
    await assert.rejects(()=>rpc('operation_status',{operation_id:operation},'NATIONAL'),/access denied/);
    await write('add',{session_id:one,item_code:'P1',unit_type:'BOX',quantity:2,expiry_date:'2027-02-14'});
    await write('add',{session_id:one,item_code:'P1',unit_type:'BOX',quantity:1,expiry_date:'2027-02-28'});
    assert.equal((await rpc()).rows[0].quantity,3,'same project scans increment the month/unit count');
    await write('add',{session_id:two,item_code:'P1',unit_type:'box',quantity:4,expiry_date:'2027-02-01'});
    const additionalUnit = {session_id:two,item_code:'P1',unit_type:'TABLET',quantity:9,expiry_date:'2027-02-01',require_new_unit:true};
    await write('add',additionalUnit);
    await assert.rejects(() => write('add',additionalUnit),/already has a count/);
    snapshot = await rpc();
    assert.equal(snapshot.total,3);
    assert.equal(snapshot.unresolved_duplicates,1,'different units do not become duplicates');
    const key=snapshot.rows.find(r=>r.unit_type==='BOX').duplicate_key;
    await assert.rejects(() => write('confirm'),/Review every duplicate/);
    await write('review',{key});
    assert.equal((await rpc()).unresolved_duplicates,0);
    const stale=(await rpc()).revision;
    const item=(await rpc()).rows.find(r=>r.unit_type==='BOX');
    // This is the exact ordinary upsert/update route used by the external scanner.
    await db.query('update public.stock_take_near_expiry_items set quantity=8 where id=$1',[item.id]);
    assert.equal((await rpc()).unresolved_duplicates,1,'scanner update invalidates previous review');
    await assert.rejects(() => rpc('confirm',{revision:stale}),/changed on another device/);
    await assert.rejects(() => write('add',{session_id:one,item_code:'P1',unit_type:'BAD',quantity:1,expiry_date:'2027-02-01'}),/valid product unit/);
    await assert.rejects(() => write('add',{session_id:one,item_code:'P1',unit_type:'BOX',quantity:'NaN',expiry_date:'2027-02-01'}),/finite quantity/);
    await write('merge',{key});
    snapshot=await rpc();
    assert.equal(snapshot.total,2);
    assert.equal(snapshot.unresolved_duplicates,0);
    assert.equal(snapshot.rows.find(r=>r.unit_type.toLowerCase()==='box').quantity,12,'merge sums compatible units only');
    assert.equal(snapshot.rows.find(r=>r.unit_type==='TABLET').quantity,9);
    await db.exec('reset role');
    const removed=await scalar("select id from public.stock_take_near_expiry_items where deleted_at is not null and metadata ? 'branch_review_removed'");
    await db.exec('set role authenticated');
    await assert.rejects(() => db.query('update public.stock_take_near_expiry_items set deleted_at=null where id=$1',[removed]),/removed during branch review/);
    const edit=snapshot.rows.find(r=>r.unit_type==='TABLET');
    await write('update',{id:edit.id,quantity:7,expiry_date:'2027-03-15'});
    await write('delete',{id:edit.id});
    assert.equal((await rpc()).total,1);
    // Bulk actions are transactional, scoped, and differ from summing merges.
    const insertTest = async (patch={}) => scalar(`insert into public.stock_take_near_expiry_items
      (session_id,item_code,item_name,barcode,unit_type,quantity,expiry_date)
      values($1,$2,$3,$4,$5,$6,$7) returning id`,
      [patch.session||one,patch.code||'DEX',patch.name||'Exact test',patch.barcode||'B1',patch.unit||'BOX',patch.qty||2,patch.expiry||'2027-05-01']);
    const identical = [await insertTest(),await insertTest({session:two}),await insertTest()];
    const variants = [await insertTest({qty:3}),await insertTest({barcode:'B2'}),
      await insertTest({name:'Other label'}),await insertTest({unit:'TABLET'}),await insertTest({expiry:'2027-06-01'})];
    const beforeBulk = await rpc();
    assert.equal(beforeBulk.excel_import_ready,true);
    const expected=(id)=>{const row=beforeBulk.rows.find(r=>r.id===id); return {
      expected_quantity:row.quantity, expected_expiry_date:row.expiry_date,expected_updated_at:row.updated_at};};
    const excelEdit={id:variants[0],excel_row:6,remove:false,quantity:7,expiry_date:'2027-09-01',...expected(variants[0])};
    const excelDelete={id:variants[1],excel_row:7,remove:true,...expected(variants[1])};
    await assert.rejects(() => write('import_excel',{changes:[excelEdit,{...excelDelete,id:'ffffffff-ffff-ffff-ffff-ffffffffffff'}]}),/Excel row 7/);
    assert.equal((await rpc()).rows.find(r=>r.id===excelEdit.id).quantity,3);
    await assert.rejects(() => write('import_excel',{changes:[excelEdit,{...excelEdit,excel_row:7}]}),/Excel row 7/);
    await assert.rejects(() => rpc('import_excel',{revision:beforeBulk.revision-1,changes:[excelEdit]}),/changed on another device/);
    await assert.rejects(() => write('import_excel',{changes:[excelEdit,{...excelDelete,remove:false,quantity:0,expiry_date:'2027-09-01'}]}),/Excel row 7/);
    await write('import_excel',{changes:[excelEdit,excelDelete]});
    const imported=await rpc();
    assert.equal(imported.rows.find(r=>r.id===excelEdit.id).quantity,7);
    assert.equal(imported.rows.find(r=>r.id===excelEdit.id).expiry_date,'2027-09-01');
    assert.equal(imported.rows.some(r=>r.id===excelDelete.id),false);
    const addOne={action:'add',excel_row:8,session_id:one,item_code:'P1',unit_type:'TABLET',quantity:3,expiry_date:'2027-10-01'};
    const importRequest={operation_id:'13131313-1313-4313-8313-131313131313',
      revision:imported.revision,changes:[addOne,{...addOne,excel_row:9,quantity:2}]};
    await rpc('import_excel',importRequest);
    await rpc('import_excel',importRequest);
    const addedRow=(await rpc()).rows.find(r=>r.expiry_date==='2027-10-01');
    assert.equal(addedRow.quantity,5,'Excel Add uses unit-safe increment once across retries');
    const rollbackRequest={operation_id:'14141414-1414-4414-8414-141414141414',
      revision:(await rpc()).revision,changes:[{...addOne,expiry_date:'2027-12-01'},{...addOne,excel_row:10,unit_type:'WRONG'}]};
    await assert.rejects(()=>rpc('import_excel',rollbackRequest),/Excel row 10/);
    assert.equal((await rpc()).rows.some(r=>r.expiry_date==='2027-12-01'),false,'invalid Add rolls back earlier valid Add');
    assert.equal((await rpc('operation_status',{operation_id:rollbackRequest.operation_id})).committed,false);
    // The unit editor reuses this installed atomic RPC: update BOX + add TABLET,
    // then amend both units/date or delete both. No new server function is needed.
    await db.exec('begin');
    try {
      const boxId=await insertTest({code:'P1',unit:'BOX',qty:1,expiry:'2027-11-01'});
      let unitsSnapshot=await rpc();
      let box=unitsSnapshot.rows.find(r=>r.id===boxId);
      const guarded=(r)=>({expected_quantity:r.quantity,expected_expiry_date:r.expiry_date,expected_updated_at:r.updated_at});
      const unitRequest={operation_id:'15151515-1515-4515-8515-151515151515',revision:unitsSnapshot.revision,changes:[
        {excel_row:6,action:'update',id:box.id,quantity:2,expiry_date:box.expiry_date,...guarded(box)},
        {excel_row:7,action:'add',session_id:one,item_code:'P1',unit_type:'TABLET',quantity:3,expiry_date:box.expiry_date},
      ]};
      await rpc('import_excel',unitRequest);
      await rpc('import_excel',unitRequest);
      let units=(await rpc()).rows.filter(r=>r.item_code==='P1' && r.expiry_date==='2027-11-01');
      assert.equal(units.length,2,'multiple units remain distinct source rows');
      assert.equal(units.find(r=>r.unit_type==='BOX').quantity,2);
      assert.equal(units.find(r=>r.unit_type==='TABLET').quantity,3,'retry does not add subunits twice');
      const moved=units.map((r,i)=>({excel_row:i+6,action:'update',id:r.id,quantity:r.quantity+1,expiry_date:'2027-12-01',...guarded(r)}));
      await db.exec('savepoint unit_conflict');
      await assert.rejects(()=>write('import_excel',{changes:[moved[0],{...moved[1],expected_quantity:999}]}),/changed on another device/);
      await db.exec('rollback to savepoint unit_conflict');
      assert.equal((await rpc()).rows.find(r=>r.id===moved[0].id).expiry_date,'2027-11-01','conflict in second unit leaves first untouched');
      await write('import_excel',{changes:moved});
      units=(await rpc()).rows.filter(r=>r.item_code==='P1' && r.expiry_date==='2027-12-01');
      assert.equal(units.length,2);
      await write('import_excel',{changes:units.map((r,i)=>({excel_row:i+6,action:'delete',id:r.id,...guarded(r)}))});
      assert.equal((await rpc()).rows.some(r=>units.some(u=>u.id===r.id)),false);
    } finally {
      await db.exec('rollback');
    }
    await write('delete',{id:addedRow.id});
    // Keep the original bulk-review fixture intact for the checks below.
    await write('update',{id:excelEdit.id,quantity:3,expiry_date:'2027-05-01'});
    variants[1]=await insertTest({barcode:'B2'});
    await assert.rejects(() => write('delete_selected',{ids:[identical[0],'ffffffff-ffff-ffff-ffff-ffffffffffff']}),/outside this branch/);
    assert.equal((await rpc()).total,beforeBulk.total,'invalid selected IDs roll back all deletes');
    await assert.rejects(() => write('merge_selected',{ids:[identical[0],variants[3]]}),/same product, unit and expiry/);
    await assert.rejects(() => write('delete_selected',{ids:[identical[0],identical[0]]}),/unique/);
    const staleBulk = (await rpc()).revision;
    await db.query('update public.stock_take_near_expiry_items set quantity=quantity where id=$1',[identical[0]]);
    await assert.rejects(() => rpc('remove_exact_duplicates',{revision:staleBulk}),/changed on another device/);
    const removedResult = await write('remove_exact_duplicates');
    assert.equal(removedResult.affected,2);
    let bulkSnapshot=await rpc();
    assert.equal(bulkSnapshot.total,beforeBulk.total-2);
    const exactSurvivors=bulkSnapshot.rows.filter(r=>identical.includes(r.id));
    assert.equal(exactSurvivors.length,1);
    assert.equal(exactSurvivors[0].quantity,2,'dedup retains quantity, never sums');
    for(const id of variants) assert.ok(bulkSnapshot.rows.some(r=>r.id===id),'nonidentical fields preserved');
    const survivorId=exactSurvivors[0].id;
    await assert.rejects(() => write('update',{id:survivorId,quantity:9,expiry_date:'2027-05-01',expected_quantity:99}),/changed on another device/);
    await write('merge_selected',{ids:[survivorId,variants[0]]});
    bulkSnapshot=await rpc();
    const merged=bulkSnapshot.rows.filter(r=>[survivorId,variants[0]].includes(r.id));
    assert.equal(merged.length,1);
    assert.equal(merged[0].quantity,5);
    assert.ok(bulkSnapshot.rows.some(r=>r.id===variants[1]&&r.quantity===2),'unselected compatible row stays unchanged');
    await write('delete_selected',{ids:bulkSnapshot.rows.filter(r=>r.item_code==='DEX').map(r=>r.id)});
    assert.equal((await rpc()).total,1);
    await db.exec('reset role');
    // Original project timestamps determine reporting month, not import time.
    await db.exec(`insert into public.stock_take_sessions(id,source_project_id,name,branch_name,source_kind,source_created_at)
      values('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','Previous month','Asharej Branch','near_expiry',date_trunc('month',now())-interval '1 month');
      insert into public.stock_take_near_expiry_items(session_id,item_code,item_name,unit_type,quantity,expiry_date)
      values('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','OLD','Older count','BOX',6,'2027-02-01');`);
    await db.exec('set role authenticated');
    assert.equal((await rpc()).total,1,'old imported project excluded from current month');
    const historical=await scalar("select (date_trunc('month',now() at time zone 'Asia/Dubai')-interval '1 month')::date::text");
    const historyWrite=async(action,payload={})=>{
      const h=await rpc('load',{month:historical});
      return rpc(action,{...payload,month:historical,revision:h.revision});
    };
    const oldId=(await rpc('load',{month:historical})).rows[0].id;
    await historyWrite('update',{id:oldId,quantity:8,expiry_date:'2027-04-01'});
    assert.equal((await rpc('load',{month:historical})).rows[0].quantity,8);
    const oldSession='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
    const extraOld=await scalar("insert into public.stock_take_near_expiry_items(session_id,item_code,item_name,unit_type,quantity,expiry_date) values($1,'OLD','Older count','BOX',8,'2027-04-01') returning id",[oldSession]);
    await historyWrite('remove_exact_duplicates');
    let hs=await rpc('load',{month:historical});
    assert.equal(hs.total,1);
    assert.equal(hs.rows[0].quantity,8);
    const mergeOld=await scalar("insert into public.stock_take_near_expiry_items(session_id,item_code,item_name,unit_type,quantity,expiry_date) values($1,'OLD','Older count','BOX',2,'2027-04-01') returning id",[oldSession]);
    await historyWrite('merge_selected',{ids:[hs.rows[0].id,mergeOld]});
    hs=await rpc('load',{month:historical});
    assert.equal(hs.rows[0].quantity,10);
    const currentId=(await rpc()).rows[0].id;
    await assert.rejects(()=>historyWrite('delete_selected',{ids:[hs.rows[0].id,currentId]}),/outside this branch/);
    await assert.rejects(()=>historyWrite('confirm'),/Only the current month/);
    await assert.rejects(()=>historyWrite('create_project',{name:'Backdated'}),/Only the current month/);
    await historyWrite('delete_selected',{ids:[hs.rows[0].id]});
    assert.equal((await rpc('load',{month:historical})).total,0);
    assert.equal((await rpc()).total,1,'historical actions never change current month');
    await db.exec('reset role');
    await db.query("update branch_near_expiry_private.months set confirmed_at=now() where branch_name='Asharej Branch' and month=$1",[historical]);
    await db.exec('set role authenticated');
    for(const action of ['update','delete','delete_selected','merge_selected','remove_exact_duplicates']) {
      await assert.rejects(()=>historyWrite(action,{id:oldId}),/permanently locked/,'confirmed historical months remain locked');
    }
    // The confirmation dialog uses the existing atomic edit transaction for
    // staged merges. A stale removed row must roll back the survivor update too.
    await write('add',{session_id:one,item_code:'P1',unit_type:'BOX',quantity:2,expiry_date:'2028-12-01'});
    await write('add',{session_id:two,item_code:'P1',unit_type:'BOX',quantity:3,expiry_date:'2028-12-01'});
    const beforeReview=await rpc();
    const reviewRows=beforeReview.rows.filter(r=>r.expiry_date==='2028-12-01').sort((a,b)=>a.id.localeCompare(b.id));
    assert.equal(reviewRows.length,2);
    const reviewChanges=reviewRows.map((row,index)=>({
      excel_row:index+6,id:row.id,action:index===0?'update':'delete',
      ...(index===0?{quantity:5,expiry_date:row.expiry_date}:{}),
      expected_quantity:row.quantity,expected_expiry_date:row.expiry_date,expected_updated_at:row.updated_at,
    }));
    await assert.rejects(()=>rpc('import_excel',{revision:beforeReview.revision,
      changes:[reviewChanges[0],{...reviewChanges[1],expected_quantity:999}]}),/changed on another device/);
    assert.deepEqual((await rpc()).rows.filter(r=>r.expiry_date==='2028-12-01').map(r=>r.quantity).sort(),[2,3]);
    const reviewOperation='16161616-1616-4616-8616-161616161616';
    const reviewPayload={revision:beforeReview.revision,operation_id:reviewOperation,
      source:'duplicate_confirmation_review',changes:reviewChanges};
    await rpc('import_excel',reviewPayload);
    await rpc('import_excel',reviewPayload);
    const afterReview=(await rpc()).rows.filter(r=>r.expiry_date==='2028-12-01');
    assert.equal(afterReview.length,1);
    assert.equal(afterReview[0].quantity,5,'replaying a saved staged merge must not add its quantities twice');
    assert.equal((await rpc('operation_status',{operation_id:reviewOperation})).committed,true);

    // Archive/unarchive and project metadata changes invalidate a pending review.
    const rev=(await rpc()).revision;
    await db.query("update public.stock_take_sessions set name='Updated project' where id=$1",[one]);
    await assert.rejects(() => rpc('confirm',{revision:rev}),/changed on another device/);
    await write('confirm');
    snapshot=await rpc();
    assert.ok(snapshot.confirmed_at);
    await assert.rejects(()=>db.exec(`insert into public.stock_take_sessions(name,branch_name,source_kind,created_by)
      values('Locked scanner','Asharej Branch','near_expiry','11111111-1111-1111-1111-111111111111')`),/permanently locked/);
    const locked=snapshot.rows[0];
    for(const action of ['update','delete','merge','review','add','create_project','confirm','delete_selected','merge_selected','remove_exact_duplicates']) {
      await assert.rejects(() => write(action,{id:locked.id}),/permanently locked/,`RPC ${action} rejects confirmed month`);
    }
    await assert.rejects(() => db.query('update public.stock_take_near_expiry_items set quantity=99 where id=$1',[locked.id]),/permanently locked/);
    await assert.rejects(() => db.query("insert into public.stock_take_near_expiry_items(session_id,item_code,unit_type,quantity,expiry_date) values($1,'NEW','BOX',1,'2027-02-01')",[one]),/permanently locked/);
    for(const patch of ["status='archived'","source_kind='stock_count'","branch_name='NATIONAL'","source_created_at=now()-interval '2 months'"]) {
      await assert.rejects(() => db.query(`update public.stock_take_sessions set ${patch} where id=$1`,[one]),/permanently locked/);
    }
    await db.exec('reset role');
    await assert.rejects(() => db.query('delete from public.stock_take_near_expiry_items where id=$1',[locked.id]),/permanently locked/,'privileged delete also locked');
    await assert.rejects(() => db.query('delete from public.stock_take_sessions where id=$1',[one]),/permanently locked/);
    assert.ok(await scalar('select count(*) from branch_near_expiry_private.audit')>5);
    await db.exec('set role authenticated');
    await assert.rejects(() => db.exec('update branch_near_expiry_private.months set confirmed_at=null'),/permission denied/);
    await db.exec('reset role');
    await assert.rejects(() => db.exec(`insert into public.stock_take_sessions(name,source_project_id,source_branch_name,source_kind)
      values('Alias bypass','dddddddd-dddd-dddd-dddd-dddddddddddd','71 Asharej','near_expiry')`),/permanently locked/);
    await db.exec(`insert into public.stock_take_sessions(id,name,branch_name,source_kind)
      values('cccccccc-cccc-cccc-cccc-cccccccccccc','Large count','NATIONAL','near_expiry');
      insert into public.stock_take_near_expiry_items(session_id,item_code,unit_type,quantity,expiry_date)
      select 'cccccccc-cccc-cccc-cccc-cccccccccccc','BULK-'||i,'BOX',1,'2027-01-01' from generate_series(1,5001) i;
      set test.uid='22222222-2222-2222-2222-222222222222'; set role authenticated;`);
    const firstPage=await rpc('load',{limit:5000},'NATIONAL');
    const lastPage=await rpc('load',{offset:5000,limit:5000},'NATIONAL');
    assert.equal(firstPage.total,5001);
    assert.equal(firstPage.rows.length,5000);
    assert.equal(lastPage.rows.length,1);
    assert.equal(firstPage.revision,lastPage.revision);
    assert.equal(new Set([...firstPage.rows,...lastPage.rows].map(r=>r.id)).size,5001);
    const bulkEdits=firstPage.rows.slice(0,4000).map((r,i)=>({
      id:r.id, excel_row:i+6, action:'update',quantity:2,expiry_date:r.expiry_date,
      expected_quantity:r.quantity,expected_expiry_date:r.expiry_date,expected_updated_at:r.updated_at,
    }));
    const started=Date.now();
    await rpc('import_excel',{revision:firstPage.revision,changes:bulkEdits},'NATIONAL');
    assert.equal((await rpc('load',{},'NATIONAL')).rows.filter(r=>r.quantity===2).length,4000);
    console.log('4,000-row atomic import took '+(Date.now()-started)+' ms in isolated PostgreSQL.');
    await assert.rejects(() => rpc('load',{limit:5001},'NATIONAL'),/Invalid page size/);
    await db.exec('reset role; set role anon');
    await assert.rejects(() => rpc(),/permission denied/);
    console.log('PASS: branch isolation, month scope, unit-safe duplicates, scan increments, edit/delete/merge audit, stale revisions, offline tombstones, alias bypass protection, 5001-row pagination, confirmation and all write-path locks.');
  } finally { await db.close(); }
})().catch(e=>{console.error(e.stack || e.message, e.where || '');process.exitCode=1;});
