import 'dart:async';
import 'dart:convert';

import 'package:daily_order/data/datasources/remote/inventory_remote_ds.dart';
import 'package:daily_order/data/datasources/remote/order_submission_remote_ds.dart';
import 'package:daily_order/domain/entities/order_submission_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

class _Json implements YAJsonIsolate {
  @override
  Future<dynamic> decode(String value) async => jsonDecode(value);
  @override
  Future<String> encode(Object? value) async => jsonEncode(value);
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryPending implements OrderSubmissionPendingStore {
  final values = <String, String>{};
  bool failWrite = false;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<void> write(String key, String value) async {
    if (failWrite) throw StateError('Local write failed');
    values[key] = value;
  }
}

Map<String, dynamic> saved(int id, {int qty = 0}) => {
  'id': id,
  'item_code': 'SKU$id',
  'item_name': 'Product $id',
  'old_qty': 1,
  'new_qty': qty,
  'reason': 'No need',
  'apply_max_adj': false,
};
Map<String, dynamic> snapshotJson(
  List<Map<String, dynamic>> rows, {
  String status = 'draft',
}) => {
  'run_date': '2026-12-11',
  'branch': 'Alpha',
  'status': status,
  'drafts': rows,
  'draft_count': rows.length,
  'review_token': 'verified-token',
};
OrderSubmissionSnapshot snapshot([int count = 1]) =>
    OrderSubmissionSnapshot.fromMap(
      snapshotJson(List.generate(count, (i) => saved(i))),
      runDate: '2026-12-11',
      branch: 'Alpha',
    );
http.Response response(Object value, {int code = 200}) => http.Response(
  jsonEncode(value),
  code,
  headers: {'content-type': 'application/json'},
);
SupabaseClient client(Future<http.Response> Function(http.Request) handle) {
  final value = SupabaseClient(
    'https://example.supabase.co',
    'test',
    isolate: _Json(),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      final result = await handle(request);
      return http.Response.bytes(
        result.bodyBytes,
        result.statusCode,
        request: request,
        headers: result.headers,
      );
    }),
  );
  addTearDown(value.dispose);
  return value;
}

Map<String, dynamic> receipt(Map<String, dynamic> params, int count) => {
  'request_id': params['p_request_id'],
  'run_date': params['p_run_date'],
  'branch': params['p_branch'],
  'status': 'submitted',
  'applied_count': count,
};

