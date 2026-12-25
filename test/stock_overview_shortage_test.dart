import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:daily_order/core/utils/stock_catalog_export.dart';
import 'package:daily_order/domain/entities/stock_catalog.dart';
import 'package:daily_order/domain/entities/stock_refill_shortages.dart';
import 'package:daily_order/domain/entities/upp_tibah_refill.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/stock_catalog_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/stock_catalog_grid.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/stock_shortage_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import 'stock_catalog_test.dart' as catalog;

class RefillSource implements TibahRefillRepository {
  int calls = 0;
  bool fail = false;
  Completer<TibahRefillRegister>? pending;
  @override
  Future<TibahRefillRegister> fetchAll({
    bool force = false,
    void Function(int, int)? onProgress,
  }) async {
    calls++;
    if (fail) throw StateError('Unavailable');
    if (pending != null) return pending!.future;
    final code = catalog.fixture().code;
    return TibahRefillRegister(
      [
        TibahRefillRow({'item_code': '$code-0', 'shortage_qty': '1234.5'}),
        TibahRefillRow({'item_code': '$code-1', 'shortage_qty': '0'}),
      ],
      {'id': 'refill-generation-1', 'as_of': '2026-12-24'},
    );
  }
}

class DetailCatalog extends catalog.FakeCatalog {
  @override
  Future<StockCatalogItem> fetchItem(String code) async {
    detailCalls++;
    return StockCatalogItem({
      ...catalog.fixture().data,
      'item_code': code,
      'shortage_qty': '9999',
    });
  }
}

