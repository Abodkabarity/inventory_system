const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {PGlite} = require(path.resolve('validation/stock_cache_sql_runtime/node_modules/@electric-sql/pglite'));
(async () => {
  const db = new PGlite();
  try {
    await db.exec(`
      create role anon; create role authenticated;
      create schema auth; create schema stock_take_private; create schema branch_near_expiry_private;
      grant usage on schema auth,stock_take_private,branch_near_expiry_private to authenticated;
      create function auth.uid() returns uuid language sql stable as
        $$ select nullif(current_setting('test.uid',true),'')::uuid $$;
      create function stock_take_private.current_user_role() returns text language sql stable as
        $$ select case when current_setting('test.active',true)='yes' then current_setting('test.role',true) else null end $$;
      create table public.item_report_apg(item_code text primary key,status text,is_block text);
      insert into public.item_report_apg values
        ('P1','active','unchecked'),('P2',' ACTIVE ',' Unchecked '),
        ('P3','inactive','unchecked'),('P4','active','checked'),('P5',null,null);
      create function stock_take_private.stock_take_catalog_revision() returns text language sql stable as
        $$ select 'catalog-revision'::text $$;
      grant execute on all functions in schema auth,stock_take_private to authenticated;
    `);
    await db.exec(fs.readFileSync('supabase/migrations/20261201130401_branch_near_expiry_catalog_progress.sql','utf8'));
    const scalar = async sql => Object.values((await db.query(sql)).rows[0])[0];
    const info = () => scalar('select public.branch_near_expiry_catalog_info()');
    await db.exec("set role authenticated; set test.uid='11111111-1111-1111-1111-111111111111'; set test.active='yes'; set test.role='branch'");
    assert.deepEqual(await info(), {total:2,revision:'catalog-revision'});
    await assert.rejects(() => db.query('select * from public.item_report_apg'), /permission denied/);
    for (const role of ['store','inventory','zone_manager']) {
      await db.exec("set test.role='"+role+"'");
      assert.equal((await info()).total,2);
    }
    await db.exec("set test.role='branch'; set test.active='no'");
    await assert.rejects(info,/active Inventory Stock Take account/);
    await db.exec("set test.active='yes'; set test.role='unknown'");
    await assert.rejects(info,/active Inventory Stock Take account/);
    await db.exec("set test.role='branch'; set test.uid=''");
    await assert.rejects(info,/active Inventory Stock Take account/);
    await db.exec('reset role; set role anon');
    await assert.rejects(info,/permission denied/);
    await db.exec('reset role');
    assert.equal(await scalar("select count(*) from public.item_report_apg"),5);
    assert.equal(await scalar("select prosecdef from pg_proc where oid='public.branch_near_expiry_catalog_info()'::regprocedure"),false);
    assert.equal(await scalar("select prosecdef from pg_proc where oid='branch_near_expiry_private.catalog_info()'::regprocedure"),true);
    console.log('PASS: exact eligible product total, unchanged source data, active-role authorization, no anonymous access, invoker public wrapper.');
  } finally { await db.close(); }
})().catch(error => {console.error(error); process.exitCode=1;});
