import 'dart:convert';
import 'package:daily_order/core/config/stock_management_load_config.dart';
import 'package:daily_order/data/repositories/branch_near_expiry_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> page(
  int offset, {
  int revision = 1,
  int total = 5001,
  bool duplicate = false,
}) => {
  'month': '2026-11-01',
  'revision': revision,
  'total': total,
  'projects': [],
  'unresolved_duplicates': 0,
  'reviewed_keys': [],
  'rows': List.generate(
    offset == 0 ? StockManagementLoadConfig.batchSize : total - offset,
    (i) => {
      'id': '${duplicate ? i : offset + i}',
      'session_id': 'p1',
      'project_name': 'Count',
      'item_code': 'P${offset + i}',
      'item_name': 'Product',
      'unit_type': 'BOX',
      'quantity': 1,
      'expiry_date': '2027-01-01',
      'duplicate_key': 'K${offset + i}',
    },
  ),
};

SupabaseClient clientFor(
  Future<http.Response> Function(http.Request) handler,
) => SupabaseClient(
  'https://local-test.supabase.co',
  'anon-test-key',
  httpClient: MockClient((r) async {
    final response = await handler(r);
    return http.Response.bytes(
      response.bodyBytes,
      response.statusCode,
      headers: response.headers,
      request: r,
    );
  }),
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

void main() {
  test('selected historical month is sent on every snapshot page', () async {
    final months = <String>[];
    final client = clientFor((r) async {
      final payload = jsonDecode(r.body)['p_payload'] as Map;
      months.add(payload['month'] as String);
      final result = page(payload['offset'] as int)..['month'] = '2026-10-01';
      return http.Response(
        jsonEncode(result),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.dispose);
    final result = await SupabaseBranchNearExpiryRepository(
      client,
    ).load('Asharej Branch', month: DateTime(2026, 10));
    expect(result.entries.length, 5001);
    expect(result.month, DateTime(2026, 10));
    expect(months, ['2026-10-01', '2026-10-01']);
  });
  test(
    'loads all 5001 entries using shared batches with explicit completeness',
    () async {
      final offsets = <int>[];
      final client = clientFor((r) async {
        final body = jsonDecode(r.body) as Map;
        final payload = body['p_payload'] as Map;
        expect(payload['limit'], StockManagementLoadConfig.batchSize);
        final offset = payload['offset'] as int;
        offsets.add(offset);
        return http.Response(
          jsonEncode(page(offset)),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.dispose);
      final result = await SupabaseBranchNearExpiryRepository(
        client,
      ).load('Asharej Branch');
      expect(result.entries.length, 5001);
      expect(offsets, [0, StockManagementLoadConfig.batchSize]);
      expect(result.backendReady, true);
    },
  );

  test(
    'rejects duplicate IDs across pages instead of confirming a truncated view',
    () async {
      final client = clientFor((r) async {
        final offset = (jsonDecode(r.body)['p_payload']['offset']) as int;
        return http.Response(
          jsonEncode(page(offset, duplicate: offset > 0)),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.dispose);
      await expectLater(
        SupabaseBranchNearExpiryRepository(client).load('Asharej Branch'),
        throwsStateError,
      );
    },
  );

  test(
    'restarts pagination when a scanner changes the snapshot revision',
    () async {
      var count = 0;
      final client = clientFor((r) async {
        final offset = (jsonDecode(r.body)['p_payload']['offset']) as int;
        count++;
        return http.Response(
          jsonEncode(page(offset, revision: count == 1 ? 1 : 2)),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.dispose);
      final result = await SupabaseBranchNearExpiryRepository(
        client,
      ).load('Asharej Branch');
      expect(result.revision, 2);
      expect(result.entries.length, 5001);
      expect(count, 4);
    },
  );

  test(
    'missing review RPC loads scanner source data and honors original project month',
    () async {
      final now = DateTime.now().toUtc().add(const Duration(hours: 4));
      final current = DateTime.utc(now.year, now.month, 12).toIso8601String();
      final previous = DateTime.utc(
        now.year,
        now.month - 1,
        12,
      ).toIso8601String();
      final client = clientFor((r) async {
        if (r.url.path.contains('/rpc/')) {
          return http.Response(
            jsonEncode({
              'code': 'PGRST202',
              'message': 'Could not find function',
            }),
            404,
            headers: {'content-type': 'application/json'},
          );
        }
        if (r.url.path.endsWith('stock_take_sessions')) {
          expect(r.url.queryParameters['branch_name'], 'eq.Asharej Branch');
          return http.Response(
            jsonEncode([
              {
                'id': 'p1',
                'name': 'Current count',
                'status': 'draft',
                'created_at': current,
              },
              {
                'id': 'old',
                'name': 'Previous count',
                'status': 'draft',
                'created_at': current,
                'source_created_at': previous,
              },
            ]),
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-1/2',
            },
          );
        }
        expect(r.url.queryParameters['session_id'], 'in.("p1")');
        return http.Response(
          jsonEncode([
            {
              'id': '1',
              'session_id': 'p1',
              'item_code': 'P1',
              'item_name': 'Source product',
              'quantity': 3,
              'unit_type': 'BOX',
              'expiry_date': '2027-01-01',
            },
          ]),
          200,
          headers: {
            'content-type': 'application/json',
            'content-range': '0-0/1',
          },
        );
      });
      addTearDown(client.dispose);
      final result = await SupabaseBranchNearExpiryRepository(
        client,
      ).load('Asharej Branch');
      expect(result.backendReady, false);
      expect(result.total, 1);
      expect(result.projects.length, 1);
      expect(result.entries.single.projectName, 'Current count');
    },
  );
}
