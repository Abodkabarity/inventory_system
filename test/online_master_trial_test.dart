import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:daily_order/core/config/online_overview_local_config.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/online_master_trial_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
    'reads products, opens branch detail, and checks every workbook chunk before saving',
    (tester) async {
      final bytes = Uint8List.fromList(List.generate(290000, (n) => n % 251));
      final generation = sha256.convert(bytes).toString();
      var corrupt = false;
      final offsets = <int>[];
      const uid = OnlineOverviewLocalConfig.allowedUserId;
      late SupabaseClient client;
      await tester.runAsync(() async {
        client = SupabaseClient(
          'https://inventory-test.supabase.co',
          'test-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((req) async {
            http.Response json(Object v) => http.Response(
              jsonEncode(v),
              200,
              headers: {'content-type': 'application/json'},
              request: req,
            );
            if (req.url.path.endsWith('/auth/v1/token')) {
              String part(Object v) => base64Url
                  .encode(utf8.encode(jsonEncode(v)))
                  .replaceAll('=', '');
              return json({
                'access_token':
                    '${part({'alg': 'HS256'})}.${part({'sub': uid, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test',
                'expires_in': 3600,
                'refresh_token': 'test',
                'token_type': 'bearer',
                'user': {
                  'id': uid,
                  'aud': 'authenticated',
                  'created_at': '2026-12-18T00:00:00Z',
                },
              });
            }
            expect(req.url.path, '/rest/v1/rpc/get_local_online_master_trial');
            final p = jsonDecode(req.body);
            if (p['p_action'] == 'state') {
              return json({
                'bytes': bytes.length,
                'generation': generation,
                'products': 1,
                'branches': 1,
                'sales_end': '2026-12-17',
                'stock_day': '2026-12-17',
                'counts': {'A': 1},
                'availability': [],
              });
            }
            expect(p['p_generation'], generation);
            if (p['p_action'] == 'products') {
              return json([
                {
                  'code': 'sku-001',
                  'name': 'Test product',
                  'rank': 'A',
                  'online': 'A',
                  'group': 'B',
                  'physical': 1,
                  'sufficient': 0,
                  'send': 2,
                  'reason': 'High online sales.',
                  'branches': [
                    ['SAMA', 'Hub', 2, 'Partial Availability', 4, 2],
                  ],
                },
              ]);
            }
            final offset = p['p_offset'] as int;
            offsets.add(offset);
            final chunk = Uint8List.fromList(
              bytes.sublist(offset, (offset + 262144).clamp(0, bytes.length)),
            );
            if (corrupt) chunk[0] ^= 1;
            return json(base64.encode(chunk));
          }),
        );
        await client.auth.signInWithPassword(
          email: 'trial@example.test',
          password: 'fixture',
        );
      });
      final received = <Uint8List>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OnlineMasterTrialPage(
              client: client,
              saveFile: (b, name) async {
                expect(name, 'Online Master 2026-12-17.xlsx');
                received.add(b);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test product'), findsOneWidget);
      await tester.tap(find.text('Branch availability'));
      await tester.pumpAndSettle();
      expect(find.text('Stock for 21 days'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test product'));
      await tester.pumpAndSettle();
      expect(find.text('Partial Availability'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      Future<void> export() async {
        final button = tester.widget<FilledButton>(
          find.ancestor(
            of: find.text('Export Excel'),
            matching: find.byWidgetPredicate((w) => w is FilledButton),
          ),
        );
        await tester.runAsync(() async {
          await (button.onPressed as Future<void> Function())();
        });
      }

      await export();
      await tester.pumpAndSettle();
      expect(offsets, [0, 262144]);
      expect(received.single, bytes);
      corrupt = true;
      await export();
      await tester.pumpAndSettle();
      expect(received.length, 1);
      expect(find.textContaining('Export failed'), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(client.dispose);
    },
  );
}
