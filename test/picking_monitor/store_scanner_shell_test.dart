import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/presentation/store_dashboard/page/store_scanner_shell_page.dart';

void main() {
  testWidgets(
    'scanner shell only constructs verification and provides explicit sign out',
    (t) async {
      var loads = 0, logouts = 0;
      await t.pumpWidget(
        MaterialApp(
          home: StoreScannerShellPage(
            verification: const Text('Verification Scanning'),
            loadMetadata: () async {
              loads++;
            },
            onLogout: () async {
              logouts++;
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(loads, 1);
      expect(find.text('Verification Scanning'), findsOneWidget);
      for (final option in [
        'Dashboard',
        'Transfer Report',
        'Product Movement',
        'Branch Order',
        'Stock Check',
        'Preparation monitor',
        'Recall',
      ]) {
        expect(find.text(option), findsNothing);
      }
      await t.tap(find.text('Sign out'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(logouts, 0);
      await t.tap(find.text('Sign out'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await t.pumpAndSettle();
      expect(logouts, 1);
    },
  );
}
