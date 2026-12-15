import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/store_verification_page.dart';
import 'store_verification_page_test.dart' show DesktopVerificationGateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'full typed barcode opens saved total; cancel retains it and Update replaces offline',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = DesktopVerificationGateway()
        ..preparationComplete = false
        ..countLimit = 3;
      final seed = VerificationController(g, '2026-12-10');
      await seed.start();
      await seed.acquire('HRT Center', 'General', '1200');
      await seed.record(seed.products.single, '0001', 2);
      seed.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: c)),
      );
      await t.pumpAndSettle();
      final calls = g.calls.length;
      g.offline = true;
      final barcode = find.widgetWithText(TextField, 'Barcode');
      final field = find.byKey(const ValueKey('verification-duplicate-qty'));
      Future<void> scan() async {
        await t.enterText(barcode, '0001');
        await t.pump(const Duration(milliseconds: 220));
        await t.pumpAndSettle();
      }

      await scan();
      expect(find.text('Already scanned'), findsOneWidget);
      expect(find.text('Previously scanned: 2 BOX'), findsOneWidget);
      expect(t.widget<TextField>(field).controller!.text, '2');
      await t.enterText(field, '1');
      await t.tap(find.text('Cancel').last);
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 2);
      await scan();
      await t.enterText(field, '4');
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(find.text(VerificationCountError.invalidQuantity), findsOneWidget);
      expect(c.quantity('P1'), 2);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, '4');
      await t.enterText(field, '3');
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 3);
      expect(c.counts, hasLength(1));
      expect(g.calls.length, calls);
      expect(t.widget<TextField>(barcode).focusNode!.hasFocus, true);
      await t.pumpWidget(const SizedBox());
      final restored = VerificationController(g, '2026-12-10');
      await restored.start();
      expect(restored.quantity('P1'), 3);
      restored.dispose();
    },
  );
}