Future<void> capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  if (Platform.environment['UPDATE_CATALOG_PREVIEW'] != '1') return;
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final output = File('outputs/stock_overview_shortage_20261224/$name.png');
    await output.parent.create(recursive: true);
    await output.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    final fontRoot = Platform.environment['CATALOG_FONT_ROOT'];
    if (fontRoot == null) return;
    final font = FontLoader('Roboto')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File('$fontRoot/roboto-regular.ttf').readAsBytesSync(),
          ),
        ),
      );
    await font.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  test(
    'joins by exact product identity, keeps zeros, missing and generation',
    () {
      final source = StockRefillShortages(
        TibahRefillRegister(
          [
            TibahRefillRow({'item_code': 'B', 'shortage_qty': '0'}),
            TibahRefillRow({'item_code': 'A', 'shortage_qty': '1500.25'}),
          ],
          {'id': 'pinned-1', 'as_of': '2026-12-24'},
        ),
      );
      final a = StockRefillShortages.apply(
        const StockCatalogItem({
          'item_code': 'A',
          'total_stock': 99,
          'shortage_qty': 999,
        }),
        source,
      );
      expect(a.shortageQty, 1500.25);
      expect(a.number('total_stock'), 99);
      expect(a.data['shortage_generation'], 'pinned-1');
      expect(catalogExportRow(a)['UPP Shortage QTY'], 1500.25);
      expect(
        stockShortageLabel(const StockCatalogItem({'shortage_qty': '12.3456'})),
        '12.3456',
      );
      expect(stockShortageLabel(const StockCatalogItem({})), '\u2014');
      final zero = StockRefillShortages.apply(
        const StockCatalogItem({'item_code': 'B'}),
        source,
      );
      expect(zero.shortageQty, 0);
      final missing = StockRefillShortages.apply(
        const StockCatalogItem({'item_code': 'C'}),
        source,
      );
      expect(missing.shortageQty, isNull);
      expect(catalogExportRow(missing)['UPP Shortage QTY'], isNull);
      expect(StockRefillShortages.apply(a, null).shortageQty, isNull);
      for (final invalid in ['NaN', 'Infinity', '-1', 'bad', '']) {
        expect(StockCatalogItem({'shortage_qty': invalid}).shortageQty, isNull);
      }
    },
  );

  testWidgets(
    'column sorts and filters numerically, preserving zero and absent values',
    (tester) async {
      await catalog.app(
        tester,
        StockCatalogGrid(
          showShortage: true,
          items: [
            for (final pair in [
              ('A', '100'),
              ('B', '20'),
              ('C', '0'),
              ('D', null),
            ])
              StockCatalogItem({
                'item_code': pair.$1,
                'item_name': pair.$1,
                'shortage_qty': pair.$2,
              }),
          ],
          onOpen: (_) {},
        ),
      );
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      final columns = grid.columns.map((c) => c.columnName).toList();
      expect(columns[columns.indexOf('total_stock') + 1], 'shortage_qty');
      final source = grid.source;
      source.sortedColumns.add(
        const SortColumnDetails(
          name: 'shortage_qty',
          sortDirection: DataGridSortDirection.descending,
        ),
      );
      await source.sort();
      await tester.pumpAndSettle();
      num? qty(DataGridRow r) =>
          r.getCells().singleWhere((c) => c.columnName == 'shortage_qty').value
              as num?;
      expect(source.effectiveRows.map(qty).whereType<num>().toList(), [
        100,
        20,
        0,
      ]);
      source.addFilter(
        'shortage_qty',
        const FilterCondition(
          type: FilterType.greaterThan,
          value: 10,
          filterBehavior: FilterBehavior.strongDataType,
        ),
      );
      await tester.pumpAndSettle();
      expect(source.effectiveRows.map(qty).toList(), [100, 20]);
    },
  );

  testWidgets(
    'Overview and live detail retain the same pinned quantity with one refill load',
    (tester) async {
      final source = DetailCatalog();
      final refill = RefillSource();
      await catalog.app(
        tester,
        StockCatalogPage(dataSource: source, shortageSource: refill),
      );
      final grid = tester.widget<StockCatalogGrid>(
        find.byType(StockCatalogGrid),
      );
      final item = grid.items.singleWhere((i) => i.code.endsWith('-0'));
      expect(item.shortageQty, 1234.5);
      expect(
        grid.items.singleWhere((i) => i.code.endsWith('-1')).shortageQty,
        0,
      );
      expect(
        grid.items.singleWhere((i) => i.code.endsWith('-2')).shortageQty,
        isNull,
      );
      grid.onOpen(item);
      await tester.pumpAndSettle();
      final summary = tester.widget<StockShortageSummary>(
        find.byType(StockShortageSummary),
      );
      expect(summary.item.shortageQty, 1234.5);
      expect(
        find.descendant(
          of: find.byType(StockShortageSummary),
          matching: find.text('1,234.5'),
        ),
        findsOneWidget,
      );
      expect(source.detailCalls, 1);
      expect(refill.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'refill failure leaves stock usable and retries without fabricated zeros',
    (tester) async {
      final refill = RefillSource()..fail = true;
      await catalog.app(
        tester,
        StockCatalogPage(
          dataSource: catalog.FakeCatalog(),
          shortageSource: refill,
        ),
      );
      var grid = tester.widget<StockCatalogGrid>(find.byType(StockCatalogGrid));
      expect(grid.items.length, 8);
      expect(grid.items.every((i) => i.shortageQty == null), isTrue);
      expect(
        find.textContaining('UPP Shortage QTY is unavailable.'),
        findsOneWidget,
      );
      refill.fail = false;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      grid = tester.widget<StockCatalogGrid>(find.byType(StockCatalogGrid));
      expect(
        grid.items.singleWhere((i) => i.code.endsWith('-0')).shortageQty,
        1234.5,
      );
      expect(refill.calls, 2);
      expect(
        find.textContaining('UPP Shortage QTY is unavailable.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'read-only workspaces show shortage and HAAD without enabling writes',
    (tester) async {
      final refill = RefillSource();
      await catalog.app(
        tester,
        StockCatalogPage(
          dataSource: catalog.FakeCatalog(),
          shortageSource: refill,
          readOnly: true,
        ),
      );
      expect(refill.calls, 1);
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      expect(grid.columns.any((c) => c.columnName == 'shortage_qty'), isTrue);
      expect(grid.columns.any((c) => c.columnName == 'haad_code'), isTrue);
      expect(find.text('Rebuild'), findsNothing);
      final catalogGrid = tester.widget<StockCatalogGrid>(
        find.byType(StockCatalogGrid),
      );
      final item = catalogGrid.items.singleWhere((i) => i.code.endsWith('-0'));
      expect(catalogExportRow(item)['UPP Shortage QTY'], 1234.5);
      expect(catalogExportRow(item)['HAAD Code'], item.text('haad_code'));
      catalogGrid.onOpen(item);
      await tester.pumpAndSettle();
      expect(find.byType(StockShortageSummary), findsOneWidget);
    },
  );

  for (final width in [390.0, 1440.0]) {
    testWidgets('full product dialog at $width', (tester) async {
      final boundary = GlobalKey();
      await catalog.app(
        tester,
        StockCatalogPage(
          dataSource: DetailCatalog(),
          shortageSource: RefillSource(),
        ),
        size: Size(width, 960),
        boundary: boundary,
      );
      final grid = tester.widget<StockCatalogGrid>(
        find.byType(StockCatalogGrid),
      );
      grid.onOpen(grid.items.singleWhere((i) => i.code.endsWith('-0')));
      await tester.pumpAndSettle();
      expect(find.byType(StockShortageSummary), findsOneWidget);
      final metrics = find
          .ancestor(
            of: find.byType(StockShortageSummary),
            matching: find.byType(Wrap),
          )
          .first;
      expect(
        find.descendant(of: metrics, matching: find.text('LAST 3 DAYS QTY')),
        findsOneWidget,
      );
      if (width >= 1280) {
        expect(
          tester.getTopLeft(find.text('UPP Shortage QTY')).dy,
          closeTo(tester.getTopLeft(find.text('LAST 3 DAYS QTY')).dy, .1),
        );
      }
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byType(StockShortageSummary));
      await tester.pumpAndSettle();
      await capture(tester, boundary, 'stock_shortage_dialog_${width.toInt()}');
    });
  }

  for (final width in [390.0, 1440.0]) {
    testWidgets('responsive shortage summary at $width with large text', (
      tester,
    ) async {
      final boundary = GlobalKey();
      await catalog.app(
        tester,
        MediaQuery(
          data: MediaQueryData(
            size: Size(width, 500),
            textScaler: TextScaler.linear(1.4),
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: StockShortageSummary(
                item: StockCatalogItem({
                  'shortage_qty': '1234567.25',
                  'shortage_as_of': '2026-12-24',
                }),
              ),
            ),
          ),
        ),
        size: Size(width, 500),
        boundary: boundary,
      );
      expect(find.text('UPP Shortage QTY'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, boundary, 'stock_shortage_${width.toInt()}');
    });
  }
}
