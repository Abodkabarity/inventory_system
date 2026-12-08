import 'dart:convert';
import 'package:daily_order/core/config/branch_near_expiry_edit_config.dart';
import 'package:daily_order/data/repositories/branch_near_expiry_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ScannerSource {
  late final SupabaseClient client;
  late final SupabaseBranchNearExpiryRepository repo;
  final rows = <Map<String, dynamic>>[];
  final projects = <Map<String, dynamic>>[];
  final writes = <String>[];
  bool conflict = false;
  String? rpcError;
  int version = 0;
  final created = DateTime.now().toUtc().toIso8601String();
  ScannerSource() {
    projects.add({
      'id': 'project-1',
      'name': 'Web and scanner project',
      'status': 'draft',
      'created_at': created,
    });
    client = SupabaseClient(
      'https://source-test.supabase.co',
      'anon',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((r) async {
        final path = r.url.path;
        http.Response response(Object? value, {int code = 200, int? total}) =>
            http.Response(
              value == null ? '' : jsonEncode(value),
              code,
              request: r,
              headers: {
                'content-type': 'application/json',
                if (total != null) 'content-range': '0-${total - 1}/$total',
              },
            );
        if (path.endsWith('/auth/v1/token')) {
          String part(Object value) => base64UrlEncode(
            utf8.encode(jsonEncode(value)),
          ).replaceAll('=', '');
          const uid = '11111111-1111-1111-1111-111111111111';
          final token =
              '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': uid, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600, 'role': 'authenticated'})}.fixture';
          return response({
            'access_token': token,
            'refresh_token': 'fixture-refresh',
            'expires_in': 3600,
            'token_type': 'bearer',
            'user': {
              'id': uid,
              'aud': 'authenticated',
              'role': 'authenticated',
              'email': 'fixture@example.test',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': created,
            },
          });
        }
        if (path.endsWith('/rpc/branch_near_expiry_workspace')) {
          return response({
            'code': rpcError ?? 'PGRST202',
            'message': rpcError == null ? 'Missing draft RPC' : 'Access denied',
          }, code: rpcError == null ? 404 : 403);
        }
        if (path.endsWith('/rpc/stock_take_catalog_revision')) {
          return response('catalog-v1');
        }
        if (path.endsWith('/rpc/branch_near_expiry_catalog_info')) {
          return response({
            'code': 'PGRST202',
            'message': 'Metadata unavailable on this legacy fixture',
          }, code: 404);
        }
        if (path.endsWith('/rpc/stock_take_catalog_batch')) {
          return response([
            {
              'item_code': 'P1',
              'item_name': 'Source catalogue product',
              'unit': 'BOX',
              'subunit': 'TABLET',
              'subunit_count': 10,
              'barcodes': ['629123'],
              'status': 'active',
              'is_block': 'unchecked',
            },
          ]);
        }
        if (path.endsWith('/stock_take_sessions') && r.method == 'GET') {
          expect(r.url.queryParameters['branch_name'], 'eq.Raw Branch');
          return response(projects, total: projects.length);
        }
        if (path.endsWith('/stock_take_sessions') && r.method == 'POST') {
          final body = Map<String, dynamic>.from(jsonDecode(r.body));
          writes.add('project');
          projects.add({...body, 'created_at': created});
          return response(null, code: 201);
        }
        if (path.endsWith('/stock_take_near_expiry_items')) {
          if (r.method == 'GET') {
            return response(
              rows.where((e) => e['deleted_at'] == null).toList(),
              total: rows.where((e) => e['deleted_at'] == null).length,
            );
          }
          final body = Map<String, dynamic>.from(jsonDecode(r.body));
          if (r.method == 'POST') {
            writes.add('insert');
            rows.add({
              ...body,
              'updated_at': '2026-11-03T00:00:${version++}.000Z',
            });
            return response(null, code: 201);
          }
          if (r.method == 'PATCH') {
            writes.add('update');
            expect(
              r.url.queryParameters.containsKey('updated_at'),
              true,
              reason: 'updates compare the source row version',
            );
            expect(
              r.url.queryParameters.containsKey('quantity'),
              true,
              reason: 'updates compare the previous quantity',
            );
            if (conflict) return response([]);
            final id = r.url.queryParameters['id']!.substring(3);
            final index = rows.indexWhere((e) => e['id'] == id);
            rows[index] = {
              ...rows[index],
              ...body,
              'updated_at': '2026-11-03T00:01:${version++}.000Z',
            };
            return response([
              {'id': id},
            ]);
          }
        }
        throw StateError('Unexpected request ${r.method} $path');
      }),
    );
    repo = SupabaseBranchNearExpiryRepository(client);
  }
  Future<void> act(String action, Map<String, dynamic> payload) async {
    final s = await repo.load('Raw Branch');
    await repo.mutate('Raw Branch', s.revision, action, {
      ...payload,
      'source_token': s.sourceToken,
      'month': s.month.toIso8601String().substring(0, 10),
    });
  }

  Map<String, dynamic> count({num qty = 2, String unit = 'BOX'}) => {
    'session_id': 'project-1',
    'item_code': 'P1',
    'unit_type': unit,
    'quantity': qty,
    'expiry_date': '2027-03-01',
    'barcode': '629123',
  };
}

