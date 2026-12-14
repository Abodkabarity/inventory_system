import 'dart:convert';
import 'package:daily_order/data/repositories/inventory_near_expiry_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'inventory_near_expiry_repository_test.dart';

class ReadOnlyExpiryServer {
  ReadOnlyExpiryServer() {
    client = SupabaseClient(
      'https://inventory-test.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        http.Response json(
          Object value, {
          Map<String, String> headers = const {},
        }) => http.Response(
          jsonEncode(value),
          200,
          headers: {'content-type': 'application/json', ...headers},
          request: request,
        );
        if (request.url.path.endsWith('/auth/v1/token')) {
          String part(Object v) =>
              base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
          const uid = '11111111-1111-4111-8111-111111111111';
          return json({
            'access_token':
                '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': uid, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test',
            'refresh_token': 'test-refresh',
            'expires_in': 3600,
            'token_type': 'bearer',
            'user': {
              'id': uid,
              'aud': 'authenticated',
              'email': 'test@example.test',
              'created_at': DateTime.now().toUtc().toIso8601String(),
            },
          });
        }
        requests.add(request);
        if (request.url.path.endsWith('/app_users')) {
          accessChecks++;
          return json({
            'role': downgrade && accessChecks > 1 ? 'branch' : role,
            'is_active': active,
          });
        }
        if (request.url.path.endsWith('/branches')) {
          expect(request.method, 'GET');
          final offset = int.parse(
            request.url.queryParameters['offset'] ?? '0',
          );
          // Simulate a Data API cap smaller than the requested shared batch.
          return json(
            [
              {
                'branch_name': offset == 0 ? 'Asharej Branch' : 'SAMA',
                'is_active': true,
              },
            ],
            headers: {'content-range': '$offset-$offset/2'},
          );
        }
        final body =
            (request.body.isEmpty ? null : jsonDecode(request.body)) as Map? ??
            {};
        if (request.url.path.endsWith('/branch_near_expiry_workspace')) {
          expect(
            body['p_action'],
            'load',
            reason: 'this page must never send a write or recovery action',
          );
          final payload = body['p_payload'] as Map;
          final isConfirmed = body['p_branch'] == 'SAMA';
          final offset = payload['offset'] as int;
          final all = [
            receivedEntry('1'),
            receivedEntry('2', unit: 'STRIP', quantity: 2, project: 'two'),
          ];
          return json({
            'month': payload['month'],
            'revision': 4,
            'total': isConfirmed ? 2 : 1,
            'confirmed_at': isConfirmed ? '2026-12-04T08:15:00Z' : null,
            'projects': [
              {'id': 'one'},
            ],
            'rows': isConfirmed
                ? [all[offset]]
                : [receivedEntry('draft', quantity: 999)],
          });
        }
        if (request.url.path.endsWith('/branch_near_expiry_catalog_info')) {
          return json({'revision': 'catalog-v1', 'total': 1});
        }
        if (request.url.path.endsWith('/stock_take_catalog_batch')) {
          expect(body['p_limit'], 4000);
          return json([
            {
              'item_code': 'P1',
              'item_name': 'Panadol',
              'unit': 'BOX',
              'subunit': 'STRIP',
              'subunit_count': 3,
              'status': 'active',
              'is_block': 'unchecked',
            },
          ]);
        }
        throw StateError(
          'Unexpected request: ${request.method} ${request.url.path}',
        );
      }),
    );
  }
  late final SupabaseClient client;
  final requests = <http.Request>[];
  String role = 'inventory';
  bool active = true, downgrade = false;
  int accessChecks = 0;
  Future<void> signIn() async {
    await client.auth.signInWithPassword(
      email: 'test@example.test',
      password: 'fixture',
    );
  }
}

void main() {
  test(
    'real Supabase adapter reads existing guarded RPCs only, completes capped roster and never selects private catalog',
    () async {
      final server = ReadOnlyExpiryServer();
      addTearDown(server.client.dispose);
      await server.signIn();
      final reader = SupabaseInventoryExpiryReader(server.client);
      final result = await InventoryNearExpiryRepository(
        reader,
      ).load(DateTime(2026, 12));
      expect(result.branches.length, 2);
      expect(result.rows.length, 2);
      expect(result.rows.map((r) => r.quantity), containsAll([1, 2 / 3]));
      expect(result.rows.map((r) => r.projects), containsAll(['one', 'two']));
      expect(
        server.requests.any((r) => r.url.path.endsWith('/item_report_apg')),
        false,
      );
      expect(
        server.requests.every(
          (r) => r.method == 'GET' || r.url.path.contains('/rpc/'),
        ),
        true,
      );
      expect(
        server.requests.where((r) => r.url.path.endsWith('/branches')).length,
        2,
      );
    },
  );
  for (final condition in ['branch', 'inactive', 'downgrade']) {
    test('$condition cannot produce an Inventory report', () async {
      final server = ReadOnlyExpiryServer()
        ..role = condition == 'branch' ? 'branch' : 'inventory'
        ..active = condition != 'inactive'
        ..downgrade = condition == 'downgrade';
      addTearDown(server.client.dispose);
      await server.signIn();
      await expectLater(
        InventoryNearExpiryRepository(
          SupabaseInventoryExpiryReader(server.client),
        ).load(DateTime(2026, 12)),
        throwsStateError,
      );
      if (condition != 'downgrade') expect(server.requests.length, 1);
    });
  }
}
