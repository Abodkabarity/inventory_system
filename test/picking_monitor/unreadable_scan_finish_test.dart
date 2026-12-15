import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/store_verification_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_branch_dialog.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'store_verification_page_test.dart' show DesktopVerificationGateway;
import 'correction_recovery_test.dart' show RecoveryRepository;

class MissingGateway extends DesktopVerificationGateway {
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
            {'item_code': 'P1', 'name': 'Product one'},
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
    'desktop blocks missing scans, shows names without Qty and resumes barcode entry',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = MissingGateway()..countLimit = 1;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('HRT Center', 'General', 'Verifier');
      setup.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: c)),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Scanning is done'));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm'));
      await t.pumpAndSettle();
      expect(find.text('Products not scanned'), findsOneWidget);
      expect(find.text('Product one'), findsOneWidget);
      expect(find.text('P1'), findsOneWidget);
      expect(c.counts, isEmpty);
      expect(c.uncertain, false);
      expect(
        t.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      expect(find.textContaining('Order quantity:'), findsNothing);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/store_unscanned_products.png'),
      );
      await t.tap(find.text('Continue scanning'));
      await t.pumpAndSettle();
      final barcode = find.widgetWithText(TextField, 'Barcode');
      expect(t.widget<TextField>(barcode).focusNode!.hasFocus, true);
      await t.enterText(barcode, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      await t.enterText(
        find.widgetWithText(TextField, 'Counted Qty to add'),
        '1',
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 1);
      g.missing = false;
      await t.tap(find.text('Scanning is done'));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm'));
      await t.pumpAndSettle();
      expect(c.hasWork, false);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Store can save positive prepared Qty with an unreadable note without losing it in recovery',
    (t) async {
      t.view.physicalSize = const Size(1200, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final r = RecoveryRepository()
        ..loseReply = true
        ..offline = true;
      final c = PickingMonitorController(r);
      await c.start('2026-11-27');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickingBranchDialog(
              branchName: r.branches.first.branch,
              controller: c,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('review-001')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('store-correct-qty')), '2');
      await t.pumpAndSettle();
      expect(
        t
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Barcode unreadable'),
            )
            .value,
        true,
      );
      await t.tap(find.byKey(const ValueKey('store-save-qty')));
      await t.pumpAndSettle();
      expect(r.payloads.single[2], 2);
      expect(r.payloads.single[3], 'barcode_unreadable');
      final original = jsonEncode(r.payloads.single);
      await t.tap(find.byIcon(Icons.close).last);
      await t.pumpAndSettle();
      r.offline = false;
      await t.tap(find.byKey(const ValueKey('review-001')));
      await t.pumpAndSettle();
      expect(r.payloads.length, 1);
      expect(jsonEncode(r.payloads.single), original);
      expect(find.text('Saved · Prepared Qty 2'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await r.events.close();
    },
  );
}
