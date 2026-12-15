import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'blind_verification_test.dart' show Gateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'double save cannot bypass a cumulative ceiling or overwrite persisted totals',
    () async {
      final g = Gateway()..countLimit = 3;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      final first = c.record(c.products.first, '0001', 2);
      await expectLater(
        c.record(c.products.first, '0001', 2),
        throwsStateError,
      );
      await first;
      expect(c.quantity('P1'), 2);
      await expectLater(
        c.record(c.products.first, '0001', 10000001),
        throwsA(isA<VerificationCountError>()),
      );
      expect(c.quantity('P1'), 2);
      c.dispose();
      await g.events.close();
    },
  );
  test(
    'offline cumulative totals and replacements cannot exceed the order, including after restart',
    () async {
      final g = Gateway()..countLimit = 3;
      var c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      g.offline = true;
      final calls = g.calls.length;
      final p = c.products.first;
      await c.record(p, '0001', 2);
      await expectLater(
        c.record(p, '0001', 2),
        throwsA(isA<VerificationCountError>()),
      );
      expect(c.quantity('P1'), 2);
      await c.record(p, '0001', 1);
      await expectLater(
        c.record(p, '0001', 1),
        throwsA(isA<VerificationCountError>()),
      );
      await expectLater(
        c.record(p, '0001', 4, replace: true),
        throwsA(isA<VerificationCountError>()),
      );
      expect(c.quantity('P1'), 3);
      expect(g.calls.length, calls);
      c.dispose();
      c = VerificationController(g, '2026-12-10');
      await c.start();
      final afterRestart = g.calls.length;
      await expectLater(
        c.record(c.products.first, '0001', 0.1),
        throwsA(isA<VerificationCountError>()),
      );
      await c.record(c.products.first, '0001', 1, replace: true);
      await c.record(c.products.first, '0001', 2);
      await c.record(c.products.first, '0001', 0, replace: true);
      expect(c.quantity('P1'), 0);
      expect(g.calls.length, afterRestart);
      c.dispose();
      await g.events.close();
    },
  );
  test(
    'legacy offline sessions fail closed then load limits once without replacing saved counts',
    () async {
      final g = Gateway()
        ..includeLimits = false
        ..countLimit = 3;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      c.workspace!['counts'] = [
        {'item_code': 'P1', 'qty': 2, 'barcode': '0001'},
      ];
      g.offline = true;
      await expectLater(
        c.record(c.products.first, '0001', 1),
        throwsA(isA<VerificationCountError>()),
      );
      expect(c.quantity('P1'), 2);
      g.offline = false;
      await c.record(c.products.first, '0001', 1);
      final calls = g.calls.length;
      g.offline = true;
      await expectLater(
        c.record(c.products.first, '0001', 1),
        throwsA(isA<VerificationCountError>()),
      );
      expect(g.calls.length, calls);
      expect(c.quantity('P1'), 3);
      c.dispose();
      await g.events.close();
    },
  );
  test(
    'definitive server overcount refusal unfreezes editing, preserving counts and uncertain receipts',
    () async {
      final g = Gateway()..countLimit = 3;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      await c.record(c.products.first, '0001', 3);
      g.lostReply = true;
      await expectLater(c.synchronize(), throwsA(anything));
      final frozen = jsonEncode(c.workspace!['pending']);
      expect(c.uncertain, true);
      expect(jsonEncode(c.workspace!['pending']), frozen);
      g.rejectCount = true;
      await expectLater(
        c.synchronize(),
        throwsA(isA<VerificationCountError>()),
      );
      expect(c.uncertain, false);
      expect(c.fenced, false);
      expect(c.quantity('P1'), 3);
      g.rejectCount = false;
      await c.record(c.products.first, '0001', 2, replace: true);
      expect(c.quantity('P1'), 2);
      c.dispose();
      await g.events.close();
    },
  );
  testWidgets(
    'mobile overcount dialog hides limit and keeps input and previous count for correction',
    (t) async {
      final g = Gateway()..countLimit = 3;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', '1025');
      await setup.record(setup.products.first, '0001', 2);
      setup.dispose();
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
      await t.tap(find.text('Continue saved counts'));
      await t.pumpAndSettle();
      await t.tap(find.text('Scan product'));
      await t.pumpAndSettle();
      detect(['0001']);
      await t.pumpAndSettle();
      expect(find.text('Already scanned'), findsOneWidget);
      expect(find.text('Previously scanned: 2 BOX'), findsOneWidget);
      await t.enterText(find.byType(TextField), '4');
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(find.text(VerificationCountError.invalidQuantity), findsOneWidget);
      expect(c.quantity('P1'), 2);
      expect(find.textContaining('Required'), findsNothing);
      expect(find.text('3'), findsNothing);
      final alert = t.widget<AlertDialog>(find.byType(AlertDialog).last);
      expect(alert.backgroundColor, Colors.white);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '4');
      await t.enterText(find.byType(TextField), '3');
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 3);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Count saved on this device.'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
}