void main() {
  test(
    'restoring the current-month policy rejects a historical write before network access',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      final now = DateTime.now().toUtc().add(const Duration(hours: 4));
      final previous = DateTime(now.year, now.month - 1);
      await expectLater(
        source.repo.mutate('Raw Branch', 0, 'update', {
          'month': previous.toIso8601String().substring(0, 10),
          'id': 'history',
          'quantity': 1,
          'expiry_date': '2027-01-01',
        }),
        throwsStateError,
      );
      expect(source.writes, isEmpty);
    },
    skip: BranchNearExpiryEditConfig.allowHistoricalEditing,
  );
  test(
    'temporary historical source writes use the selected month and reject another month token',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      final now = DateTime.now().toUtc().add(const Duration(hours: 4));
      final previous = DateTime(now.year, now.month - 1);
      final month = previous.toIso8601String().substring(0, 10);
      source.projects.single['created_at'] = DateTime.utc(
        previous.year,
        previous.month,
        15,
      ).toIso8601String();
      source.rows.add({
        ...source.count(),
        'id': 'history-row',
        'updated_at': '2026-10-16T10:00:00Z',
      });
      final snapshot = await source.repo.load('Raw Branch', month: previous);
      expect(snapshot.entries.length, 1);
      final payload = {
        'month': month,
        'source_token': snapshot.sourceToken,
        'id': 'history-row',
        'quantity': 5,
        'expiry_date': '2027-04-01',
      };
      final current = await source.repo.load('Raw Branch');
      await expectLater(
        source.repo.mutate('Raw Branch', 0, 'update', {
          ...payload,
          'source_token': current.sourceToken,
        }),
        throwsStateError,
      );
      expect(source.writes, isEmpty);
      await source.repo.mutate('Raw Branch', 0, 'update', payload);
      expect(source.rows.single['quantity'], 5);
      final refreshed = await source.repo.load('Raw Branch', month: previous);
      await source.repo.mutate('Raw Branch', 0, 'delete', {
        'month': month,
        'source_token': refreshed.sourceToken,
        'id': 'history-row',
      });
      expect(source.rows.single['deleted_at'], isNotNull);
      expect(source.writes, ['update', 'update']);
      await expectLater(
        source.repo.mutate('Raw Branch', 0, 'create_project', {
          'month': month,
          'name': 'Backdated',
        }),
        throwsStateError,
      );
    },
  );
  test(
    'October history uses original project month in UAE, independent of product expiry',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      source.projects.clear();
      source.projects.addAll([
        {
          'id': 'project-1',
          'name': 'October import',
          'status': 'imported',
          'created_at': '2026-11-02T00:00:00Z',
          'source_created_at': '2026-10-15T08:00:00Z',
        },
        {
          'id': 'project-2',
          'name': 'November UAE',
          'status': 'draft',
          'created_at': '2026-10-31T22:00:00Z',
        },
      ]);
      source.rows.add({
        ...source.count(),
        'id': 'row-1',
        'expiry_date': '2027-03-01',
      });
      final snapshot = await source.repo.load(
        'Raw Branch',
        month: DateTime(2026, 10),
      );
      expect(snapshot.month, DateTime(2026, 10));
      expect(snapshot.projects.map((p) => p['id']), ['project-1']);
      expect(snapshot.entries.single.expiry, DateTime(2027, 3));
      expect(source.writes, isEmpty);
    },
  );
  test(
    'empty branch creates a scanner-compatible project with the signed-in owner and raw branch name',
    () async {
      final source = ScannerSource()..projects.clear();
      addTearDown(source.client.dispose);
      await source.client.auth.signInWithPassword(
        email: 'fixture@example.test',
        password: 'fixture-only',
      );
      await source.act('create_project', {'name': 'November web count'});
      expect(source.projects.single['branch_name'], 'Raw Branch');
      expect(source.projects.single['source_kind'], 'near_expiry');
      expect(
        source.projects.single['created_by'],
        '11111111-1111-1111-1111-111111111111',
      );
      expect(source.projects.single['name'], 'November web count');
      expect(source.writes, ['project']);
    },
  );
  test(
    'web counting writes scanner tables, increments repeated scans, keeps units separate, edits and soft deletes',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      await source.act('add', source.count());
      expect(source.rows.single['quantity'], 2);
      expect(source.rows.single['session_id'], 'project-1');
      await source.act('add', source.count(qty: 3));
      expect(source.rows.single['quantity'], 5);
      final additionalUnit = {
        ...source.count(unit: 'TABLET', qty: 9),
        'require_new_unit': true,
      };
      await source.act('add', additionalUnit);
      expect(source.rows.length, 2);
      await expectLater(source.act('add', additionalUnit), throwsStateError);
      expect(source.rows.first['quantity'], 5);
      expect(source.rows.last['quantity'], 9);
      await source.act('update', {
        'id': source.rows.first['id'],
        'quantity': 7,
        'expiry_date': '2027-04-12',
      });
      expect(source.rows.first['quantity'], 7);
      expect(source.rows.first['expiry_date'], '2027-04-01');
      await source.act('delete', {'id': source.rows.first['id']});
      expect(source.rows.first['deleted_at'], isNotNull);
      expect((await source.repo.load('Raw Branch')).total, 1);
    },
  );
  test(
    'source counting refuses stale snapshots and concurrent row updates',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      final old = await source.repo.load('Raw Branch');
      await source.act('add', source.count());
      await expectLater(
        source.repo.mutate('Raw Branch', 0, 'add', {
          ...source.count(),
          'source_token': old.sourceToken,
        }),
        throwsStateError,
      );
      source.conflict = true;
      await expectLater(source.act('add', source.count()), throwsStateError);
      expect(source.rows.single['quantity'], 2);
    },
  );
  test(
    'source counting rejects cross-project inserts and invalid units or quantities',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      await expectLater(
        source.act('add', {
          ...source.count(),
          'session_id': 'other-branch-project',
        }),
        throwsStateError,
      );
      await expectLater(
        source.act('add', source.count(unit: 'UNKNOWN')),
        throwsStateError,
      );
      await expectLater(
        source.act('add', source.count(qty: -1)),
        throwsStateError,
      );
      expect(source.writes, isEmpty);
    },
  );
  test(
    'cell update rejects a stale editor even with a newly loaded source token',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      await source.act('add', source.count());
      final entry = (await source.repo.load('Raw Branch')).entries.single;
      await source.act('update', {
        'id': entry.id,
        'quantity': 9,
        'expiry_date': '2027-03-01',
      });
      final writesBefore = source.writes.length;
      await expectLater(
        source.act('update', {
          'id': entry.id,
          'quantity': 10,
          'expiry_date': '2027-03-01',
          'expected_quantity': entry.quantity,
          'expected_expiry_date': entry.data['expiry_date'],
          'expected_updated_at': entry.data['updated_at'],
        }),
        throwsStateError,
      );
      expect(source.writes.length, writesBefore);
      expect(source.rows.single['quantity'], 9);
    },
  );
  test(
    'missing review setup never permits non-atomic merge or fake confirmation',
    () async {
      final source = ScannerSource();
      addTearDown(source.client.dispose);
      for (final action in [
        'merge',
        'review',
        'confirm',
        'delete_selected',
        'merge_selected',
        'remove_exact_duplicates',
      ]) {
        await expectLater(source.act(action, {}), throwsStateError);
      }
      expect(source.writes, isEmpty);
    },
  );
  test('permission failures never fall back to source table writes', () async {
    final source = ScannerSource()..rpcError = '42501';
    addTearDown(source.client.dispose);
    await expectLater(
      source.repo.mutate('Raw Branch', 0, 'add', source.count()),
      throwsA(isA<PostgrestException>()),
    );
    expect(source.writes, isEmpty);
  });
}