void main() {
  test(
    'Inventory sends the verified draft token and safely recovers a lost reply',
    () async {
      final store = MemoryPending();
      final requests = <Map<String, dynamic>>[];
      final paths = <String>[];
      final server = client((request) async {
        final path = request.url.pathSegments.last;
        paths.add(path);
        if (path == 'get_order_submission_drafts') {
          return response(
            requests.length > 1
                ? snapshotJson([], status: 'submitted')
                : snapshotJson([saved(1), saved(2, qty: 4)]),
          );
        }
        expect(path, 'submit_order_saved_drafts');
        final params = Map<String, dynamic>.from(
          jsonDecode(request.body) as Map,
        );
        requests.add(params);
        expect(params['p_branch'], 'Alpha');
        expect(params['p_run_date'], '2026-12-11');
        expect(params['p_review_token'], 'verified-token');
        if (requests.length == 1) throw TimeoutException('Lost reply');
        return response(receipt(params, 2));
      });
      final ds = InventoryRemoteDs(
        server,
        orderSubmission: OrderSubmissionRemoteDs(
          server,
          pending: store,
          actorId: () => 'inventory-a',
        ),
      );
      Future<void> send() =>
          ds.submitBranchOrder(runDate: '2026-12-11', branch: 'Alpha');
      await expectLater(send(), throwsA(isA<TimeoutException>()));
      expect(store.values, hasLength(1));
      await send();
      expect(requests[1], requests[0]);
      expect(paths, [
        'get_order_submission_drafts',
        'submit_order_saved_drafts',
        'submit_order_saved_drafts',
        'get_order_submission_drafts',
      ]);
      expect(store.values, isEmpty);
    },
  );

  test(
    '42P01 retry keeps the original saved request after server repair',
    () async {
      final store = MemoryPending();
      final requests = <Map<String, dynamic>>[];
      final ds = OrderSubmissionRemoteDs(
        client((request) async {
          if (request.url.path.endsWith('/get_order_submission_drafts')) {
            return response(snapshotJson([], status: 'submitted'));
          }
          final params = Map<String, dynamic>.from(
            jsonDecode(request.body) as Map,
          );
          requests.add(params);
          if (requests.length == 1) {
            return response({
              'code': '42P01',
              'message': 'relation "daily_order" does not exist',
            }, code: 404);
          }
          return response(receipt(params, 1));
        }),
        pending: store,
        actorId: () => 'actor-a',
      );
      await expectLater(
        ds.submit(snapshot()),
        throwsA(isA<PostgrestException>()),
      );
      expect(store.values, hasLength(1));
      final recovered = await ds.prepare(
        runDate: '2026-12-11',
        branch: 'Alpha',
      );
      expect(recovered.status, 'submitted');
      expect(requests, hasLength(2));
      expect(requests[1], requests[0]);
      expect(store.values, isEmpty);
    },
  );
  test(
    'authorization failure preserves original uncertain submission evidence',
    () async {
      final store = MemoryPending();
      final ds = OrderSubmissionRemoteDs(
        client(
          (request) async => response({
            'code': '42501',
            'message': 'Access changed',
          }, code: 403),
        ),
        pending: store,
        actorId: () => 'actor-a',
      );
      await expectLater(
        ds.submit(snapshot()),
        throwsA(isA<PostgrestException>()),
      );
      expect(store.values, hasLength(1));
    },
  );
  test('review retains 4001 saved changes including zero and Max choice', () {
    final rows = List.generate(4001, (i) => saved(i));
    rows[0]['apply_max_adj'] = true;
    final value = OrderSubmissionSnapshot.fromMap(
      snapshotJson(rows),
      runDate: '2026-12-11',
      branch: 'Alpha',
    );
    expect(value.drafts.length, 4001);
    expect(value.drafts.first.newQty, 0);
    expect(value.drafts.first.applyMaxAdj, isTrue);
    expect(() => value.drafts.clear(), throwsUnsupportedError);
  });
  for (final invalid in ['truncated', 'duplicate', 'fraction', 'scope']) {
    test('incomplete or invalid review is rejected: $invalid', () {
      final value = snapshotJson([saved(1), saved(2)]);
      if (invalid == 'truncated') value['draft_count'] = 3;
      if (invalid == 'duplicate') value['drafts'] = [saved(1), saved(1)];
      if (invalid == 'fraction') {
        (value['drafts'] as List).first['new_qty'] = 0.5;
      }
      if (invalid == 'scope') value['branch'] = 'Other';
      expect(
        () => OrderSubmissionSnapshot.fromMap(
          value,
          runDate: '2026-12-11',
          branch: 'Alpha',
        ),
        throwsFormatException,
      );
    });
  }
  test(
    'review uses one complete server snapshot, never the in-memory edit list',
    () async {
      final store = MemoryPending();
      final ds = OrderSubmissionRemoteDs(
        client((request) async {
          expect(request.url.path, '/rest/v1/rpc/get_order_submission_drafts');
          expect(jsonDecode(request.body), {
            'p_run_date': '2026-12-11',
            'p_branch': 'Alpha',
          });
          return response(snapshotJson([saved(1), saved(2)]));
        }),
        pending: store,
        actorId: () => 'actor-a',
      );
      final value = await ds.prepare(runDate: '2026-12-11', branch: 'Alpha');
      expect(value.drafts.map((d) => d.itemCode), ['SKU1', 'SKU2']);
    },
  );
  test('local freeze must succeed before sending any submission', () async {
    var calls = 0;
    final ds = OrderSubmissionRemoteDs(
      client((request) async {
        calls++;
        return response({});
      }),
      pending: MemoryPending()..failWrite = true,
      actorId: () => 'actor-a',
    );
    await expectLater(ds.submit(snapshot()), throwsStateError);
    expect(calls, 0);
  });
  test(
    'lost response survives restart and recovers exact request before review',
    () async {
      final store = MemoryPending();
      final requests = <Map<String, dynamic>>[];
      var committed = false;
      final httpClient = client((request) async {
        if (request.url.path.endsWith('/get_order_submission_drafts')) {
          expect(committed, isTrue);
          return response(snapshotJson([], status: 'submitted'));
        }
        expect(request.url.path, '/rest/v1/rpc/submit_order_saved_drafts');
        final params = Map<String, dynamic>.from(
          jsonDecode(request.body) as Map,
        );
        requests.add(params);
        expect(store.values, isNotEmpty);
        if (!committed) {
          committed = true;
          throw http.ClientException('Reply lost');
        }
        return response(receipt(params, 1));
      });
      final first = OrderSubmissionRemoteDs(
        httpClient,
        pending: store,
        actorId: () => 'actor-a',
      );
      await expectLater(
        first.submit(snapshot()),
        throwsA(isA<http.ClientException>()),
      );
      expect(store.values, hasLength(1));
      final restarted = OrderSubmissionRemoteDs(
        httpClient,
        pending: store,
        actorId: () => 'actor-a',
      );
      final recovered = await restarted.prepare(
        runDate: '2026-12-11',
        branch: 'Alpha',
      );
      expect(recovered.status, 'submitted');
      expect(requests, hasLength(2));
      expect(requests[1], requests[0]);
      expect(store.values, isEmpty);
    },
  );
  test(
    'definitive changed-review rejection clears only its failed intent',
    () async {
      final store = MemoryPending();
      final ds = OrderSubmissionRemoteDs(
        client(
          (request) async => response({
            'code': 'PT409',
            'message': 'Review changed',
          }, code: 409),
        ),
        pending: store,
        actorId: () => 'actor-a',
      );
      await expectLater(
        ds.submit(snapshot()),
        throwsA(isA<PostgrestException>()),
      );
      expect(store.values, isEmpty);
    },
  );
  test(
    'malformed success count preserves frozen intent for receipt recovery',
    () async {
      final store = MemoryPending();
      final ds = OrderSubmissionRemoteDs(
        client(
          (request) async => response(
            receipt(
              Map<String, dynamic>.from(jsonDecode(request.body) as Map),
              0,
            ),
          ),
        ),
        pending: store,
        actorId: () => 'actor-a',
      );
      await expectLater(ds.submit(snapshot()), throwsFormatException);
      expect(store.values, hasLength(1));
    },
  );
  test('another account never recovers the first account submission', () async {
    final store = MemoryPending();
    var writes = 0;
    final httpClient = client((request) async {
      if (request.url.path.endsWith('/submit_order_saved_drafts')) {
        writes++;
        throw http.ClientException('offline');
      }
      return response(snapshotJson([saved(1)]));
    });
    await expectLater(
      OrderSubmissionRemoteDs(
        httpClient,
        pending: store,
        actorId: () => 'actor-a',
      ).submit(snapshot()),
      throwsA(isA<http.ClientException>()),
    );
    await OrderSubmissionRemoteDs(
      httpClient,
      pending: store,
      actorId: () => 'actor-b',
    ).prepare(runDate: '2026-12-11', branch: 'Alpha');
    expect(writes, 1);
    expect(store.values, hasLength(1));
  });
  test(
    'reset sends the reviewed token and returns persisted remaining changes',
    () async {
      final ds = OrderSubmissionRemoteDs(
        client((request) async {
          expect(
            request.url.path,
            '/rest/v1/rpc/reset_order_submission_drafts',
          );
          final body = jsonDecode(request.body) as Map;
          expect(body['p_review_token'], 'verified-token');
          expect(body['p_item_codes'], ['SKU0']);
          return response(snapshotJson([]));
        }),
        pending: MemoryPending(),
        actorId: () => 'actor-a',
      );
      expect((await ds.reset(snapshot(), ['SKU0'])).drafts, isEmpty);
    },
  );
}
