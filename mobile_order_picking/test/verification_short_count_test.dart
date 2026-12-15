import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'blind_verification_test.dart' show Gateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'short review uses cumulative order total offline; review does not save, confirm saves exact lower total',
    () async {
      final g = Gateway()..countLimit = 4;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', 'Verifier');
      g.offline = true;
      final calls = g.calls.length;
      final p = c.products.first;
      var reviews = 0;
      expect(
        await c.record(
          p,
          '0001',
          3,
          reviewShort: (review) async {
            reviews++;
            expect(review.expected, 4);
            expect(review.total, 3);
            return false;
          },
        ),
        false,
      );
      expect(c.counts, isEmpty);
      expect(
        await c.record(
          p,
          '0001',
          3,
          reviewShort: (review) async {
            reviews++;
            return true;
          },
        ),
        true,
      );
      expect(c.quantity('P1'), 3);
      // The aggregate reaches 4, despite adding just 1 on this scan: no warning.
      expect(
        await c.record(
          p,
          '0001',
          1,
          reviewShort: (_) async {
            fail('Exact order total must not warn');
          },
        ),
        true,
      );
      expect(c.quantity('P1'), 4);
      expect(
        await c.record(
          p,
          '0001',
          2,
          replace: true,
          reviewShort: (review) async {
            reviews++;
            expect(review.total, 2);
            return false;
          },
        ),
        false,
      );
      expect(c.quantity('P1'), 4);
      await c.record(
        p,
        '0001',
        0,
        replace: true,
        reviewShort: (review) async {
          reviews++;
          expect(review.total, 0);
          return true;
        },
      );
      expect(c.quantity('P1'), 0);
      await expectLater(
        c.record(
          p,
          '0001',
          5,
          reviewShort: (_) async {
            fail('Overcount may not be confirmed');
          },
        ),
        throwsA(isA<VerificationCountError>()),
      );
      expect(reviews, 4);
      expect(g.calls.length, calls);
      c.dispose();
      await g.events.close();
    },
  );
  test(
    'handoff while confirmation is open fences save and concurrent writes stay locked',
    () async {
      final g = Gateway()..countLimit = 4;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', 'Verifier');
      final answer = Completer<bool>();
      final shown = Completer<void>();
      final save = c.record(
        c.products.first,
        '0001',
        3,
        reviewShort: (_) {
          shown.complete();
          return answer.future;
        },
      );
      await shown.future;
      await expectLater(
        c.record(c.products.first, '0001', 1),
        throwsStateError,
      );
      c.fenced = true;
      answer.complete(true);
      await expectLater(save, throwsStateError);
      expect(c.counts, isEmpty);
      c.dispose();
      await g.events.close();
    },
  );
  testWidgets(
    'mobile short alarm has no Confirm and preserves input until the order total is entered',
    (t) async {
      final g = Gateway()..countLimit = 4;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', 'Verifier');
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
      expect(find.text('Order quantity: 4 BOX'), findsOneWidget);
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
      await t.enterText(find.byType(TextField), '4');
      await t.tap(find.text('Save count'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 4);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Count saved on this device.'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
}
