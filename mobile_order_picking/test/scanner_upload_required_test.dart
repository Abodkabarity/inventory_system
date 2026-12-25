import 'package:flutter/material.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'verification_metadata_order_test.dart' show UploadedMetadataGateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'mobile asks for upload before showing quantity and opens it after live upload',
    (t) async {
      final g = UploadedMetadataGateway()
        ..preparationComplete = false
        ..preparedQty = 2;
      addTearDown(g.events.close);
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', '1025');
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
      await t.tap(find.text('Scan product'));
      await t.pumpAndSettle();
      detect(['0001']);
      await t.pumpAndSettle();
      expect(
        find.text(VerificationController.productNotUploaded),
        findsOneWidget,
      );
      expect(find.text('Wrong product'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      final token = c.claim;
      g.uploaded = true;
      await c.heartbeat();
      await t.pumpAndSettle();
      await t.tap(find.text('Scan product'));
      await t.pumpAndSettle();
      detect(['0001']);
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(c.claim, token);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  test(
    'unuploaded product is blocked including zero and offline; upload unlocks same claim; repeats compare uploaded total',
    () async {
      final g = UploadedMetadataGateway()
        ..preparationComplete = false
        ..preparedQty = 2
        ..countLimit = 4;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', '1025');
      addTearDown(() {
        c.dispose();
        g.events.close();
      });
      final p = c.products.first, token = c.claim;
      final blocked = throwsA(
        isA<VerificationCountError>().having(
          (e) => e.message,
          'message',
          VerificationController.productNotUploaded,
        ),
      );
      await expectLater(c.requireProductUpload(p), blocked);
      await expectLater(c.record(p, '0001', 0), blocked);
      g.offline = true;
      await expectLater(c.record(p, '0001', 2), blocked);
      expect(c.counts, isEmpty);
      g.offline = false;
      g.uploaded = true;
      await c.heartbeat();
      expect(c.claim, token);
      expect(c.canFinish, false);
      var warnings = 0;
      Future<bool> review(VerificationShortCount r) async {
        warnings++;
        return true;
      }

      final before = g.calls.length;
      expect(await c.record(p, '0001', 1, reviewShort: review), false);
      expect(await c.record(p, '0001', 3, reviewShort: review), false);
      expect(warnings, 2);
      expect(c.counts, isEmpty);
      expect(await c.record(p, '0001', 2, reviewShort: review), true);
      expect(await c.record(p, '0001', 1, reviewShort: review), false);
      expect(c.quantity('P1'), 2);
      expect(
        g.calls.length,
        before,
        reason: 'Uploaded references do not need a per-scan RPC',
      );
      g.preparedQty = 3;
      await c.heartbeat();
      expect(
        await c.record(p, '0001', 2, replace: true, reviewShort: review),
        false,
      );
      expect(
        await c.record(p, '0001', 3, replace: true, reviewShort: review),
        true,
      );
      expect(c.quantity('P1'), 3);
      expect(c.claim, token);
    },
  );
}
