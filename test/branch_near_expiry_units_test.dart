import 'dart:io';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:daily_order/core/utils/stock_excel_report.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_count_page.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_entry_editor.dart';
import 'package:daily_order/presentation/branch_near_expiry/other_expiry_month_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import 'branch_near_expiry_test.dart' as fixture;

BranchExpiryProduct product({num ratio = 3}) => BranchExpiryProduct({
  'item_code': '16-01-00362',
  'unit': 'BOX',
  'subunit': 'STRIP',
  'subunit_count': ratio,
});
BranchExpiryEntry row(
  String id,
  String unit,
  num quantity, {
  String project = 'p1',
  String expiry = '2027-02-01',
}) => BranchExpiryEntry({
  ...fixture.expiryEntry(id, project, id, unit: unit, qty: quantity),
  'expiry_date': expiry,
});
fixture.ExpiryFake repository(List<BranchExpiryEntry> entries) =>
    fixture.ExpiryFake()
      ..entries = entries
      ..excelImportReady = true
      ..products[0] = product();
Finder quantity(String unit) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == unit,
);

Future<void> openCount(WidgetTester tester, fixture.ExpiryFake repo) async {
  await fixture.openPage(tester, repo, size: const Size(1900, 1000));
  await fixture.startNearCheck(tester);
  await tester.pumpAndSettle();
}

