import 'dart:convert';

import 'package:daily_order/core/config/additional_order_limit.dart';
import 'package:daily_order/data/datasources/remote/orders_remote_ds.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

class _JsonIsolate implements YAJsonIsolate {
  @override
  Future<dynamic> decode(String value) async => jsonDecode(value);
  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final limit in [0, '0', 15]) {
    test('sending saved drafts rechecks current branch limit $limit', () async {
      var writes = 0;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        isolate: _JsonIsolate(),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            expect(request.url.path, '/rest/v1/branches');
            expect(request.url.queryParameters['branch_name'], 'eq.Alpha');
            return http.Response(
              jsonEncode({'additional_order_limit': limit}),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          writes++;
          expect(request.url.path, '/rest/v1/rpc/create_additional_request');
          return http.Response(
            jsonEncode('11111111-1111-4111-8111-111111111111'),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final send = OrdersRemoteDs(client).insertAdditionalRequests(
        runDate: '2026-12-01',
        zone: 'Zone',
        branchName: 'Alpha',
        rows: [
          {
            'branch_name': 'Alpha',
            'run_date': '2026-12-01',
            'item_code': '001',
            'request_qty': 2,
          },
        ],
      );
      if (limit == 15) {
        await send;
        expect(writes, 1);
      } else {
        await expectLater(
          send,
          throwsA(
            isA<AdditionalOrderLimitException>().having(
              (error) => error.toString(),
              'notice',
              'Maximum additional requests allowed: 0',
            ),
          ),
        );
        expect(writes, 0, reason: 'Do not send or delete saved drafts.');
      }
    });
  }
}
