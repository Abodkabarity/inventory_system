import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'package:picking_verification/workspace_visuals.dart';
import 'blind_verification_test.dart' show Gateway;

class MissingGateway extends Gateway {
  bool missing = true;
  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> p) async {
    if (p['p_action'] == 'finish' && missing) {
      calls.add({'name': name, ...p});
      throw PostgrestException(
        message: 'Prepared products have not been scanned.',
        code: 'PT425',
        details: jsonEncode({
          'reason': 'unscanned_prepared',
          'items': [
            {'item_code': 'P2', 'name': 'Product 2'},
          ],
        }),
      );
    }
    return super.rpc(name, p);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'missing scan list scrolls on a small screen with enlarged text',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showVerificationMissingScans(
                  context,
                  VerificationMissingScans([
                    for (var i = 0; i < 50; i++)
                      UnscannedProduct(
                        'P$i',
                        'A long prepared product name $i',
                      ),
                  ]),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(find.text('Continue scanning'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  test(
    'missing scan refusal preserves owned editable counts and retries a new finish intent',
    () async {
      final g = MissingGateway();
      addTearDown(g.events.close);
      final c = VerificationController(g, '2026-12-10');
      addTearDown(c.dispose);
      await c.start();
      await c.acquire('SAMA', 'General', 'Verifier');
      await c.record(c.lookup('0001').single, '0001', 2);
      final oldClaim = c.claim;
      await expectLater(
        c.synchronize(),
        throwsA(
          isA<VerificationMissingScans>().having(
            (e) => e.products.single.code,
            'missing code',
            'P2',
          ),
        ),
      );
      expect(c.claim, oldClaim);
      expect(c.quantity('P1'), 2);
      expect(c.uncertain, false);
      expect(c.fenced, false);
      expect(c.canFinish, true);
      final calls = g.calls.length;
      g.offline = true;
      await c.record(c.lookup('0002').single, '0002', 1);
      expect(g.calls.length, calls);
      g.offline = false;
      g.missing = false;
      await c.synchronize();
      final attempts = g.calls.where((x) => x['p_action'] == 'finish').toList();
      expect(attempts.length, 2);
      expect(attempts.first['p_request'], isNot(attempts.last['p_request']));
      expect(c.hasWork, false);
    },
  );
  testWidgets(
    'mobile missing product dialog keeps quantities blind and counts available for scanning',
    (t) async {
      final g = MissingGateway();
      addTearDown(g.events.close);
      final initial = VerificationController(g, '2026-12-10');
      await initial.start();
      await initial.acquire('SAMA', 'General', 'Verifier');
      await initial.record(initial.lookup('0001').single, '0001', 2);
      initial.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('Continue saved counts'));
      await t.pumpAndSettle();
      await t.tap(find.text('Scanning is done'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Scanning is done'));
      await t.pumpAndSettle();
      expect(find.text('Products not scanned'), findsOneWidget);
      expect(find.text('Product 2'), findsOneWidget);
      expect(find.text('P2'), findsOneWidget);
      expect(
        t.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      expect(find.textContaining('Order quantity:'), findsNothing);
      expect(c.quantity('P1'), 2);
      expect(c.uncertain, false);
      await t.tap(find.text('Continue scanning'));
      await t.pumpAndSettle();
      expect(c.canFinish, true);
      expect(c.hasWork, true);
      await t.pumpWidget(const SizedBox());
    },
  );
}
