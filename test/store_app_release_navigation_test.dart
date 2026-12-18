import 'dart:convert';

import 'package:daily_order/presentation/inventory_dashboard/page/store_app_release_page.dart';
import 'package:daily_order/domain/entities/inventory_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/inventory_overview_stack.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _unauthorized = '10000000-0000-4000-8000-000000000002';

SupabaseClient _client(List<String> calls) => SupabaseClient(
  'https://store-updates.example.test',
  'local-test-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
  httpClient: MockClient((request) async {
    calls.add(request.url.path);
    final Object body;
    if (request.url.path.endsWith('/can_manage_store_app_updates')) {
      body = true;
    } else if (request.url.path.endsWith('/app_versions')) {
      body = [
        {
          'version_code': 17,
          'version_name': '1.0.16',
          'release_status': 'published',
          'force_update': false,
          'published_at': '2026-12-18T12:00:00Z',
        },
      ];
    } else {
      throw StateError('Unexpected request: ${request.url.path}');
    }
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }),
);

Future<void> _identity(SupabaseClient client, String id) {
  String tokenPart(Map<String, dynamic> content) =>
      base64UrlEncode(utf8.encode(jsonEncode(content))).replaceAll('=', '');
  final header = tokenPart({'alg': 'HS256', 'typ': 'JWT'});
  final payload = tokenPart({
    'sub': id,
    'exp': 2147483647,
    'role': 'authenticated',
  });
  return client.auth.setInitialSession(
    jsonEncode({
      'access_token': '$header.$payload.local-only',
      'token_type': 'bearer',
      'refresh_token': 'local-only',
      'user': {
        'id': id,
        'aud': 'authenticated',
        'created_at': '2026-01-01T00:00:00Z',
      },
    }),
  );
}

void main() {
  testWidgets(
    'authorized release workspace shares navigation and retains its state',
    (tester) async {
      final calls = <String>[];
      final client = (await tester.runAsync(() async => _client(calls)))!;
      addTearDown(() => tester.runAsync(client.dispose));
      await _identity(client, _unauthorized);
      var selected = InventoryPageType.branchSetting;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (_, setState) => Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 140,
                    child: Column(
                      children: [
                        TextButton(
                          onPressed: () => setState(
                            () => selected = InventoryPageType.branchSetting,
                          ),
                          child: const Text('Branch Setting'),
                        ),
                        StoreAppReleaseAccess(
                          client: client,
                          builder: (_) => TextButton(
                            onPressed: () => setState(
                              () => selected = InventoryPageType.appUpdates,
                            ),
                            child: const Text('App updates'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: InventoryOverviewStack(
                      selectedPage: selected,
                      pageBuilder: (_, page) =>
                          page == InventoryPageType.appUpdates
                          ? StoreAppReleasePage(client: client)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('App updates'), findsNothing);
      expect(calls, isEmpty);

      await _identity(client, storeReleaseAdministrator);
      await tester.pump();
      expect(find.text('App updates'), findsOneWidget);
      await tester.tap(find.text('App updates'));
      await tester.pumpAndSettle();

      expect(
        find.text('Latest published release'),
        findsOneWidget,
        reason:
            'Requests: $calls. Visible labels: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).toList()}.',
      );
      expect(find.text('Version 1.0.16'), findsOneWidget);
      expect(find.textContaining('Build 17'), findsOneWidget);
      expect(calls, [
        '/rest/v1/rpc/can_manage_store_app_updates',
        '/rest/v1/app_versions',
      ]);

      expect(
        Navigator.of(tester.element(find.text('Version 1.0.16'))).canPop(),
        isFalse,
      );
      await tester.tap(find.text('Branch Setting'));
      await tester.pumpAndSettle();
      expect(find.text('Version 1.0.16'), findsNothing);
      await tester.tap(find.text('App updates'));
      await tester.pumpAndSettle();
      expect(find.text('Version 1.0.16'), findsOneWidget);
      expect(calls.length, 2);
      await tester.binding.setSurfaceSize(const Size(480, 760));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.binding.setSurfaceSize(null);
      await _identity(client, _unauthorized);
      await tester.pumpAndSettle();
      expect(
        find.text('This page is restricted to the release administrator.'),
        findsOneWidget,
      );
      expect(find.text('Version 1.0.16'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
