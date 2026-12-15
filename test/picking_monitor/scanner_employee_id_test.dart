import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/store_verification_page.dart';
import 'store_verification_page_test.dart' show DesktopVerificationGateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'Store scanner ID is numeric, preserves zeros, hides legacy choices and sends exact ID',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'verification-names-v1:desktop-verifier': [
          'Old Name',
          '1025',
          '001200',
          '12.5',
        ],
      });
      final g = DesktopVerificationGateway();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: c)),
      );
      await t.pumpAndSettle();
      final field = find.byKey(const ValueKey('scanner-employee-id'));
      expect(t.widget<TextField>(field).decoration!.hintText, 'Employee ID');
      expect(
        t.widget<TextField>(field).keyboardType,
        const TextInputType.numberWithOptions(signed: false, decimal: false),
      );
      expect(find.widgetWithText(ChoiceChip, 'Old Name'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, '12.5'), findsNothing);
      await t.enterText(field, '001200');
      await t.pumpAndSettle();
      for (final bad in ['Name', '12.5', '-1025', 'EMP1200']) {
        await t.enterText(field, bad);
        await t.pumpAndSettle();
        expect(t.widget<TextField>(field).controller!.text, '001200');
      }
      await t.ensureVisible(find.text('Continue'));
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('verification-names-v1:desktop-verifier'),
        contains('Old Name'),
      );
      await t.ensureVisible(find.text('Start scanning').first);
      await t.tap(find.text('Start scanning').first);
      await t.pumpAndSettle();
      expect(
        g.calls.where((p) => p['p_action'] == 'claim').single['p_verifier'],
        '001200',
      );
      expect(c.workspace!['verifier'], '001200');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
