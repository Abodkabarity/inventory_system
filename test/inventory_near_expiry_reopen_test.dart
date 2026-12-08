import 'dart:convert';
import 'dart:io';
import 'package:daily_order/data/repositories/inventory_near_expiry_repository.dart';
import 'package:daily_order/domain/entities/inventory_near_expiry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'inventory_near_expiry_repository_test.dart';
import 'inventory_near_expiry_page_test.dart' show openInventoryExpiry;

class ReopenReader extends InventoryExpiryFakeReader
    implements InventoryExpiryMonthActions {
  final pending = <String>[];
  int saves = 0, recoveries = 0;
  String? reason;
  bool uncertain = false, reconfirmed = false;
  @override
  Future<List<String>> pendingReopens() async => List.of(pending);
  @override
  Future<void> reopen(
    InventoryExpiryBranch branch,
    DateTime month,
    String note,
  ) async {
    saves++;
    reason = note;
    expect(branch.revision, 1);
    expect(branch.confirmedAt, isNotNull);
    expect(month, DateTime(2026, 12));
    if (uncertain) {
      pending.add(branch.name);
      throw StateError('The last save is still being checked.');
    }
    confirmations.remove(branch.name);
  }

  @override
  Future<void> recoverReopen(String branch, DateTime month) async {
    recoveries++;
    pending.remove(branch);
    if (!reconfirmed) confirmations.remove(branch);
  }
}

Future<void> requestReopen(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('inventory-expiry-branches')));
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey('inventory-expiry-reopen-Asharej Branch')),
    findsNothing,
  );
  await tester.tap(find.byKey(const ValueKey('inventory-expiry-reopen-SAMA')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final family in ['Ahem', 'Roboto']) {
      await (FontLoader(family)..addFont(
            File(
              '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  testWidgets(
    'cancel and missing reason do not write; reopening retains source data and removes unconfirmed rows from export',
    (tester) async {
      final reader = ReopenReader();
      final original = jsonEncode(reader.entries);
      await openInventoryExpiry(tester, reader);
      await requestReopen(tester);
      final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(dialog.backgroundColor, Colors.white);
      final action = find.byKey(
        const ValueKey('inventory-expiry-confirm-reopen'),
      );
      expect(
        tester.widget<FilledButton>(action).style!.foregroundColor!.resolve({}),
        Colors.white,
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Please enter a short reason.'), findsOneWidget);
      expect(reader.saves, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(reader.saves, 0);
      await requestReopen(tester);
      await tester.enterText(
        find.byKey(const ValueKey('inventory-expiry-reopen-reason')),
        'Branch has not finished',
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(reader.saves, 1);
      expect(reader.reason, 'Branch has not finished');
      expect(jsonEncode(reader.entries), original);
      expect(find.text('No confirmed submissions yet'), findsOneWidget);
      expect(
        find.textContaining('Ask the branch to refresh, finish its Near Check'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('inventory-expiry-branches')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('inventory-expiry-reopen-SAMA')),
        findsNothing,
      );
      expect(find.text('In progress'), findsNWidgets(3));
      expect(tester.takeException(), null);
    },
  );

  testWidgets(
    'uncertain save exposes recovery, blocks export and never starts another save',
    (tester) async {
      final reader = ReopenReader()..uncertain = true;
      await openInventoryExpiry(tester, reader);
      await requestReopen(tester);
      await tester.enterText(
        find.byKey(const ValueKey('inventory-expiry-reopen-reason')),
        'Please finish checking',
      );
      await tester.tap(
        find.byKey(const ValueKey('inventory-expiry-confirm-reopen')),
      );
      await tester.pumpAndSettle();
      expect(reader.saves, 1);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('inventory-expiry-export')),
            )
            .onPressed,
        null,
      );
      await tester.tap(
        find.byKey(const ValueKey('inventory-expiry-recover-SAMA')),
      );
      await tester.pumpAndSettle();
      expect(reader.saves, 1);
      expect(reader.recoveries, 1);
      expect(reader.pending, isEmpty);
      expect(find.text('No confirmed submissions yet'), findsOneWidget);
      expect(tester.takeException(), null);
    },
  );

  testWidgets(
    'old request recovery cannot describe a later confirmation as open',
    (tester) async {
      final reader = ReopenReader()..reconfirmed = true;
      reader.pending.add('SAMA');
      await openInventoryExpiry(tester, reader);
      await tester.tap(
        find.byKey(const ValueKey('inventory-expiry-recover-SAMA')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('has confirmed again'), findsOneWidget);
      expect(reader.confirmations['SAMA'], isNotNull);
      expect(reader.saves, 0);
    },
  );

  testWidgets('historical month has no reopen action', (tester) async {
    final reader = ReopenReader();
    await openInventoryExpiry(tester, reader);
    await tester.tap(find.byKey(const ValueKey('inventory-expiry-month')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expiry-picker-month-10')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('inventory-expiry-branches')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('inventory-expiry-reopen-SAMA')),
      findsNothing,
    );
    expect(reader.saves, 0);
  });

  testWidgets('reopen action and confirmation fit narrow screen', (
    tester,
  ) async {
    await openInventoryExpiry(
      tester,
      ReopenReader(),
      size: const Size(390, 844),
    );
    final branches = find.byKey(const ValueKey('inventory-expiry-branches'));
    await tester.ensureVisible(branches);
    await tester.tap(branches);
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('inventory-expiry-reopen-SAMA'));
    await tester.scrollUntilVisible(
      action,
      100,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('inventory-expiry-branch-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('Cancel branch confirmation?'), findsOneWidget);
    expect(tester.takeException(), null);
  });
}
