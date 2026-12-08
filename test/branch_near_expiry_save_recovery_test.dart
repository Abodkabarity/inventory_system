import 'dart:convert';

import 'package:daily_order/data/repositories/branch_near_expiry_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SaveServer {
  final requests = <Map<String, dynamic>>[];
  final receipts = <String>{};
  bool loseReply = true, offline = false, commit = true, conflict = false;
  int increments = 0;
  String userId = '11111111-1111-4111-8111-111111111111';
  late final SupabaseClient client;
  SaveServer() {
    client = SupabaseClient(
      'https://near-expiry-test.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        http.Response respond(Object value, [int status = 200]) =>
            http.Response(
              jsonEncode(value),
              status,
              headers: {'content-type': 'application/json'},
              request: request,
            );
        if (request.url.path.endsWith('/auth/v1/token')) {
          String part(Object value) => base64Url
              .encode(utf8.encode(jsonEncode(value)))
              .replaceAll('=', '');
          final uid = userId;
          return respond({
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
        final body = jsonDecode(request.body) as Map;
        final action = body['p_action'];
        final payload = Map<String, dynamic>.from(body['p_payload'] as Map);
        if (action == 'load') {
          return respond({
            'month': month,
            'revision': 1,
            'total': 0,
            'rows': [],
            'projects': [],
            'reviewed_keys': [],
            'unresolved_duplicates': 0,
            'save_recovery_ready': true,
          });
        }
        if (action == 'operation_status') {
          if (offline) throw http.ClientException('Offline');
          return respond({
            'committed': receipts.contains(payload['operation_id']),
          });
        }
        requests.add(payload);
        if (conflict) {
          return respond({
            'code': 'PT409',
            'message': 'The count changed.',
          }, 409);
        }
        if (commit && receipts.add(payload['operation_id'] as String)) {
          increments++;
        }
        if (loseReply) throw http.ClientException('Reply lost');
        return respond({'ok': true});
      }),
    );
  }
  String get month {
    final now = DateTime.now().toUtc().add(const Duration(hours: 4));
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
  }

  Future<void> signIn() => client.auth.signInWithPassword(
    email: 'test@example.test',
    password: 'fixture',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final action in ['delete_project', 'restore_project']) {
    test(
      '$action lost reply recovers the original operation without a second write',
      () async {
        final server = SaveServer();
        addTearDown(server.client.dispose);
        await server.signIn();
        final repo = SupabaseBranchNearExpiryRepository(server.client);
        await repo.load('BRANCH');
        await repo.mutate('BRANCH', 1, action, {
          'month': server.month,
          if (action == 'delete_project') ...{
            'id': 'project-one',
            'expected_updated_at': '2026-12-01T10:00:00Z',
          } else
            'archive_id': 'removal-one',
        });
        expect(server.increments, 1);
        expect(server.requests.length, 1);
        expect(repo.hasPendingSave, false);
      },
    );

    test(
      '$action uncertain save survives restart and retries only its frozen request',
      () async {
        final server = SaveServer()
          ..commit = false
          ..offline = true;
        addTearDown(server.client.dispose);
        await server.signIn();
        final repo = SupabaseBranchNearExpiryRepository(server.client);
        await repo.load('BRANCH');
        await expectLater(
          repo.mutate('BRANCH', 1, action, {
            'month': server.month,
            if (action == 'delete_project') ...{
              'id': 'project-one',
              'expected_updated_at': '2026-12-01T10:00:00Z',
            } else
              'archive_id': 'removal-one',
          }),
          throwsStateError,
        );
        final frozen = Map.of(server.requests.single);
        final reopened = SupabaseBranchNearExpiryRepository(server.client);
        await reopened.load('BRANCH');
        expect(reopened.hasPendingSave, true);
        await expectLater(
          reopened.mutate('BRANCH', 1, action, {
            'month': server.month,
            'id': 'another-project',
          }),
          throwsStateError,
        );
        expect(server.requests.length, 1);
        server
          ..offline = false
          ..loseReply = false
          ..commit = true;
        await reopened.recoverPendingSave('BRANCH');
        expect(server.requests.last, frozen);
        expect(server.increments, 1);
        expect(reopened.hasPendingSave, false);
      },
    );
  }

  test('lost reply verifies receipt without incrementing twice', () async {
    final server = SaveServer();
    addTearDown(server.client.dispose);
    await server.signIn();
    final repo = SupabaseBranchNearExpiryRepository(server.client);
    await repo.load('BRANCH');
    await repo.mutate('BRANCH', 1, 'add', {
      'month': server.month,
      'quantity': 2,
    });
    expect(server.increments, 1);
    expect(server.requests.length, 1);
    expect(repo.hasPendingSave, false);
  });

  test(
    'unresolved save survives repository restart and retries identical frozen request',
    () async {
      final server = SaveServer()
        ..commit = false
        ..offline = true;
      addTearDown(server.client.dispose);
      await server.signIn();
      final repo = SupabaseBranchNearExpiryRepository(server.client);
      await repo.load('BRANCH');
      await expectLater(
        repo.mutate('BRANCH', 1, 'add', {'month': server.month, 'quantity': 2}),
        throwsStateError,
      );
      expect(repo.hasPendingSave, true);
      final frozen = Map.of(server.requests.single);
      final reopened = SupabaseBranchNearExpiryRepository(server.client);
      await reopened.load('BRANCH');
      expect(reopened.hasPendingSave, true);
      await expectLater(
        reopened.mutate('BRANCH', 1, 'add', {
          'month': server.month,
          'quantity': 9,
        }),
        throwsStateError,
      );
      server
        ..offline = false
        ..loseReply = false
        ..commit = true;
      await reopened.recoverPendingSave('BRANCH');
      expect(server.requests.last, frozen);
      expect(server.increments, 1);
      expect(reopened.hasPendingSave, false);
      expect(reopened.recoveredSaveEpoch, 1);
    },
  );

  test(
    'known conflict clears pending request and never retries stale write',
    () async {
      final server = SaveServer()..conflict = true;
      addTearDown(server.client.dispose);
      await server.signIn();
      final repo = SupabaseBranchNearExpiryRepository(server.client);
      await repo.load('BRANCH');
      await expectLater(
        repo.mutate('BRANCH', 1, 'add', {'month': server.month}),
        throwsA(isA<PostgrestException>()),
      );
      expect(repo.hasPendingSave, false);
      expect(server.requests.length, 1);
      expect(server.increments, 0);
    },
  );
  test(
    'pending save belongs only to its original account and branch',
    () async {
      final server = SaveServer()
        ..commit = false
        ..offline = true;
      addTearDown(server.client.dispose);
      await server.signIn();
      final repo = SupabaseBranchNearExpiryRepository(server.client);
      await repo.load('BRANCH');
      await expectLater(
        repo.mutate('BRANCH', 1, 'add', {'month': server.month}),
        throwsStateError,
      );
      server.userId = '22222222-2222-4222-8222-222222222222';
      await server.signIn();
      await repo.load('BRANCH');
      expect(repo.hasPendingSave, false);
      await repo.recoverPendingSave('BRANCH');
      expect(server.requests.length, 1);
      server.userId = '11111111-1111-4111-8111-111111111111';
      await server.signIn();
      await repo.load('OTHER');
      expect(repo.hasPendingSave, false);
      await repo.load('BRANCH');
      expect(repo.hasPendingSave, true);
    },
  );
}
