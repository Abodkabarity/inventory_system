import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:picking_verification/workspace_visuals.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/store_verification_page.dart';
import 'store_verification_page_test.dart' show DesktopVerificationGateway;

class PartiallyUploadedDesktopGateway extends DesktopVerificationGateway {
  @override
  Map<String, dynamic> get comparison => {
    ...super.comparison,
    'prepared_counts': {'P1': 100},
  };
}

class WaitingUploadDesktopGateway extends DesktopVerificationGateway {
  bool uploaded = false;
  @override
  String get preparationVersion => 'upload:$uploaded';
  @override
  Map<String, dynamic> get comparison => {
    ...super.comparison,
    'prepared_counts': uploaded ? {'P1': 2} : <String, num>{},
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'web scanning known unuploaded product asks for upload, then accepts same product after heartbeat',
    (t) async {
      final g = WaitingUploadDesktopGateway()..preparationComplete = false;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('HRT Center', 'General', '1025');
      setup.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: c)),
      );
      await t.pumpAndSettle();
      final barcode = find.widgetWithText(TextField, 'Barcode');
      await t.enterText(barcode, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      expect(
        find.text(VerificationController.productNotUploaded),
        findsOneWidget,
      );
      expect(find.text('Wrong product'), findsNothing);
      expect(c.counts, isEmpty);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      final token = c.claim;
      g.uploaded = true;
      await c.heartbeat();
      await t.pumpAndSettle();
      await t.enterText(barcode, '');
      await t.enterText(barcode, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      expect(
        find.text(VerificationController.productNotUploaded),
        findsNothing,
      );
      expect(find.text('Product one'), findsWidgets);
      expect(c.claim, token);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('short warning remains usable on narrow enlarged-text screens', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    bool? result;
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showVerificationShortCount(
                  context,
                  productName:
                      'A long pharmacy product name with extended package details',
                  expected: 4,
                  total: 3,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Confirm'), findsNothing);
    await t.tap(find.text('Review again'));
    await t.pumpAndSettle();
    expect(result, false);
    expect(find.byType(AlertDialog), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'web undercount has Review again only; inputs remain and only the prepared total saves',
    (t) async {
      t.view.physicalSize = const Size(1280, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = DesktopVerificationGateway()
        ..countLimit = 4
        ..preparedQty = 2;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('HRT Center', 'General', 'Verifier');
      await setup.record(setup.products.first, '0001', 1);
      setup.dispose();
      g.offline = true;
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: c)),
      );
      await t.pumpAndSettle();
      final barcode = find.widgetWithText(TextField, 'Barcode');
      final qty = find.byKey(const ValueKey('verification-duplicate-qty'));
      final calls = g.calls.length;
      await t.enterText(barcode, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      await t.enterText(qty, '3');
      await t.pumpAndSettle();
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(find.textContaining('Order quantity:'), findsNothing);
      expect(find.textContaining('Prepared quantity:'), findsNothing);
      expect(find.text('Your counted total: 3 BOX'), findsOneWidget);
      expect(c.quantity('P1'), 1);
      await t.tap(find.text('Review again'));
      await t.pumpAndSettle();
      expect(find.text('Product one'), findsWidgets);
      expect(t.widget<TextField>(qty).controller!.text, '3');
      expect(t.widget<TextField>(barcode).controller!.text, '0001');
      expect(t.widget<TextField>(qty).focusNode!.hasFocus, true);
      await t.enterText(qty, '2');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 2);
      expect(find.text('Please check the quantity'), findsNothing);
      expect(t.widget<TextField>(barcode).focusNode!.hasFocus, true);
      // Editing compares with the prepared total, without revealing it.
      await c.record(c.products.first, '0001', 0, replace: true);
      await t.enterText(barcode, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      await t.enterText(qty, '1');
      await t.pumpAndSettle();
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(find.text('Confirm'), findsNothing);
      await t.tap(find.text('Review again'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 0);
      expect(g.calls.length, calls);
      expect(t.widget<TextField>(barcode).controller!.text, '0001');
      expect(t.widget<TextField>(qty).controller!.text, '1');
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'web immediately warns on 3 against uploaded 100 while section is still in progress',
    (t) async {
      t.view.physicalSize = const Size(1280, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = PartiallyUploadedDesktopGateway()
        ..preparationComplete = false
        ..countLimit = 100;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('HRT Center', 'General', '1025');
      setup.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: c)),
      );
      await t.pumpAndSettle();
      final barcode = find.widgetWithText(TextField, 'Barcode');
      final qty = find.widgetWithText(TextField, 'Counted Qty to add');
      final before = g.calls.length;
      await t.enterText(barcode, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      await t.enterText(qty, '3');
      await t.pump();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.text('Please check the quantity'), findsOneWidget);
      expect(find.text('Your counted total: 3 BOX'), findsOneWidget);
      expect(find.text('Confirm'), findsNothing);
      expect(c.counts, isEmpty);
      await t.tap(find.text('Review again'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(qty).controller!.text, '3');
      expect(t.widget<TextField>(barcode).controller!.text, '0001');
      expect(c.preparationComplete, false);
      expect(g.calls.length, before);
      await t.pumpWidget(const SizedBox());
    },
  );
}
