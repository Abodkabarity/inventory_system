import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'blind_verification_test.dart' show Gateway;

class DelayedComparisonGateway extends Gateway {
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> p) async {
    if (p['p_action'] == 'limits') {
      entered.complete();
      await release.future;
    }
    return super.rpc(name, p);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'comparison refresh cannot restore a count deleted during its request',
    () async {
      final g = DelayedComparisonGateway()
        ..countLimit = 4
        ..preparedQty = 1;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      await c.record(c.products.first, '0001', 1);
      g.preparedQty = 2;
      g.branches = [
        {
          'branch': 'SAMA',
          'sections': [
            {
              'category': 'General',
              'phase': 'working',
              'verifier': '1025',
              'preparation_complete': true,
              'preparation_version': g.preparationVersion,
            },
          ],
        },
      ];
      final refresh = c.refresh();
      await g.entered.future;
      final remove = c.removeCount('P1');
      expect(c.quantity('P1'), 1);
      g.release.complete();
      await Future.wait([refresh, remove]);
      expect(c.counts, isEmpty);
      expect(c.workspace!['prepared_counts']['P1'], 2);
      c.dispose();
      await g.events.close();
    },
  );
  test(
    'prepared total is the reference; lower and higher mismatches cannot be confirmed',
    () async {
      final g = Gateway()
        ..countLimit = 4
        ..preparedQty = 2;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      g.offline = true;
      final calls = g.calls.length;
      final p = c.products.first;
      var reviews = 0;
      Future<bool> warning(VerificationShortCount r) async {
        reviews++;
        expect(r.expected, 2);
        return true;
      }

      expect(await c.record(p, '0001', 1, reviewShort: warning), false);
      expect(c.counts, isEmpty);
      expect(await c.record(p, '0001', 3, reviewShort: warning), false);
      expect(c.counts, isEmpty);
      expect(await c.record(p, '0001', 2, reviewShort: warning), true);
      expect(c.quantity('P1'), 2);
      expect(await c.record(p, '0001', 1, reviewShort: warning), false);
      expect(c.quantity('P1'), 2);
      expect(
        await c.record(p, '0001', 0, replace: true, reviewShort: warning),
        false,
      );
      expect(c.quantity('P1'), 2);
      expect(reviews, 4);
      expect(g.calls.length, calls);
      c.dispose();
      await g.events.close();
    },
  );
  test(
    'unuploaded counts are refused; preparation upload unlocks the same product',
    () async {
      final g = Gateway()
        ..countLimit = 2
        ..preparedQty = 1
        ..preparationComplete = false;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      await expectLater(
        c.record(
          c.products.first,
          '0001',
          1,
          reviewShort: (_) async {
            fail('No preparation uploaded yet');
          },
        ),
        throwsA(isA<VerificationCountError>()),
      );
      expect(c.counts, isEmpty);
      g.preparationComplete = true;
      await c.heartbeat();
      expect(
        await c.record(
          c.products.first,
          '0001',
          1,
          reviewShort: (_) async {
            fail('Count matches the uploaded preparation');
          },
        ),
        true,
      );
      expect(c.quantity('P1'), 1);
      final calls = g.calls.length;
      g.offline = true;
      expect(
        await c.record(
          c.products.first,
          '0001',
          1,
          replace: true,
          reviewShort: (_) async {
            fail('1 prepared = 1 counted, despite order 2');
          },
        ),
        true,
      );
      expect(g.calls.length, calls);
      c.dispose();
      await g.events.close();
    },
  );
  test(
    'changed preparation revision refreshes cached reference and preserves saved counts',
    () async {
      final g = Gateway()
        ..countLimit = 4
        ..preparedQty = 1;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      await c.record(c.products.first, '0001', 1);
      g.preparedQty = 2;
      await c.heartbeat();
      expect(c.quantity('P1'), 1);
      expect(
        await c.record(
          c.products.first,
          '0001',
          2,
          replace: true,
          reviewShort: (_) async {
            fail('Matches updated preparation');
          },
        ),
        true,
      );
      c.dispose();
      await g.events.close();
    },
  );
  test('handoff while mismatch warning is open fences count changes', () async {
    final g = Gateway()
      ..countLimit = 4
      ..preparedQty = 2;
    final c = VerificationController(g, '2026-12-10');
    await c.start();
    await c.acquire('SAMA', 'General', '1025');
    final answer = Completer<bool>();
    final shown = Completer<void>();
    final save = c.record(
      c.products.first,
      '0001',
      1,
      reviewShort: (_) {
        shown.complete();
        return answer.future;
      },
    );
    await shown.future;
    c.fenced = true;
    answer.complete(false);
    await expectLater(save, throwsStateError);
    expect(c.counts, isEmpty);
    c.dispose();
    await g.events.close();
  });
  testWidgets(
    'mobile short alarm has no Confirm and preserves input until the prepared total is entered',
    (t) async {
      final g = Gateway()
        ..countLimit = 4
        ..preparedQty = 1;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', '1025');
      setup.dispose();
      g.offline = true;
      final c = VerificationController(g, '2026-12-10');
      late ValueChanged<List<String>> detect;
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(
            controller: c,
            onHome: () {},
            cameraBuilder: (d) {
              detect = d;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('Scan product'));
      await t.pumpAndSettle();
      detect(['0001']);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '3');
      await t.tap(find.text('Save count'));
      await t.pumpAndSettle();
      expect(find.textContaining('Order quantity:'), findsNothing);
      expect(find.textContaining('Prepared quantity:'), findsNothing);
      expect(find.text('Your counted total: 3 BOX'), findsOneWidget);
      expect(c.counts, isEmpty);
      expect(
        t.widget<AlertDialog>(find.byType(AlertDialog).last).backgroundColor,
        Colors.white,
      );
      await t.tap(find.text('Review again'));
      await t.pumpAndSettle();
      expect(find.text('Product 1'), findsOneWidget);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '3');
      expect(
        t.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        true,
      );
      expect(find.text('Order quantity: 4 BOX'), findsNothing);
      expect(c.counts, isEmpty);
      await t.tap(find.text('Save count'));
      await t.pumpAndSettle();
      expect(find.text('Confirm'), findsNothing);
      expect(c.counts, isEmpty);
      await t.tap(find.text('Review again'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '1');
      await t.tap(find.text('Save count'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Count saved on this device.'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
}
