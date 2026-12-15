import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'blind_verification_test.dart' show Gateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'scanner Employee ID uses numeric keyboard, retains zeros, rejects names/fractions and filters cached choices',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'verification-names-v1:account-a': [
          'Old Name',
          '1025',
          '001200',
          '12.5',
        ],
      });
      final g = Gateway()
        ..branches = [
          {
            'branch': 'SAMA',
            'sections': [
              {'category': 'General', 'ready': true, 'phase': 'available'},
            ],
          },
        ];
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: VerificationPage(controller: c, onHome: () {}),
        ),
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
      await t.tap(find.text('General'));
      await t.pumpAndSettle();
      expect(c.workspace!['verifier'], '001200');
      expect(
        g.calls.where((p) => p['p_action'] == 'claim').single['p_verifier'],
        '001200',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('verification-names-v1:account-a'),
        contains('Old Name'),
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets(
    'legacy owned scanner work resumes offline without renaming; next session requires numeric ID',
    (t) async {
      final g = Gateway();
      final initial = VerificationController(g, '2026-12-10');
      await initial.start();
      await initial.acquire('SAMA', 'General', 'Old Name');
      await initial.record(initial.lookup('0001').single, '0001', 1);
      initial.dispose();
      final calls = g.calls.length;
      g.offline = true;
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      expect(c.workspace!['verifier'], 'Old Name');
      expect(c.quantity('P1'), 1);
      expect(find.byKey(const ValueKey('scanner-employee-id')), findsNothing);
      expect(
        g.calls.skip(calls).where((p) => p['p_action'] == 'claim'),
        isEmpty,
      );
      g.offline = false;
      await c.synchronize(leave: true);
      await t.pumpAndSettle();
      expect(c.hasWork, false);
      expect(find.text('Who is scanning?'), findsOneWidget);
      expect(
        t
            .widget<TextField>(
              find.byKey(const ValueKey('scanner-employee-id')),
            )
            .controller!
            .text,
        isEmpty,
      );
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
}
