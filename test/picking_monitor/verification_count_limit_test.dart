import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/store_verification_page.dart';
import 'store_verification_page_test.dart' show DesktopVerificationGateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'desktop repeated scans and edited totals use the same hidden ceiling',
    (t) async {
      t.view.physicalSize = const Size(1280, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = DesktopVerificationGateway()..countLimit = 3;
      final initial = VerificationController(g, '2026-12-10');
      await initial.start();
      await initial.acquire('HRT Center', 'General', 'Verifier');
      await initial.record(initial.products.first, '0001', 2);
      initial.dispose();
      g.offline = true;
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: c)),
      );
      await t.pumpAndSettle();
      final scan = find.widgetWithText(TextField, 'Barcode');
      await t.enterText(scan, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      final qty = find.byKey(const ValueKey('verification-duplicate-qty'));
      final calls = g.calls.length;
      await t.enterText(qty, '4');
      await t.pumpAndSettle();
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 2);
      expect(find.text(VerificationCountError.invalidQuantity), findsOneWidget);
      expect(find.textContaining('Required'), findsNothing);
      expect(find.text('3'), findsNothing);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(qty).controller!.text, '4');
      await t.enterText(qty, '3');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 3);
      expect(t.widget<TextField>(scan).focusNode!.hasFocus, true);
      await t.enterText(scan, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      await t.enterText(qty, '4');
      await t.pumpAndSettle();
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 3);
      expect(find.text(VerificationCountError.invalidQuantity), findsOneWidget);
      expect(g.calls.length, calls);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
    },
  );
}
