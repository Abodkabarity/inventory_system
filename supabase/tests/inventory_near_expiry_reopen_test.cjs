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
    await db.exec(fs.readFileSync('supabase/migrations/20261207120000_near_expiry_scanner_period_permission.sql','utf8'));
    await db.exec(fs.readFileSync('supabase/migrations/20261208095515_inventory_near_expiry_reopen_month.sql','utf8'));

    const scalar=async (sql,params=[])=>Object.values((await db.query(sql,params)).rows[0])[0];
    const branch='Asharej Branch';
    const month=await scalar("select date_trunc('month',now() at time zone 'Asia/Dubai')::date::text");
    const branchActor='11111111-1111-1111-1111-111111111111';
    const inventoryActor='33333333-3333-3333-3333-333333333333';
    const storeActor='44444444-4444-4444-4444-444444444444';
    const inactiveActor='55555555-5555-5555-5555-555555555555';
    await db.exec(`insert into public.app_users values
      ('${inventoryActor}','inventory',null,true),('${storeActor}','store','Asharej Branch',true),
      ('${inactiveActor}','inventory',null,false);`);
    const actor=async id=>{await db.exec('reset role');await db.query("select set_config('test.uid',$1,false)",[id]);await db.exec('set role authenticated');};
    const rpc=async (action='load',payload={})=>scalar('select public.branch_near_expiry_workspace($1,$2,$3::jsonb)',[branch,action,JSON.stringify({month,...payload})]);
    const write=async(action,payload={})=>rpc(action,{revision:(await rpc()).revision,...payload});
    await actor(branchActor);
    await write('create_project',{name:'Original project'});
    let snap=await rpc();
    await write('add',{session_id:snap.projects[0].id,item_code:'P1',unit_type:'BOX',quantity:2,expiry_date:'2027-02-01'});
    await write('confirm'); snap=await rpc();
    assert.ok(snap.confirmed_at);
    assert.equal(snap.inventory_reopen_ready,true);
    const source=JSON.stringify([snap.projects,snap.rows]);
    const operation='abababab-abab-4bab-8bab-abababababab';
    const payload={month,operation_id:operation,revision:snap.revision,expected_confirmed_at:snap.confirmed_at,reason:'Branch needs to complete its checking.'};
    for(const id of [branchActor,storeActor,inactiveActor]){
      await actor(id);
      await assert.rejects(()=>rpc('inventory_reopen',payload),/Only an active Inventory/);
    }
    await actor(inventoryActor);
    await assert.rejects(()=>rpc('inventory_reopen',{...payload,reason:''}),/Enter a reason/);
    await assert.rejects(()=>rpc('inventory_reopen',{...payload,revision:snap.revision-1}),/status changed/);
    await assert.rejects(()=>rpc('inventory_reopen',{...payload,month:'2020-01-01'}),/Only the current month/);
    await assert.rejects(()=>rpc('inventory_reopen',{...payload,month:'2099-01-01'}),/Only the current month/);
    const result=await rpc('inventory_reopen',payload);
    assert.equal(result.ok,true);
    let reopened=await rpc();
    assert.equal(reopened.confirmed_at,null);
    assert.equal(reopened.revision,snap.revision+1);
    assert.equal(JSON.stringify([reopened.projects,reopened.rows]),source,'No source quantities/project/tombstone can change');
    assert.deepEqual(await rpc('inventory_reopen',payload),result,'Exact retry is idempotent');
    assert.equal((await rpc()).revision,reopened.revision);
    await assert.rejects(()=>rpc('inventory_reopen',{...payload,reason:'Different reason'}),/different changes/);
    await assert.rejects(()=>db.exec('select * from branch_near_expiry_private.operations'),/permission denied/);
    await assert.rejects(()=>db.query('select branch_near_expiry_private.inventory_reopen($1,$2::jsonb)',[branch,JSON.stringify(payload)]),/permission denied/);
    await actor(branchActor);
    await assert.rejects(()=>rpc('inventory_reopen',payload),/Only an active Inventory/,'Downgraded actor cannot replay an Inventory action');
    await write('update',{id:reopened.rows[0].id,quantity:3,expiry_date:'2027-02-01'});
    await write('confirm');
    const confirmedAgain=await rpc();
    assert.ok(confirmedAgain.confirmed_at);
    await actor(inventoryActor);
    await rpc('inventory_reopen',payload);
    assert.equal((await rpc()).confirmed_at,confirmedAgain.confirmed_at,'Old receipt must never undo a later confirmation');
    await assert.rejects(()=>rpc('inventory_reopen',{...payload,operation_id:'bcbcbcbc-bcbc-4cbc-8cbc-bcbcbcbcbcbc'}),/status changed/);
    assert.equal((await rpc('operation_status',{operation_id:operation})).committed,true);
    await db.exec('reset role');
    const audit=(await db.query("select * from branch_near_expiry_private.audit where action='inventory_reopen'")).rows;
    assert.equal(audit.length,1);
    assert.equal(audit[0].actor,inventoryActor);
    assert.ok(audit[0].before_data.confirmed_at);
    assert.equal(audit[0].after_data.reason,payload.reason);
    assert.deepEqual(await scalar("select reviewed from branch_near_expiry_private.months where branch_name=$1 and month=$2",[branch,month]),{});
    await db.exec('set role anon');
    await assert.rejects(()=>rpc('inventory_reopen',payload),/permission denied/);
    console.log('PASS: Inventory-only reopen, inactive/store/branch/anonymous denial, exact revision+confirmation fence, current month, immutable receipts, later confirmation protection, audit and unchanged source rows.');
  } finally { await db.close(); }
})().catch(e=>{console.error(e.stack || e.message,e.where || '');process.exitCode=1;});
