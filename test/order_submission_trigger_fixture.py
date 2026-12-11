"""Clone live Submit trigger bodies into disposable schemas; never live rows.

Unqualified legacy table references deliberately remain unqualified. Only the
explicit schema references and fixed search_path schema are mapped to fixtures.
This preserves the production failure that the original simplified trigger hid.
"""
import hashlib,re
from psycopg import sql

LEGACY=('sync_order_edit_to_daily_order()', 'check_max_limit()',
        'sync_product_movement_for_branch(date,text)')

def install(c, source):
    mobile=source+'_mobile'
    c.execute(sql.SQL('create schema {}; grant usage on schema {} to authenticated,anon').format(sql.Identifier(mobile),sql.Identifier(mobile)))
    c.execute(f"alter table {source}.branches add column max_adj_limit int default 25")
    c.execute(f"alter table {source}.daily_order add column item_name text default 'Synthetic', add column store_item_classifications text default 'Medicine'")
    public_tables=('product_movement_history','mobile_pick_branch_completion',
        'mobile_pick_category_status','mobile_pick_monitor_status',
        'availability_kpi_export_cache_v1','availability_kpi_export_cache_runs_v1')
    private_tables=('lines','category_claims','reservation_signals')
    for original,dest,tables in [('public',source,public_tables),('mobile_picking_private',mobile,private_tables)]:
        for table in tables:
            c.execute(sql.SQL('create table {}.{} (like {}.{} including all)').format(*map(sql.Identifier,(dest,table,original,table))))
            # LIKE copies serial defaults verbatim. Replace each serial default
            # before inserting anything, so no production sequence is advanced.
            defaults=c.execute('''select a.attname,pg_get_expr(d.adbin,d.adrelid)
                from pg_attribute a join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum
                where a.attrelid=%s::regclass and a.attidentity='' ''',(dest+'.'+table,)).fetchall()
            for column,default in defaults:
                if 'nextval(' in default:
                    seq=table+'_'+column+'_fixture_seq'
                    c.execute(sql.SQL('create sequence {}.{}').format(sql.Identifier(dest),sql.Identifier(seq)))
                    c.execute(sql.SQL('alter table {}.{} alter column {} set default nextval({}::regclass)').format(sql.Identifier(dest),sql.Identifier(table),sql.Identifier(column),sql.Literal(dest+'.'+seq)))
            c.execute(sql.SQL('grant select,insert,update,delete on {}.{} to authenticated').format(sql.Identifier(dest),sql.Identifier(table)))
        c.execute(sql.SQL('grant usage on all sequences in schema {} to authenticated').format(sql.Identifier(dest)))
    signatures=['public.'+x for x in LEGACY]+[
        'public.trg_order_submission_product_movement()',
        'public.invalidate_availability_kpi_export_cache_v1()',
        'mobile_picking_private.refresh_completion(text,date,text)',
        'mobile_picking_private.refresh_monitor(text,date)',
        'mobile_picking_private.after_submission_completion()',
        'mobile_picking_private.after_monitor_submission()',
        'mobile_picking_private.queue_submitted_reservation()']
    evidence=[]
    for sig in signatures:
        original,body=c.execute('select pg_get_functiondef(%s::regprocedure),prosrc from pg_proc where oid=%s::regprocedure',(sig,sig)).fetchone()
        mapped=original.replace('mobile_picking_private.',mobile+'.').replace('public.',source+'.')
        mapped=mapped.replace("SET search_path TO 'public', 'pg_temp'",f"SET search_path TO '{source}', 'pg_temp'")
        mapped=mapped.replace("SET search_path TO 'pg_catalog', 'public', 'pg_temp'",f"SET search_path TO 'pg_catalog', '{source}', 'pg_temp'")
        assert not re.search(r'\b(?:public|mobile_picking_private)\.',mapped),sig
        c.execute(mapped)
        evidence.append({'signature':sig,'live_body_sha256':hashlib.sha256(body.encode()).hexdigest()})
    # Force the pre-repair state even when running after live activation.
    for sig in LEGACY:c.execute(f'alter function {source}.{sig} reset search_path')
    c.execute(f'drop trigger sync_edit on {source}.order_edits')
    c.execute(f'''create trigger sync_edit after insert or update on {source}.order_edits
        for each row execute function {source}.sync_order_edit_to_daily_order();
        create trigger trg_check_max_limit before insert on {source}.max_adj
        for each row execute function {source}.check_max_limit();
        create trigger trg_order_submission_product_movement after insert or update of status on {source}.order_submissions
        for each row when(new.status='submitted') execute function {source}.trg_order_submission_product_movement();
        create trigger zz_mobile_pick_submission_completion after insert or update of status on {source}.order_submissions
        for each row when(new.status='submitted') execute function {mobile}.after_submission_completion();
        create trigger zzz_mobile_pick_monitor_submission after insert or update of status on {source}.order_submissions
        for each row when(new.status='submitted') execute function {mobile}.after_monitor_submission();
        create trigger zzzz_mobile_pick_enqueue_only after insert or update of status on {source}.order_submissions
        for each row execute function {mobile}.queue_submitted_reservation();
        create trigger daily_order_invalidates_availability_export_cache_v1 after insert or delete or update or truncate on {source}.daily_order
        for each statement execute function {source}.invalidate_availability_kpi_export_cache_v1();''')
    return mobile,evidence

def assert_isolated(c,source):
    rows=c.execute('''select pg_get_functiondef(p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
        where n.nspname=any(%s) and p.prokind='f' ''',([source,source+'_mobile',source+'_private'],)).fetchall()
    for (definition,) in rows:
        assert not re.search(r'\b(?:public|mobile_picking_private|order_submission_private)\.',definition),definition[:100]
    # No cloned default may point at a live schema/sequence either.
    defaults=c.execute('''select pg_get_expr(d.adbin,d.adrelid) from pg_attrdef d
        join pg_class t on t.oid=d.adrelid join pg_namespace n on n.oid=t.relnamespace
        where n.nspname=any(%s)''',([source,source+'_mobile',source+'_private'],)).fetchall()
    for (definition,) in defaults:
        assert not re.search(r'\b(?:public|mobile_picking_private)\.',definition),definition
