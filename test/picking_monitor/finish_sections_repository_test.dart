import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/export_section_finish.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_repository.dart';

void main() {
  late SupabaseClient client;
  late SupabasePickingMonitorRepository repo;
  late List<Map<String, dynamic>> calls;
  setUp(() async {
    calls = [];
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    const uid = '00000000-0000-4000-8000-000000000001';
    client = SupabaseClient(
      'https://finish-test.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        if (request.url.path == '/auth/v1/token') {
          return http.Response(
            jsonEncode({
              'access_token':
                  '${part({'alg': 'HS256'})}.${part({'sub': uid, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test',
              'refresh_token': 'test',
              'expires_in': 3600,
              'token_type': 'bearer',
              'user': {
                'id': uid,
                'aud': 'authenticated',
                'created_at': '2026-12-23T00:00:00Z',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        expect(request.url.path, '/rest/v1/rpc/store_pick_finish_sections');
        calls.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
        return http.Response(
          '{}',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await client.auth.signInWithPassword(
      email: 'test@example.com',
      password: 'test-password',
    );
    repo = SupabasePickingMonitorRepository(client);
  });
  tearDown(() async => client.dispose());
  ExportSectionFinish section(String name, String signature) =>
      ExportSectionFinish(
        scope: name,
        signature: signature,
        products: 2,
        ready: true,
        finished: false,
      );

  test(
    'monitor menu sends one guarded confirmation without a preliminary state request',
    () async {
      await repo.finishSections('A', '2026-12-23', [
        section('General', 'summary:guard-token'),
        section('Fridge', 'summary:guard-token'),
      ]);
      expect(calls, [
        {
          'p_branch': 'A',
          'p_date': '2026-12-23',
          'p_sections': ['General', 'Fridge'],
          'p_expected': {'_summary': 'guard-token'},
        },
      ]);
    },
  );
  test(
    'explicit detailed reload retains the existing exact-signature contract',
    () async {
      await repo.finishSections('A', '2026-12-23', [
        section('General', 'general-hash'),
        section('Medicine', 'medicine-hash'),
      ]);
      expect(calls.single['p_expected'], {
        'General': 'general-hash',
        'Medicine': 'medicine-hash',
      });
    },
  );
  test(
    'sections from different monitor revisions cannot be combined',
    () async {
      await expectLater(
        repo.finishSections('A', '2026-12-23', [
          section('General', 'summary:old'),
          section('Fridge', 'summary:new'),
        ]),
        throwsFormatException,
      );
      expect(calls, isEmpty);
    },
  );
}