Future<void> editCount(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Edit Near Check entry').first);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'original scanner expiry rule is eight months after two months with project-scoped saved dates',
    () {
      final saved = [
        row('legacy', 'BOX', 1, expiry: '2023-02-25'),
        row('other', 'BOX', 1, project: 'p2', expiry: '2024-08-01'),
      ];
      final policy = BranchExpiryDatePolicy(DateTime(2026, 12), saved);
      expect(policy.generated, [
        for (var month = 2; month <= 9; month++) DateTime(2027, month),
      ]);
      expect(policy.optionsFor('empty'), hasLength(8));
      expect(policy.allows('p1', DateTime(2027, 1)), isFalse);
      expect(policy.allows('p1', DateTime(2027, 10)), isFalse);
      expect(policy.allows('p1', DateTime(2023, 2)), isTrue);
      expect(policy.allows('p1', DateTime(2024, 8)), isFalse);
      expect(policy.allows('p2', DateTime(2024, 8)), isTrue);
    },
  );
  testWidgets(
    'scanner keeps the original expiry window with Others as the last option',
    (tester) async {
      final repo = repository([]);
      await openCount(tester, repo);
      final expiry = tester.widget<DropdownButton<DateTime>>(
        find.byWidgetPredicate((w) => w is DropdownButton<DateTime>),
      );
      expect(expiry.items!.map((item) => item.value), [
        for (var month = 1; month <= 8; month++) DateTime(2027, month),
        otherExpiryMonthOption,
      ]);
      expect((expiry.items!.last.child as Text).data, 'Others…');
      expect(tester.takeException(), isNull);
    },
  );
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'Ahem': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final file = File(
        '$root/bin/cache/artifacts/material_fonts/${entry.value}',
      );
      if (file.existsSync()) {
        await (FontLoader(
          entry.key,
        )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });
  test(
    'report export combines projects and units, converts STRIP-only and keeps expiry months separate',
    () {
      final entries = [
        row('b', 'BOX', 1),
        row('s', 'STRIP', 2),
        row('p2', 'STRIP', 3, project: 'p2'),
        row('later', 'STRIP', 2, expiry: '2027-03-01'),
      ];
      final exported = branchExpiryCountExportRows(
        'Asharej Branch',
        entries,
        products: [product()],
      );
      expect(exported, hasLength(2));
      expect(exported.first['Unit'], 'BOX');
      expect(exported.first['Quantity'], closeTo(2 + 2 / 3, .00000001));
      expect(exported.first['Project'], contains('Morning count'));
      expect(exported.first['Project'], contains('Evening count'));
      expect(exported.last['Unit'], 'BOX');
      expect(exported.last['Quantity'], closeTo(2 / 3, .00000001));
      expect(exported.last['Expiry Month'], '03/2027');
      final report = StockExcelReport(exported, 'near_expiry_test.xlsx');
      expect(report.types[report.keys.indexOf('Quantity')], 'number');
      final workbook = ZipDecoder().decodeBytes(report.buildNative());
      XmlDocument xml(String name) =>
          XmlDocument.parse(utf8.decode(workbook.findFile(name)!.content));
      final sheet = xml('xl/worksheets/sheet1.xml');
      final quantityCell = sheet
          .findAllElements('c')
          .firstWhere((cell) => cell.getAttribute('r') == 'G2');
      expect(
        num.parse(quantityCell.findElements('v').single.innerText),
        closeTo(2 + 2 / 3, .00000001),
      );
      expect(
        xml('xl/styles.xml')
            .findAllElements('numFmt')
            .any(
              (format) => format.getAttribute('formatCode') == '#,##0.########',
            ),
        isTrue,
      );
      expect(entries.map((entry) => entry.unit), [
        'BOX',
        'STRIP',
        'STRIP',
        'STRIP',
      ]);
      expect(
        () => branchExpiryCountExportRows(
          'Asharej Branch',
          entries,
          products: [product(ratio: 0)],
        ),
        throwsStateError,
      );
      expect(
        () => branchExpiryCountExportRows(
          'Asharej Branch',
          entries,
          products: [],
        ),
        throwsStateError,
      );
    },
  );
  test(
    'unit totals use catalogue ratio and never combine projects or expiry months',
    () {
      final rows = [
        row('b', 'BOX', 1),
        row('s', ' strip ', 2),
        row('other-project', 'BOX', 8, project: 'p2'),
        row('other-month', 'BOX', 9, expiry: '2027-03-01'),
      ];
      final groups = BranchExpiryUnitSummary.group(rows, [product()]);
      expect(groups, hasLength(3));
      expect(groups.first.mainQuantity, closeTo(1 + 2 / 3, .00000001));
      expect(groups.first.quantities, {'BOX': 1, 'STRIP': 2});
      expect(groups.first.entries.map((e) => e.id), ['b', 's']);
      expect(groups[1].mainQuantity, 8);
      expect(groups[2].mainQuantity, 9);
      expect(
        BranchExpiryUnitSummary.group(
          [row('s', 'STRIP', 2)],
          [product(ratio: 0)],
        ).single.mainQuantity,
        isNull,
      );
      expect(
        BranchExpiryUnitSummary.group(rows, []).first.mainQuantity,
        isNull,
      );
      expect(product().toMainUnit(2, 'UNKNOWN'), isNull);
    },
  );

  testWidgets(
    'BOX and STRIP share one scanned product with main-unit total and editable fields',
    (tester) async {
      final repo = repository([row('b', 'BOX', 1), row('s', 'STRIP', 2)]);
      await openCount(tester, repo);
      expect(find.byTooltip('Edit Near Check entry'), findsOneWidget);
      expect(find.text('1.667 BOX'), findsOneWidget);
      expect(find.text('1 BOX + 2 STRIP'), findsOneWidget);
      await editCount(tester);
      expect(tester.widget<TextField>(quantity('BOX')).controller!.text, '1');
      expect(tester.widget<TextField>(quantity('STRIP')).controller!.text, '2');
      expect(
        tester.getTopLeft(quantity('BOX')).dy,
        lessThan(tester.getTopLeft(quantity('STRIP')).dy),
      );
      await tester.enterText(quantity('BOX'), '3');
      await tester.enterText(quantity('STRIP'), '1');
      await tester.pump();
      expect(find.text('Total: 3.333 BOX'), findsOneWidget);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      final changes = repo.payloads.single['changes'] as List;
      expect(changes.map((c) => c['id']).toSet(), {'b', 's'});
      expect(changes.map((c) => c['action']).toSet(), {'update'});
      expect(repo.entries.map((e) => e.quantity), [3, 1]);
      expect(find.byTooltip('Edit Near Check entry'), findsOneWidget);
      expect(find.text('3.333 BOX'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'multi-unit editor fits a narrow browser and leaves both quantities visible',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final box = row('b', 'BOX', 1);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => BranchExpiryEntryEditor(
                    entry: box,
                    related: [box, row('s', 'STRIP', 2)],
                    field: BranchExpiryEditField.all,
                    allowedExpiryMonths: BranchExpiryDatePolicy(
                      DateTime(2026, 11),
                      [box],
                    ).optionsFor(box.sessionId),
                    loadProduct: () async => product(),
                    onSave: (_) async => null,
                  ),
                ),
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(quantity('BOX'), findsOneWidget);
      expect(quantity('STRIP'), findsOneWidget);
      expect(tester.getRect(quantity('BOX')).right, lessThan(390));
      expect(tester.getRect(quantity('STRIP')).right, lessThan(390));
      expect(find.text('Total: 1.667 BOX'), findsOneWidget);
      expect(find.text('Save changes').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile('goldens/branch_near_expiry_units_editor.png'),
      );
    },
  );

  testWidgets(
    'STRIP-only entry shows BOX zero and adds BOX without changing STRIP or another expiry',
    (tester) async {
      final repo = repository([
        row('s', 'STRIP', 2),
        row('later', 'BOX', 9, expiry: '2027-03-01'),
      ]);
      await openCount(tester, repo);
      await editCount(tester);
      expect(tester.widget<TextField>(quantity('BOX')).controller!.text, '0');
      expect(tester.widget<TextField>(quantity('STRIP')).controller!.text, '2');
      await tester.enterText(quantity('BOX'), '1');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['add']);
      expect(repo.payloads.single, containsPair('unit_type', 'BOX'));
      expect(repo.payloads.single, containsPair('expiry_date', '2027-02-01'));
      expect(repo.entries.first.quantity, 2);
      expect(repo.entries[1].quantity, 9);
      expect(find.text('1.667 BOX'), findsOneWidget);
      expect(find.text('9 BOX'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing both quantities and expiry is one guarded save; failed save retains both inputs',
    (tester) async {
      final repo = repository([row('b', 'BOX', 1), row('s', 'STRIP', 2)])
        ..failUpdates = 1;
      await openCount(tester, repo);
      await editCount(tester);
      await tester.enterText(quantity('BOX'), '4');
      await tester.enterText(quantity('STRIP'), '3');
      await tester.tap(find.text('Expiry month · Feb 2027'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expiry-picker-month-6')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(repo.entries.map((e) => e.quantity), [1, 2]);
      expect(tester.widget<TextField>(quantity('BOX')).controller!.text, '4');
      expect(tester.widget<TextField>(quantity('STRIP')).controller!.text, '3');
      expect(find.text('Could not save. Please try again.'), findsOneWidget);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      expect(repo.entries.map((e) => e.expiry).toSet(), {DateTime(2027, 6)});
      final changes = repo.payloads.single['changes'] as List;
      expect(changes.map((c) => c['expected_expiry_date']).toSet(), {
        '2027-02-01',
      });
      expect(changes.map((c) => c['expected_quantity']).toSet(), {1, 2});
      expect(find.text('5 BOX'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'moving all quantity to another unit deletes old unit and adds new unit atomically',
    (tester) async {
      final repo = repository([row('b', 'BOX', 1)]);
      await openCount(tester, repo);
      await editCount(tester);
      expect(tester.widget<TextField>(quantity('STRIP')).controller!.text, '0');
      await tester.enterText(quantity('BOX'), '0');
      await tester.enterText(quantity('STRIP'), '3');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      final changes = repo.payloads.single['changes'] as List;
      expect(changes.first, containsPair('action', 'delete'));
      expect(changes.last, containsPair('action', 'add'));
      expect(changes.last, containsPair('unit_type', 'STRIP'));
      expect(repo.entries, hasLength(1));
      expect(repo.entries.single.unit, 'STRIP');
      expect(find.text('1 BOX'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'deleting one combined card removes exactly its units after confirmation',
    (tester) async {
      final repo = repository([
        row('b', 'BOX', 1),
        row('s', 'STRIP', 2),
        row('other', 'BOX', 8, project: 'p2'),
      ]);
      await openCount(tester, repo);
      await tester.tap(find.byTooltip('Delete Near Check entry'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.textContaining('1 BOX')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining('2 STRIP')),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      await tester.tap(find.byTooltip('Delete Near Check entry'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete product'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      final changes = repo.payloads.single['changes'] as List;
      expect(changes.map((c) => c['id']).toSet(), {'b', 's'});
      expect(repo.entries.single.id, 'other');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'zero absent unit creates no row; all zero or negative values cannot save',
    (tester) async {
      final repo = repository([row('b', 'BOX', 1)]);
      await openCount(tester, repo);
      await editCount(tester);
      await tester.enterText(quantity('STRIP'), '-1');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(
        find.text('Enter zero or a positive quantity for STRIP.'),
        findsOneWidget,
      );
      await tester.enterText(quantity('STRIP'), '0');
      await tester.enterText(quantity('BOX'), '0');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(find.textContaining('at least one unit'), findsOneWidget);
      await tester.enterText(quantity('BOX'), '1');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(
        repo.actions,
        isEmpty,
        reason:
            'An unchanged edit and an absent zero unit do not write to the server.',
      );
      expect(find.byType(BranchExpiryEntryEditor), findsNothing);
    },
  );

  testWidgets(
    'quantity-only editor still targets individual repeated rows without merging',
    (tester) async {
      final repo = repository([
        row('b1', 'BOX', 1),
        row('b2', 'BOX', 2),
        row('s', 'STRIP', 3),
      ]);
      await fixture.openPage(tester, repo, size: const Size(1900, 1000));
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      await grid.controller!.beginEdit(RowColumnIndex(0, 7));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Repeated entries stay separate. Each field edits one saved entry.',
        ),
        findsOneWidget,
      );
      final field = find.byKey(const ValueKey('expiry-edit-quantity'));
      await tester.enterText(field, '4');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['update']);
      expect(repo.entries.map((e) => e.quantity), [4, 2, 3]);
      expect(repo.entries, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );
}
