import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

import 'package:daily_order/presentation/inventory_dashboard/page/store_app_release_page.dart';
import 'package:daily_order/domain/entities/inventory_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/inventory_overview_stack.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _unauthorized = '10000000-0000-4000-8000-000000000002';

SupabaseClient _client(
  List<String> calls, {
  Future<void> Function(Uri)? beforeResponse,
}) => SupabaseClient(
  'https://store-updates.example.test',
  'local-test-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
  httpClient: MockClient((request) async {
    calls.add(request.url.path);
    await beforeResponse?.call(request.url);
    final Object body;
    if (request.url.path.endsWith('/can_manage_store_app_updates')) {
      body = true;
    } else if (request.url.path.endsWith('/app_update_applications')) {
      body = [
        {
          'application_id': 'com.alainpharmacy.mobile_order_picking',
          'display_name': 'Store Picking',
          'signer_sha256': 'store-pin',
          'signing_key_sha256': 'store-key',
        },
        {
          'application_id': 'com.example.second',
          'display_name': 'Second application',
          'signer_sha256': 'second-pin',
          'signing_key_sha256': 'second-key',
        },
      ];
    } else if (request.url.path.endsWith('/app_versions')) {
      body = [
        {
          'version_code': 17,
          'version_name':
              request.url.queryParameters['application_id'] ==
                  'eq.com.example.second'
              ? '2.0.1'
              : '1.0.16',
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
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final font in {
      'Roboto': 'Roboto-Regular.ttf',
      'Ahem': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(font.key)..addFont(
            File(
              '$root/bin/cache/artifacts/material_fonts/${font.value}',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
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
        '/rest/v1/app_update_applications',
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
      expect(calls.length, 3);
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
  testWidgets(
    'application selection reloads only that app and keeps the shared dashboard',
    (tester) async {
      final calls = <String>[];
      final slowInitial = Completer<void>();
      final slowSecond = Completer<void>();
      final client = (await tester.runAsync(
        () async => _client(
          calls,
          beforeResponse: (url) async {
            if (url.path.endsWith('/can_manage_store_app_updates')) {
              await slowInitial.future;
            }
            if (url.queryParameters['application_id'] ==
                'eq.com.example.second') {
              await slowSecond.future;
            }
          },
        ),
      ))!;
      addTearDown(() => tester.runAsync(client.dispose));
      await _identity(client, storeReleaseAdministrator);
      await tester.binding.setSurfaceSize(const Size(1380, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: StoreAppReleasePage(client: client)),
        ),
      );
      await tester.pump();
      final title = find.text('App updates');
      final initialTop = tester.getTopLeft(title).dy;
      expect(initialTop, lessThan(80));
      expect(find.byTooltip('Choose application'), findsOneWidget);
      slowInitial.complete();
      await tester.pumpAndSettle();
      expect(find.text('Version 1.0.16'), findsOneWidget);
      expect(find.text('Refresh'), findsNothing);
      final fieldBounds = tester.getRect(find.byTooltip('Choose application'));
      final addBounds = tester.getRect(
        find.widgetWithText(FilledButton, 'Add application'),
      );
      expect(addBounds.height, fieldBounds.height);
      expect(addBounds.top, fieldBounds.top);
      expect(fieldBounds.width, lessThan(320));
      await tester.tap(find.byTooltip('Choose application'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Second application'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getTopLeft(title).dy, initialTop);
      expect(find.text('Publish an update'), findsOneWidget);
      expect(find.text('Version 1.0.16'), findsNothing);
      await tester.tap(find.byTooltip('Choose application'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Store Picking'),
      );
      await tester.pumpAndSettle();
      slowSecond.complete();
      await tester.pumpAndSettle();
      expect(find.text('Version 1.0.16'), findsOneWidget);
      await tester.tap(find.byTooltip('Choose application'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Second application'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Version 2.0.1'), findsOneWidget);
      expect(calls.where((p) => p.endsWith('/app_versions')), hasLength(4));
      expect(
        calls.where((p) => p.endsWith('/app_update_applications')),
        hasLength(1),
      );
      final requiredOption = find.ancestor(
        of: find.text('Required'),
        matching: find.byType(Semantics),
      );
      expect(
        tester
            .widgetList<Semantics>(requiredOption)
            .any((widget) => widget.properties.selected == true),
        isTrue,
      );
      expect(find.text('Version 1.0.16'), findsNothing);
      expect(find.text('Current version  2.0.1'), findsOneWidget);
      expect(
        Navigator.of(tester.element(find.text('Version 2.0.1'))).canPop(),
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(Scaffold),
        matchesGoldenFile('goldens/app_updates_selected_application.png'),
      );
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
