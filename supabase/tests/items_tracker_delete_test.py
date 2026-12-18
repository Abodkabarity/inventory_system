"""Exercise the migration and synthetic tracker records in one rolled-back transaction."""
import json
import os
from pathlib import Path
import uuid

import psycopg
from psycopg.types.json import Jsonb

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = ROOT / 'supabase/migrations/20261218093146_items_tracker_inventory_delete.sql'


def connect():
    return psycopg.connect(
        host=os.environ['SUPABASE_DB_HOST'],
        port=os.environ.get('SUPABASE_DB_PORT', '5432'),
        dbname=os.environ.get('SUPABASE_DB_NAME', 'postgres'),
        user=os.environ['SUPABASE_DB_USER'],
        password=os.environ['SUPABASE_DB_PASSWORD'],
        sslmode='require', connect_timeout=15,
    )


def verify():
    checks = []
    with connect() as connection:
        try:
            connection.execute('set local lock_timeout = \'5s\'')
            connection.execute('set local statement_timeout = \'30s\'')
            installed = connection.execute(
                "select to_regprocedure('public.item_tracker_delete_records(jsonb,text)') is not null"
            ).fetchone()[0]
            if installed:
                statements = connection.execute(
                    'select statements from supabase_migrations.schema_migrations where version=%s',
                    ('20261218093146',),
                ).fetchone()[0]
                assert statements == [MIGRATION.read_text(encoding='utf-8-sig')]
            else:
                connection.execute(MIGRATION.read_text(encoding='utf-8-sig'))
            actors = dict(connection.execute(
                "select distinct on (role) role,user_id from public.app_users "
                "where is_active is true order by role,user_id"
            ).fetchall())
            actor = actors['inventory']
            company = 'DELETE_FIXTURE_' + uuid.uuid4().hex
            ids = [uuid.uuid4() for _ in range(3)]
            for index, item_id in enumerate(ids):
                connection.execute(
                    'insert into public.items_tracker_items '
                    '(id,item_code,item_name,company,required_qty,status_updated_to,'
                    'follow_up_role,created_by,created_by_role,updated_by,updated_by_role) '
                    'values(%s,%s,%s,%s,1,\'TEST\',%s,%s,\'inventory\',%s,\'inventory\')',
                    (item_id, str(item_id), 'Deletion fixture', company if index < 2 else company + '_OTHER',
                     'inventory' if index == 0 else 'category', actor, actor),
                )

            def authenticate(user_id):
                connection.execute('reset role')
                connection.execute("select set_config('request.jwt.claim.sub',%s,true)", (str(user_id),))
                connection.execute('set local role authenticated')

            def delete(selected, company_name=None):
                rows = [{'id': str(item_id), 'row_version': version} for item_id, version in selected]
                connection.execute('select public.item_tracker_delete_records(%s,%s)', (Jsonb(rows), company_name))

            def denied(action, code):
                connection.execute('savepoint expected_failure')
                try:
                    action()
                except psycopg.Error as error:
                    assert error.sqlstate == code, (error.sqlstate, str(error))
                    connection.execute('rollback to savepoint expected_failure')
                else:
                    raise AssertionError('Expected rejection')
                connection.execute('release savepoint expected_failure')

            for role in ['purchase', 'category', 'view', 'store', 'branch', 'store_scanner', 'zone_manager']:
                authenticate(actors[role])
                denied(lambda: delete([(ids[0], 1)]), '42501')
                checks.append(role + ' denied')
            authenticate(uuid.uuid4())
            denied(lambda: delete([(ids[0], 1)]), '42501')
            checks.append('unregistered user denied')
            authenticate(actor)
            denied(lambda: connection.execute('delete from public.items_tracker_items where id=%s', (ids[0],)), '42501')
            denied(lambda: connection.execute('select * from items_tracker_private.deletions'), '42501')
            denied(lambda: delete([(ids[0], 99)]), 'P0001')
            denied(lambda: delete([(ids[0], 1)], company), 'P0001')
            denied(lambda: delete([(ids[0], 1), (ids[1], 1)], company + '_OTHER'), 'P0001')
            checks.extend(['direct table delete denied', 'audit private', 'stale version rejected', 'partial company rejected', 'wrong company rejected'])
            connection.execute('reset role')
            connection.execute('savepoint inactive')
            connection.execute('update public.app_users set is_active=false where user_id=%s', (actor,))
            authenticate(actor)
            denied(lambda: delete([(ids[0], 1)]), '42501')
            connection.execute('reset role')
            connection.execute('rollback to savepoint inactive')
            checks.append('inactive inventory denied')
            authenticate(actor)
            connection.execute('select public.item_tracker_add_comment(%s,%s)', (ids[0], 'Fixture comment'))
            connection.execute('reset role')
            event = connection.execute(
                'insert into public.items_tracker_events(item_id,event_type,body,actor_id,actor_role) '
                'values(%s,\'file_uploaded\',\'Fixture file\',%s,\'inventory\') returning id',
                (ids[0], actor),
            ).fetchone()[0]
            connection.execute(
                'insert into public.items_tracker_attachments '
                '(item_id,event_id,activity_event_id,storage_path,file_name,mime_type,file_size,created_by,created_by_role) '
                'values(%s,%s,%s,%s,\'fixture.pdf\',\'application/pdf\',1,%s,\'inventory\')',
                (ids[0], event, event, str(ids[0]) + '/fixture.pdf', actor),
            )
            authenticate(actor)
            email = connection.execute(
                'select public.item_tracker_prepare_emails(%s::uuid[],null,true)', ([ids[0]],),
            ).fetchone()[0][0]['id']
            connection.execute('reset role')
            version = connection.execute('select row_version from public.items_tracker_items where id=%s', (ids[0],)).fetchone()[0]
            authenticate(actor)
            denied(lambda: delete([(ids[0], version), (ids[1], 99)], company), 'P0001')
            checks.append('one stale company member rejects entire deletion')
            delete([(ids[0], version), (ids[1], 1)], company)
            denied(lambda: connection.execute('select public.item_tracker_open_email(%s,false)', (email,)), '22023')
            checks.append('draft containing deleted product rejected')
            connection.execute('reset role')
            assert connection.execute('select count(*) from public.items_tracker_items where id=any(%s)', (ids[:2],)).fetchone()[0] == 0
            assert connection.execute('select count(*) from public.items_tracker_items where id=%s', (ids[2],)).fetchone()[0] == 1
            receipt = connection.execute('select snapshot from items_tracker_private.deletions where company=%s', (company,)).fetchone()[0]
            assert len(receipt['items']) == 2 and len(receipt['comments']) == 1
            assert len(receipt['events']) == 1 and len(receipt['attachments']) == 1
            assert len(receipt['email_items']) == 1
            for table in ['items_tracker_events', 'items_tracker_comments', 'items_tracker_attachments', 'items_tracker_notifications', 'items_tracker_email_items']:
                assert connection.execute(f'select count(*) from public.{table} where item_id=any(%s)', (ids[:2],)).fetchone()[0] == 0
            checks.append('history attachments notifications and email links archived and removed')
            checks.extend(['company atomic deletion across departments', 'other company preserved', 'full audit receipt saved'])
            authenticate(actor)
            delete([(ids[2], 1)])
            checks.append('single product deletion')
            connection.execute('reset role')
            assert not connection.execute("select has_function_privilege('anon','public.item_tracker_delete_records(jsonb,text)','EXECUTE')").fetchone()[0]
            checks.append('anonymous execution denied')
        finally:
            connection.rollback()
    print(json.dumps({'passed': len(checks), 'checks': checks, 'rolled_back': True}, indent=2))


if __name__ == '__main__':
    verify()
