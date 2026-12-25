import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'blind_verification_test.dart' show Gateway;

class PartialUploadGateway extends Gateway {
  @override
  Map<String, dynamic> get comparison => {
    ...super.comparison,
    'prepared_counts': {
      for (var i = 1; i <= 5; i++) 'P$i': preparedQty ?? countLimit,
    },
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'preparation completion coalesces directory and one owned comparison refresh without item reload',
    (t) async {
      final g = PartialUploadGateway()..preparationComplete = false;
      addTearDown(g.events.close);
      g.branches = [
        {
          'branch': 'SAMA',
          'sections': [
            {
              'category': 'General',
              'ready': true,
              'preparation_complete': false,
              'preparation_version': g.preparationVersion,
              'phase': 'working',
              'verifier': '1025',
            },
          ],
        },
      ];
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      await c.record(c.products.first, '0001', 2);
      final before = g.calls.length;
      g.preparationComplete = true;
      (g.branches.single['sections'] as List).single['preparation_complete'] =
          true;
      (g.branches.single['sections'] as List).single['preparation_version'] =
          g.preparationVersion;
      for (var i = 0; i < 100; i++) {
        g.events.add(null);
      }
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      expect(c.canFinish, isTrue);
      expect(c.quantity('P1'), 2);
      expect(g.calls.length - before, 2);
      expect(g.calls.last['p_action'], 'limits');
      expect(g.calls.where((x) => x['p_action'] == 'claim').length, 1);
      c.dispose();
    },
  );
  test(
    'partially uploaded product counts stay offline; finish waits, but partial save and handoff work',
    () async {
      final g = PartialUploadGateway()..preparationComplete = false;
      addTearDown(g.events.close);
      var c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      expect(c.canFinish, isFalse);
      g.offline = true;
      final calls = g.calls.length;
      for (var i = 1; i <= 5; i++) {
        await c.record(c.lookup('000$i').single, '000$i', i);
      }
      await expectLater(c.synchronize(), throwsStateError);
      expect(c.uncertain, isFalse);
      expect(g.calls.length, calls);
      c.dispose();
      c = VerificationController(g, '2026-12-10');
      addTearDown(c.dispose);
      await c.start();
      expect(c.counts.length, 5);
      expect(c.canFinish, isFalse);
      g.offline = false;
      await c.synchronize(leave: true);
      expect(c.hasWork, isFalse);
      await c.acquire('SAMA', 'General', 'Next verifier');
      expect(c.counts.length, 5);
      expect(c.canFinish, isFalse);
    },
  );

  test(
    'authoritative premature finish refusal keeps counts editable and clears rejected intent',
    () async {
      final g = Gateway();
      addTearDown(g.events.close);
      final c = VerificationController(g, '2026-12-10');
      addTearDown(c.dispose);
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      final product = c.lookup('0001').single;
      await c.record(product, '0001', 2);
      g.rejectEarlyFinish = true;
      await expectLater(c.synchronize(), throwsA(isA<PostgrestException>()));
      expect(c.uncertain, isFalse);
      expect(c.fenced, isFalse);
      expect(c.canFinish, isFalse);
      await c.record(product, '0001', 1);
      expect(c.quantity(product.code), 3);
      g.rejectEarlyFinish = false;
      await c.heartbeat();
      expect(c.canFinish, isTrue);
      await c.synchronize();
      expect(c.hasWork, isFalse);
    },
  );

  testWidgets(
    'mobile scans after partial preparation upload and finish unlocks live without losing counts',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = PartialUploadGateway()..preparationComplete = false;
      addTearDown(g.events.close);
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', '1025');
      setup.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(
            controller: c,
            verifierNames: const [],
            onHome: () {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.text('Scan product'), findsOneWidget);
      expect(
        find.text(VerificationController.waitingForPreparation),
        findsOneWidget,
      );
      final finish = find.byKey(const ValueKey('verification-finish'));
      expect(t.widget<OutlinedButton>(finish).onPressed, isNull);
      await c.record(c.lookup('0001').single, '0001', 2);
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 2);
      g.preparationComplete = true;
      await c.heartbeat();
      await t.pumpAndSettle();
      expect(t.widget<OutlinedButton>(finish).onPressed, isNotNull);
      expect(
        find.text(VerificationController.waitingForPreparation),
        findsNothing,
      );
      expect(c.quantity('P1'), 2);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
