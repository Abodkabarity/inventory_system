import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_review_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import 'branch_near_expiry_test.dart' as fixture;
import 'branch_near_expiry_units_test.dart' as units;

Object? cell(DataGridRow row, String name) =>
    row.getCells().firstWhere((cell) => cell.columnName == name).value;
List<DataGridRow> rows(WidgetTester tester) =>
    tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source.rows;
BranchExpiryEntry batchRow(
  String id,
  String unit,
  num qty,
  String batch, {
  String project = 'p1',
  String expiry = '2027-02-01',
}) => BranchExpiryEntry({
  ...units.row(id, unit, qty, project: project, expiry: expiry).data,
  'batch_number': batch,
});

void main() {
  testWidgets(
    'monthly review combines BOX and STRIP and editing either unit retains original values',
    (tester) async {
      final repo = units.repository([
        units.row('box', 'BOX', 1),
        units.row('strip', 'STRIP', 2),
      ]);
      await fixture.openPage(tester, repo, size: const Size(1900, 1000));
      expect(rows(tester), hasLength(1));
      expect(cell(rows(tester).single, 'unit'), 'BOX');
      expect(
        cell(rows(tester).single, 'quantity'),
        closeTo(1 + 2 / 3, .0000001),
      );
      await tester.tap(find.byTooltip('Edit entry'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(units.quantity('BOX')).controller!.text,
        '1',
      );
      expect(
        tester.widget<TextField>(units.quantity('STRIP')).controller!.text,
        '2',
      );
      await tester.enterText(units.quantity('STRIP'), '3');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['update']);
      expect(repo.payloads.single['id'], 'strip');
      expect(rows(tester), hasLength(1));
      expect(cell(rows(tester).single, 'quantity'), 2);
      expect(repo.entries.map((e) => e.unit), ['BOX', 'STRIP']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'row selection targets both original unit ids and guarded delete removes only that displayed row',
    (tester) async {
      final repo = units.repository([
        units.row('box', 'BOX', 1),
        units.row('strip', 'STRIP', 2),
        units.row('other-month', 'BOX', 7, expiry: '2027-03-01'),
        units.row('other-project', 'BOX', 8, project: 'p2'),
      ]);
      await fixture.openPage(tester, repo, size: const Size(2000, 1100));
      expect(rows(tester), hasLength(3));
      final source =
          tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source
              as BranchExpiryReviewSource;
      final target = source.rows.singleWhere(
        (row) => source.entriesFor(row).length == 2,
      );
      final id = source.entryFor(target).id;
      await tester.tap(find.byKey(ValueKey('expiry-select-$id')));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('expiry-delete-selected')));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete selected'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete_selected']);
      expect((repo.payloads.single['ids'] as List).toSet(), {'box', 'strip'});
      expect(repo.entries.map((e) => e.id).toSet(), {
        'other-month',
        'other-project',
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'same expiry with distinct batches stays separate and delete action removes exactly one batch',
    (tester) async {
      final repo = units.repository([
        batchRow('a-box', 'BOX', 1, 'A'),
        batchRow('a-strip', 'STRIP', 2, 'A'),
        batchRow('b-box', 'BOX', 9, 'B'),
        batchRow('b-strip', 'STRIP', 3, 'B'),
      ]);
      await fixture.openPage(tester, repo, size: const Size(2100, 1100));
      expect(rows(tester), hasLength(2));
      expect(rows(tester).map((row) => cell(row, 'batch')).toSet(), {'A', 'B'});
      final source =
          tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source
              as BranchExpiryReviewSource;
      final firstIds = source
          .entriesFor(source.rows.first)
          .map((e) => e.id)
          .toSet();
      await tester.tap(find.byTooltip('Delete entry').first);
      await tester.pumpAndSettle();
      expect(find.text('Delete this product?'), findsOneWidget);
      expect(repo.actions, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete product'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      final changes = repo.payloads.single['changes'] as List;
      expect(changes.map((change) => change['id']).toSet(), firstIds);
      expect(repo.entries.map((e) => e.batch).toSet(), {'B'});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'duplicate-only view retains subunits in the total and original duplicate review remains available',
    (tester) async {
      final repo = units.repository([
        BranchExpiryEntry({
          ...units.row('box1', 'BOX', 1).data,
          'duplicate_key': 'boxes',
        }),
        BranchExpiryEntry({
          ...units.row('box2', 'BOX', 2, project: 'p2').data,
          'duplicate_key': 'boxes',
        }),
        units.row('strip', 'STRIP', 2, project: 'p2'),
      ]);
      await fixture.openPage(tester, repo, size: const Size(2000, 1100));
      expect(rows(tester), hasLength(2));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Duplicates (1)'));
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(2));
      expect(rows(tester).map((row) => cell(row, 'unit')).toSet(), {'BOX'});
      expect(
        rows(tester)
            .map((row) => cell(row, 'quantity'))
            .cast<num>()
            .reduce((a, b) => a + b),
        closeTo(3 + 2 / 3, .0000001),
      );
      final source =
          tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source
              as BranchExpiryReviewSource;
      final combined = source.rows.singleWhere(
        (row) => source.entriesFor(row).length == 2,
      );
      final index = source.rows.indexOf(combined);
      await tester.tap(find.text('2 repeated entries').at(index));
      await tester.pumpAndSettle();
      expect(find.text('Project entries by unit'), findsOneWidget);
      expect(find.text('Review BOX repeated entries (2)'), findsOneWidget);
      await tester.tap(find.text('Review BOX repeated entries (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Duplicate review'), findsOneWidget);
      expect(find.byTooltip('Delete source entry'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Delete source entry').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete entry'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete']);
      expect(repo.entries.any((entry) => entry.id == 'strip'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'filters and select-visible operate on complete unit rows and sorting keeps numeric main-unit values',
    (tester) async {
      final repo = units.repository([
        units.row('box', 'BOX', 1),
        units.row('strip', 'STRIP', 2),
        units.row('later', 'STRIP', 9, expiry: '2027-03-01'),
      ]);
      final key = GlobalKey<BranchExpiryReviewGridState>();
      final snapshot = await repo.load('SAMA');
      Set<String> selected = {};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BranchExpiryReviewGrid(
              key: key,
              groups: snapshot.groups,
              products: repo.products,
              readOnly: false,
              busy: false,
              onSelectionChanged: (ids) => selected = ids,
              onEdit: (_) {},
              onDelete: (_) {},
              onReview: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final source = tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source;
      source.addFilter(
        'quantity',
        const FilterCondition(type: FilterType.lessThan, value: 2),
      );
      await tester.pumpAndSettle();
      expect(key.currentState!.visibleEntries.map((e) => e.id).toSet(), {
        'box',
        'strip',
      });
      await tester.tap(find.byKey(const ValueKey('expiry-select-visible')));
      expect(selected, {'box', 'strip'});
      source.clearFilters();
      source.sortedColumns.add(
        const SortColumnDetails(
          name: 'quantity',
          sortDirection: DataGridSortDirection.descending,
        ),
      );
      await source.sort();
      await tester.pumpAndSettle();
      expect(cell(source.effectiveRows.first, 'quantity'), 3);
      expect(tester.takeException(), isNull);
    },
  );
}
