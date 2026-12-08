// Isolated PostgreSQL regression. No remote database or real user rows.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {PGlite} = require(path.resolve('validation/stock_cache_sql_runtime/node_modules/@electric-sql/pglite'));
let stage='setup';
(async()=>{
  const db=new PGlite();
  try {
    await db.exec(`
      create role anon; create role authenticated; create role service_role bypassrls;
      create schema auth;
      create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
      create function auth.role() returns text language sql stable as $$select current_setting('test.role',true)$$;
      grant usage on schema auth to authenticated,anon,service_role;
      create table public.branches(branch_name text primary key,branch_group text,zone text);
      create table public.app_users(user_id uuid primary key,role text,branch_name text,is_active boolean);
      create function public.get_my_effective_zones() returns table(zone text) language sql as $$select 'A'::text$$;
      insert into public.branches values('Asharej Branch','71','A'),('NATIONAL','APG','B'),
        ('Ayla Branch','71','A'),('Zakher Branch','71','A'),('RAWDAH','APG','B');
      insert into public.app_users values
        ('11111111-1111-1111-1111-111111111111','branch','Asharej Branch',true),
        ('22222222-2222-2222-2222-222222222222','branch','NATIONAL',true),
        ('33333333-3333-3333-3333-333333333333','branch','Asharej Branch',true),
        ('44444444-4444-4444-4444-444444444444','branch','Asharej Branch',false);
      create table public.item_report_apg(item_code text primary key,item_name text,unit text,unit_type text,
        subunit text,subunit_count numeric,status text,is_block text);
      insert into public.item_report_apg values('P1','Product one','BOX','BOX','STRIP',3,'active','unchecked'),
        ('P2','Product two','BOX','BOX',null,0,'active','unchecked');
      set test.uid='11111111-1111-1111-1111-111111111111'; set test.role='authenticated';
    `);
    for(const file of [
      'supabase/migrations/20261013202906_stock_take_foundation.sql',
      'local_development/branch_near_expiry/workspace.sql',
      'supabase/migrations/20261130155140_branch_near_expiry_excel_and_save_recovery.sql',
      'supabase/migrations/20261201160707_branch_near_expiry_project_removal.sql',
    ]) await db.exec(fs.readFileSync(file,'utf8'));
    const scalar=async(sql,params=[])=>Object.values((await db.query(sql,params)).rows[0])[0];
    const rpc=(action='load',payload={},branch='Asharej Branch')=>scalar(
      'select public.branch_near_expiry_workspace($1,$2,$3::jsonb)',[branch,action,JSON.stringify(payload)]);
    const write=async(action,payload={},branch='Asharej Branch')=>{
      const s=await rpc('load',{month:payload.month},branch);
      return rpc(action,{...payload,revision:s.revision},branch);
    };
    const actor=async(id)=>db.query("select set_config('test.uid',$1,false)",[`${id}${id}${id}${id}${id}${id}${id}${id}-${id}${id}${id}${id}-${id}${id}${id}${id}-${id}${id}${id}${id}-${id}${id}${id}${id}${id}${id}${id}${id}${id}${id}${id}${id}`]);
    await db.exec('set role authenticated');
    assert.equal((await rpc()).project_delete_ready,true);
    await write('create_project',{name:'Delete me'});
    await write('create_project',{name:'Keep me'});
    let s=await rpc();
    const month=s.month;
    const first=s.projects.find(p=>p.name==='Delete me').id;
    const other=s.projects.find(p=>p.name==='Keep me').id;
    const add=(session,item,unit,quantity,expiry='2027-02-01')=>write('add',{
      session_id:session,item_code:item,unit_type:unit,quantity,expiry_date:expiry});
    await add(first,'P1','BOX',1); await add(first,'P1','STRIP',2);
    await add(first,'P2','BOX',4); await add(other,'P1','BOX',2);
    await add(first,'P2','BOX',5,'2027-03-01');
    const alreadyRemoved=(await rpc()).rows.find(r=>r.expiry_date==='2027-03-01').id;
    await write('delete',{id:alreadyRemoved});
    s=await rpc();
    const project=s.projects.find(p=>p.id===first);
    const oldRevision=s.revision;
    await add(first,'P2','BOX',1);
    await assert.rejects(()=>rpc('delete_project',{id:first,expected_updated_at:project.updated_at,revision:oldRevision}),/changed on another device/);
    await assert.rejects(()=>write('delete_project',{id:first,expected_updated_at:'2000-01-01'}),/changed on another device/);
    await db.exec('reset role');
    await db.query("update public.stock_take_sessions set status='submitted' where id=$1",[first]);
    await db.exec('set role authenticated');
    s=await rpc();
    const originalRows=s.rows.filter(r=>r.session_id===first);
    const keepRows=s.rows.filter(r=>r.session_id===other);
    const deletionOperation='17171717-1717-4717-8717-171717171717';
    const deletion={revision:s.revision,operation_id:deletionOperation,id:first,
      expected_updated_at:s.projects.find(p=>p.id===first).updated_at};
    stage='initial delete';
    await rpc('delete_project',deletion); await rpc('delete_project',deletion);
    s=await rpc();
    assert.equal(s.projects.some(p=>p.id===first),false);
    assert.equal(s.rows.some(r=>r.session_id===first),false);
    assert.deepEqual(s.rows,keepRows);
    assert.equal(s.project_undo.project_id,first);
    assert.equal(s.project_undo.product_count,2);
    assert.equal(s.project_undo.entry_count,3);
    const removal=s.project_undo.id;
    assert.equal((await rpc('operation_status',{operation_id:deletionOperation})).committed,true);
    await assert.rejects(()=>rpc('delete_project',{...deletion,id:other}),/different changes/);
    await assert.rejects(()=>db.query("update public.stock_take_sessions set status='draft' where id=$1",[first]),/project was deleted/);
    await assert.rejects(()=>db.query("update public.stock_take_sessions set source_kind='stock_count' where id=$1",[first]),/project was deleted/);
    await assert.rejects(()=>db.query("update public.stock_take_sessions set name='Old scanner' where id=$1",[first]),/project was deleted/);
    await assert.rejects(()=>db.query("insert into public.stock_take_sessions(id,name,branch_name,source_kind) values($1,'Old','Asharej Branch','near_expiry') on conflict(id) do update set status='draft'",[first]),/project was deleted/);
    await assert.rejects(()=>db.query("update public.stock_take_near_expiry_items set quantity=99 where session_id=$1",[first]),/project was deleted/);
    await assert.rejects(()=>db.query("insert into public.stock_take_near_expiry_items(session_id,item_code,unit_type,quantity,expiry_date) values($1,'P1','BOX',1,'2027-02-01')",[first]),/project was deleted/);
    await assert.rejects(()=>db.query("update public.stock_take_near_expiry_items set session_id=$1 where session_id=$2",[other,first]),/project was deleted/);
    await assert.rejects(()=>db.query("update public.stock_take_near_expiry_items set session_id=$1 where session_id=$2",[first,other]),/project was deleted/);
    await db.exec('reset role');
    assert.equal(await scalar('select count(*) from branch_near_expiry_private.project_removals'),1);
    assert.equal(await scalar('select count(*) from public.stock_take_near_expiry_items where session_id=$1',[first]),4);
    await assert.rejects(()=>db.query('delete from public.stock_take_sessions where id=$1',[first]),/project was deleted/);
    await db.exec('set role authenticated');
    await actor('3');
    assert.equal((await rpc()).project_undo,null);
    assert.equal((await rpc('operation_status',{operation_id:deletionOperation})).committed,false);
    await assert.rejects(()=>write('restore_project',{archive_id:removal}),/Undo is no longer available/);
    await actor('2');
    await assert.rejects(()=>rpc('load',{},'Asharej Branch'),/access denied/);
    await assert.rejects(()=>write('restore_project',{archive_id:removal},'NATIONAL'),/Undo is no longer available/);
    await actor('4');
    await assert.rejects(()=>rpc(),/access denied/);
    await actor('1');
    const restoreOperation='18181818-1818-4818-8818-181818181818';
    const restore={revision:(await rpc()).revision,operation_id:restoreOperation,archive_id:removal};
    stage='restore';
    await rpc('restore_project',restore); await rpc('restore_project',restore);
    s=await rpc();
    assert.equal(s.projects.find(p=>p.id===first).status,'submitted');
    assert.deepEqual(s.rows.filter(r=>r.session_id===first),originalRows);
    assert.equal(s.rows.some(r=>r.id===alreadyRemoved),false,'Undo must not resurrect previously deleted item rows');
    assert.equal(s.project_undo,null);
    await assert.rejects(()=>db.query('select * from branch_near_expiry_private.project_removals'),/permission denied/);
    await assert.rejects(()=>db.query("select branch_near_expiry_private.workspace_base_20261130('Asharej Branch','load','{}')"),/permission denied/);
    await assert.rejects(()=>db.query("select branch_near_expiry_private.workspace_before_project_removal_20261201('Asharej Branch','load','{}')"),/permission denied/);
    const native=await scalar("insert into public.stock_take_sessions(name,branch_name,source_kind) values('Ordinary','Asharej Branch','stock_count') returning id");
    const nativeVersion=await scalar('select updated_at from public.stock_take_sessions where id=$1',[native]);
    await assert.rejects(()=>write('delete_project',{id:native,expected_updated_at:nativeVersion}),/no longer available/);
    await write('create_project',{name:'Empty'});
    const empty=(await rpc()).projects.find(p=>p.name==='Empty');
    stage='empty project delete';
    await write('delete_project',{id:empty.id,expected_updated_at:empty.updated_at});
    assert.equal((await rpc()).project_undo.product_count,0);
    await write('restore_project',{archive_id:(await rpc()).project_undo.id});
    stage='delete before final confirmation';
    await write('delete_project',{id:first,expected_updated_at:(await rpc()).projects.find(p=>p.id===first).updated_at});
    const lockedRemoval=(await rpc()).project_undo.id;
    await write('confirm');
    assert.equal((await rpc()).project_undo,null);
    await assert.rejects(()=>write('restore_project',{archive_id:lockedRemoval}),/permanently locked/);
    await assert.rejects(()=>write('delete_project',{id:other,expected_updated_at:(new Date()).toISOString()}),/permanently locked/);
    await db.query("update public.stock_take_sessions set name='Ordinary still editable' where id=$1",[native]);
    // Historical trial stays isolated from the already-confirmed current month.
    await db.exec('reset role');
    const old=await scalar("insert into public.stock_take_sessions(name,branch_name,source_kind,source_created_at) values('Old','Asharej Branch','near_expiry',now()-interval '2 months') returning id");
    await db.exec('set role authenticated');
    const oldMonth=await scalar("select date_trunc('month',coalesce(source_created_at,created_at) at time zone 'Asia/Dubai')::date from public.stock_take_sessions where id=$1",[old]);
    const oldVersion=(await rpc('load',{month:oldMonth})).projects.find(p=>p.id===old).updated_at;
    stage='historical delete';
    await write('delete_project',{month:oldMonth,id:old,expected_updated_at:oldVersion});
    const oldUndo=(await rpc('load',{month:oldMonth})).project_undo;
    await write('restore_project',{month:oldMonth,archive_id:oldUndo.id});
    assert.equal((await rpc('load',{month:oldMonth})).projects[0].id,old);
    assert.ok((await rpc()).confirmed_at);
    console.log('PASS: whole-project deletion/Undo, unit and tombstone preservation, isolation, stale revisions, idempotent receipts, offline resurrection guards, empty projects, historical trial, private permissions and confirmed-month locks.');
  } finally { await db.close(); }
})().catch(error=>{console.error(stage,error.message,error.where||'',error.query?.slice(0,500)||'');process.exitCode=1;});
