import 'dart:convert';
import 'package:daily_order/data/repositories/inventory_near_expiry_repository.dart';
import 'package:daily_order/domain/entities/inventory_near_expiry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ReopenServer {
  static const uid = '11111111-1111-4111-8111-111111111111';
  final requests = <Map<String, dynamic>>[];
  final receipts = <String>{};
  bool loseReply = false,
      offline = false,
      commit = true,
      active = true,
      ready = true;
  String role = 'inventory';
  String userId = uid;
  Future<void> Function()? duringLoad;
  int statusChecks = 0;
  int revision = 4;
  final confirmed = DateTime.utc(2026, 12, 4, 8, 15);
  final month = nearExpiryUaeMonth();
  late final SupabaseClient client = SupabaseClient(
    'https://inventory-test.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      http.Response json(Object value) => http.Response(
        jsonEncode(value),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
      if (request.url.path.endsWith('/auth/v1/token')) {
        String part(Object v) =>
            base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
        return json({
          'access_token':
              '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': userId, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test',
          'refresh_token': 'test-refresh',
          'expires_in': 3600,
          'token_type': 'bearer',
          'user': {
            'id': userId,
            'aud': 'authenticated',
            'email': 'test@example.test',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
        });
      }
      if (request.url.path.endsWith('/app_users')) {
        return json({'role': role, 'is_active': active});
      }
      final body = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      final action = body['p_action'];
      final payload = Map<String, dynamic>.from(body['p_payload'] as Map);
      if (action == 'load') {
        final callback = duringLoad;
        duringLoad = null;
        await callback?.call();
        return json({
          'month': month.toIso8601String().substring(0, 10),
          'revision': revision,
          'confirmed_at': confirmed.toIso8601String(),
          'total': 0,
          'rows': [],
          'projects': [],
          'reviewed_keys': [],
          'unresolved_duplicates': 0,
          'save_recovery_ready': true,
          'inventory_reopen_ready': ready,
        });
      }
      if (action == 'operation_status') {
        statusChecks++;
        if (offline) throw http.ClientException('Offline');
        return json({'committed': receipts.contains(payload['operation_id'])});
      }
      expect(action, 'inventory_reopen');
      // The exact intent must already be durable before any write is sent.
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().any(
          (k) => k.startsWith('inventory_near_expiry_reopen_v1:$uid:'),
        ),
        true,
      );
      requests.add(body);
      if (commit) receipts.add(payload['operation_id'] as String);
      if (loseReply) throw http.ClientException('Reply lost');
      return json({'ok': true});
    }),
  );
  InventoryExpiryBranch branch({int revision = 4}) => InventoryExpiryBranch(
    name: 'SAMA',
    active: true,
    projectCount: 1,
    entryCount: 1,
    revision: revision,
    confirmedAt: confirmed,
  );
  Future<void> signIn() async {
    await client.auth.signInWithPassword(
      email: 'test@example.test',
      password: 'fixture',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'durable Inventory action includes exact revision/time/reason; lost reply uses receipt',
    () async {
      final server = ReopenServer()..loseReply = true;
      addTearDown(server.client.dispose);
      await server.signIn();
      final reader = SupabaseInventoryExpiryReader(server.client);
      await reader.reopen(
        server.branch(),
        server.month,
        '  Branch needs more time  ',
      );
      expect(server.requests.length, 1);
      final request = server.requests.single['p_payload'] as Map;
      expect(request['revision'], 4);
      expect(
        DateTime.parse(request['expected_confirmed_at'] as String),
        server.confirmed,
      );
      expect(request['reason'], 'Branch needs more time');
      expect(request['operation_id'], isNotEmpty);
      expect(await reader.pendingReopens(), isEmpty);
    },
  );
  test(
    'uncertain request survives restart, isolates scanner drafts and retries frozen operation',
    () async {
      final server = ReopenServer()
        ..loseReply = true
        ..offline = true
        ..commit = false;
      addTearDown(server.client.dispose);
      await server.signIn();
      final prefs = await SharedPreferences.getInstance();
      const scannerKey =
          'near_expiry_pending_v1:${ReopenServer.uid}:SAMA:scanner-op';
      await prefs.setString(scannerKey, 'scanner intent stays untouched');
      final reader = SupabaseInventoryExpiryReader(server.client);
      await expectLater(
        reader.reopen(server.branch(), server.month, 'Not finished'),
        throwsStateError,
      );
      final frozen = jsonEncode(server.requests.single);
      final restarted = SupabaseInventoryExpiryReader(server.client);
      expect(await restarted.pendingReopens(), ['SAMA']);
      await expectLater(
        restarted.reopen(server.branch(), server.month, 'New reason'),
        throwsStateError,
      );
      expect(server.requests.length, 1);
      server
        ..offline = false
        ..loseReply = false
        ..commit = true;
      await restarted.recoverReopen('SAMA', server.month);
      expect(jsonEncode(server.requests.last), frozen);
      expect(await restarted.pendingReopens(), isEmpty);
      expect(prefs.getString(scannerKey), 'scanner intent stays untouched');
    },
  );
  test(
    'account switch during recovery load cannot send or recover another account request',
    () async {
      final server = ReopenServer();
      addTearDown(server.client.dispose);
      await server.signIn();
      final reader = SupabaseInventoryExpiryReader(server.client);
      final prefs = await SharedPreferences.getInstance();
      const oldKey =
          'inventory_near_expiry_reopen_v1:${ReopenServer.uid}:SAMA:old-op';
      await prefs.setString(oldKey, 'old intent');
      server.duringLoad = () async {
        server.userId = '22222222-2222-4222-8222-222222222222';
        await server.signIn();
        await prefs.setString(
          'inventory_near_expiry_reopen_v1:${server.userId}:SAMA:new-op',
          'new account intent',
        );
      };
      await expectLater(
        reader.recoverReopen('SAMA', server.month),
        throwsStateError,
      );
      expect(server.statusChecks, 0);
      expect(server.requests, isEmpty);
      expect(prefs.getString(oldKey), 'old intent');
      expect(
        prefs.getString(
          'inventory_near_expiry_reopen_v1:${server.userId}:SAMA:new-op',
        ),
        'new account intent',
      );
    },
  );
  for (final mode in [
    'branch',
    'inactive',
    'stale',
    'historical',
    'not activated',
  ]) {
    test('$mode cannot send a cancellation', () async {
      final server = ReopenServer();
      addTearDown(server.client.dispose);
      await server.signIn();
      if (mode == 'branch') server.role = 'branch';
      if (mode == 'inactive') server.active = false;
      if (mode == 'not activated') server.ready = false;
      final reader = SupabaseInventoryExpiryReader(server.client);
      await expectLater(
        reader.reopen(
          server.branch(revision: mode == 'stale' ? 3 : 4),
          mode == 'historical'
              ? DateTime(server.month.year, server.month.month - 1)
              : server.month,
          'Not finished',
        ),
        throwsStateError,
      );
      expect(server.requests, isEmpty);
      expect(await reader.pendingReopens(), isEmpty);
    });
  }
}
