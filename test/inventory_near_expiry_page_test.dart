import 'dart:io';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/data/repositories/inventory_near_expiry_repository.dart';
import 'package:daily_order/domain/entities/inventory_near_expiry.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/inventory_near_expiry_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/inventory_near_expiry_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import 'inventory_near_expiry_repository_test.dart';

Future<void> openInventoryExpiry(
  WidgetTester tester,
  InventoryExpiryFakeReader reader, {
  Size size = const Size(1440, 900),
  Future<void> Function(InventoryExpiryReport, List<InventoryExpiryRow>)?
  onExport,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RepaintBoundary(
          key: const ValueKey('inventory-expiry-capture'),
          child: InventoryNearExpiryPage(
            repository: InventoryNearExpiryRepository(reader),
            now: DateTime.utc(2026, 12, 4),
            onExport: onExport,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final e in {
      'Roboto': 'Roboto-Regular.ttf',
      'Ahem': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final file = File('$root/bin/cache/artifacts/material_fonts/${e.value}');
      if (file.existsSync()) {
        await (FontLoader(
          e.key,
        )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });
  tearDown(() => StoreBranchIdentityRegistry.groups.value = {});
  testWidgets(
    'Inventory grid and export keep confirmed unmerged projects separate',
    (tester) async {
      final reader = InventoryExpiryFakeReader();
      reader.entries['SAMA'] = [
        receivedEntry('a', quantity: 3, project: 'Front shelves'),
        receivedEntry('b', quantity: 3, project: 'Back store'),
      ];
      List<InventoryExpiryRow>? exported;
      await openInventoryExpiry(
        tester,
        reader,
        onExport: (_, rows) async => exported = rows,
      );
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      expect(grid.source.rows.length, 2);
      expect(
        grid.source.rows.map(
          (row) => row
              .getCells()
              .singleWhere((c) => c.columnName == 'Projects')
              .value,
        ),
        containsAll(['Front shelves', 'Back store']),
      );
      await tester.tap(find.byKey(const ValueKey('inventory-expiry-export')));
      await tester.pumpAndSettle();
      expect(exported!.length, 2);
      expect(exported!.map((r) => r.quantity), [3, 3]);
      expect(reader.entries['SAMA']!.length, 2);
      expect(tester.takeException(), null);
    },
  );
  testWidgets(
    'current month, confirmed-only grid, column filters and resizing',
    (tester) async {
      final reader = InventoryExpiryFakeReader();
      await openInventoryExpiry(tester, reader);
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('Branch status'), findsOneWidget);
      expect(find.text('Asharej Branch'), findsNothing);
      expect(find.text('999'), findsNothing);
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      expect(grid.allowFiltering, true);
      expect(grid.allowColumnsResizing, true);
      expect(grid.source.rows.length, 2);
      expect(find.byType(SelectableText), findsWidgets);
      expect(tester.takeException(), null);
    },
  );
  testWidgets(
    'branches appear in dialog only; filters, search, live group71 formatting',
    (tester) async {
      await openInventoryExpiry(tester, InventoryExpiryFakeReader());
      await tester.tap(find.byKey(const ValueKey('inventory-expiry-branches')));
      await tester.pumpAndSettle();
      expect(find.text('Asharej Branch'), findsOneWidget);
      StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': '71'};
      await tester.pumpAndSettle();
      expect(find.text('71 Asharej Branch'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Unfinished'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('inventory-expiry-branch-SAMA')),
        findsNothing,
      );
      expect(
        find.text('Waiting for Confirm month', findRichText: true),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const ValueKey('inventory-expiry-branch-search')),
        '71 Asharej',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('inventory-expiry-branch-Asharej Branch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('inventory-expiry-branch-Empty Branch')),
        findsNothing,
      );
      expect(tester.takeException(), null);
    },
  );
  testWidgets(
    'choose confirmed branch and search; export exactly matches product scope',
    (tester) async {
      List<InventoryExpiryRow>? exported;
      InventoryExpiryReport? report;
      await openInventoryExpiry(
        tester,
        InventoryExpiryFakeReader(),
        onExport: (r, rows) async {
          report = r;
          exported = rows;
        },
      );
      await tester.tap(find.byKey(const ValueKey('inventory-expiry-branches')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('inventory-expiry-branch-SAMA')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('inventory-expiry-branches-dialog')),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const ValueKey('inventory-expiry-search')),
        'Panadol',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('inventory-expiry-export')));
      await tester.pumpAndSettle();
      expect(exported!.length, 1);
      expect(exported!.single.quantity, closeTo(1 + 2 / 3, .00001));
      expect(report!.branches.length, 3);
    },
  );
  testWidgets('Excel column filters are respected by export, beyond search', (
    tester,
  ) async {
    List<InventoryExpiryRow>? exported;
    await openInventoryExpiry(
      tester,
      InventoryExpiryFakeReader(),
      onExport: (_, rows) async {
        exported = rows;
      },
    );
    final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
    grid.source.addFilter(
      'Item Code',
      const FilterCondition(type: FilterType.equals, value: 'P2'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('inventory-expiry-export')));
    await tester.pumpAndSettle();
    expect(exported!.map((r) => r.first.itemCode), ['P2']);
  });
  testWidgets(
    'historical month selection loads project month, not expiry month',
    (tester) async {
      final reader = InventoryExpiryFakeReader();
      await openInventoryExpiry(tester, reader);
      await tester.tap(find.byKey(const ValueKey('inventory-expiry-month')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expiry-picker-month-10')));
      await tester.pumpAndSettle();
      expect(find.text('October 2026'), findsOneWidget);
      expect(reader.calls.last.$2, DateTime(2026, 10));
      expect(find.byType(InventoryNearExpiryGrid), findsOneWidget);
    },
  );
  testWidgets(
    'failed branch read blocks export instead of showing incomplete success; retry works',
    (tester) async {
      final reader = InventoryExpiryFakeReader()..failPending = true;
      await openInventoryExpiry(tester, reader);
      expect(find.text('Could not load the complete month'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('inventory-expiry-export')),
            )
            .onPressed,
        null,
      );
      expect(find.byType(SfDataGrid), findsNothing);
      reader.failPending = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byType(SfDataGrid), findsOneWidget);
    },
  );
  testWidgets(
    'no confirmations is an explicit empty state with status dialog still available',
    (tester) async {
      final reader = InventoryExpiryFakeReader()..confirmations.clear();
      await openInventoryExpiry(tester, reader);
      expect(find.text('No confirmed submissions yet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('inventory-expiry-branches')));
      await tester.pumpAndSettle();
      expect(find.text('Branch status'), findsNWidgets(3));
      expect(
        find.textContaining('Waiting for Confirm month'),
        findsNWidgets(2),
      );
    },
  );
  for (final size in [const Size(1440, 900), const Size(390, 844)]) {
    testWidgets('page and branch dialog render at ${size.width}', (
      tester,
    ) async {
      await openInventoryExpiry(
        tester,
        InventoryExpiryFakeReader(),
        size: size,
      );
      expect(tester.takeException(), null);
      await expectLater(
        find.byKey(const ValueKey('inventory-expiry-capture')),
        matchesGoldenFile(
          'goldens/inventory_near_expiry_${size.width.toInt()}.png',
        ),
      );
      final button = find.byKey(const ValueKey('inventory-expiry-branches'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
      await expectLater(
        find.byKey(const ValueKey('inventory-expiry-branches-dialog')),
        matchesGoldenFile(
          'goldens/inventory_near_expiry_branches_${size.width.toInt()}.png',
        ),
      );
    });
  }
}
