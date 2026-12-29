import 'dart:async';
import 'package:daily_order/core/config/stock_management_load_config.dart';
import 'package:daily_order/core/utils/stock_catalog_export.dart';
import 'package:daily_order/data/datasources/remote/stock_catalog_remote_ds.dart';
import 'package:daily_order/domain/entities/stock_catalog.dart';
import 'package:daily_order/domain/entities/upp_tibah_refill.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/stock_catalog_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/stock_catalog_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import 'stock_overview_shortage_test.dart' show RefillSource;

const size = StockManagementLoadConfig.batchSize;

class _Source extends StockCatalogRemoteDs {
  _Source(this.count, {this.scoped = false})
    : super(
        SupabaseClient(
          'https://example.supabase.co',
          'test',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );
  final int count;
  final bool scoped;
  final header = Completer<void>();
  final reads = <int, Completer<StockCatalogRegisterBatch>>{};
  @override
  bool get hasScopedBranchMetadata => scoped;
  @override
  Future<Map<String, dynamic>?> refreshState() async => null;
  @override
  Future<StockCatalogResult> fetchPage(StockCatalogQuery query) async {
    await header.future;
    return StockCatalogResult(
      rows: const [],
      summary: {'items': count},
      meta: const {
        'refreshed_at': 'A',
        'reference_version': 'V',
        'catalog_cache_version': 'A',
      },
    );
  }

  @override
  Future<StockCatalogRegisterBatch> fetchRegisterBatch(int offset) {
    expect(reads.containsKey(offset), isFalse);
    return (reads[offset] = Completer<StockCatalogRegisterBatch>()).future;
  }

  void deliver(int offset, {bool stale = false, int amount = size}) {
    reads[offset]!.complete(
      StockCatalogRegisterBatch(
        rows: [
          for (var i = offset; i < count && i < offset + amount; i++)
            StockCatalogItem({
              'item_code': 'sku$i',
              'item_name': i == 0 ? 'Beta' : 'Alpha $i',
              'is_block': i == 0 ? 'Checked' : 'Unchecked',
              'haad_code': 'H$i',
              'total_stock': i + 1,
            }),
        ],
        total: count,
        snapshotAt: stale ? 'B' : 'A',
        referenceVersion: 'V',
      ),
    );
  }
}

void main() {
  for (final scoped in [true, false]) {
    test(
      'six batches stay ordered and only a complete register is cached, scoped=$scoped',
      () async {
        final source = _Source(5 * size + 1, scoped: scoped);
        addTearDown(source.client.dispose);
        List<StockCatalogItem>? first;
        final load = source.fetchAll(onFirstBatch: (items) => first = items);
        expect(source.reads.keys, scoped ? <int>[] : [0]);
        source.header.complete();
        await pumpEventQueue();
        expect(source.reads.keys, [0, size]);
        source.deliver(0);
        await pumpEventQueue();
        expect(first!.length, size);
        expect(() => first!.clear(), throwsUnsupportedError);
        expect(source.reads.keys, [0, size, 2 * size, 3 * size]);
        source.deliver(3 * size);
        source.deliver(2 * size);
        await pumpEventQueue();
        expect(source.reads.length, 4);
        expect(source.memoryCache.previewRegister, isNull);
        source.deliver(size);
        await pumpEventQueue();
        source.deliver(5 * size);
        source.deliver(4 * size);
        final complete = await load;
        expect(
          complete.rows.map((e) => e.code),
          List.generate(source.count, (i) => 'sku$i'),
        );
        expect(complete.rows, same(source.memoryCache.previewRegister!.rows));
        expect(first!.length, size);
      },
    );
    for (final stale in [true, false]) {
      testWidgets(
        'preview respects scope, export and pinned UPP, scoped=$scoped stale=$stale',
        (tester) async {
          tester.view.physicalSize = Size(scoped ? 390 : 1500, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final source = _Source(2, scoped: scoped);
          final refill = RefillSource()
            ..pending = Completer<TibahRefillRegister>();
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: StockCatalogPage(
                  dataSource: source,
                  readOnly: scoped,
                  shortageSource: refill,
                ),
              ),
            ),
          );
          expect(source.reads.keys, scoped ? <int>[] : [0]);
          expect(find.byType(StockCatalogGrid), findsNothing);
          source.header.complete();
          await tester.pump();
          source.deliver(0, amount: 1);
          await tester.pump();
          await tester.pump();
          StockCatalogGrid grid() =>
              tester.widget<StockCatalogGrid>(find.byType(StockCatalogGrid));
          bool exportEnabled() =>
              tester
                  .widget<FilledButton>(
                    find.byWidgetPredicate((w) => w is FilledButton),
                  )
                  .onPressed !=
              null;
          expect(grid().preview, isTrue);
          expect(grid().items.single.isBlocked, isTrue);
          expect(grid().showShortage, isFalse);
          expect(source.memoryCache.previewRegister, isNull);
          expect(
            tester.widget<SfDataGrid>(find.byType(SfDataGrid)).allowFiltering,
            isFalse,
          );
          if (!scoped) expect(exportEnabled(), isFalse);
          source.deliver(1, stale: stale);
          await tester.pump();
          await tester.pump();
          if (stale) {
            expect(find.byType(StockCatalogGrid), findsNothing);
            expect(find.textContaining('snapshot changed'), findsOneWidget);
            expect(source.memoryCache.previewRegister, isNull);
          } else {
            expect(grid().items.length, 2);
            expect(grid().preview, isTrue);
            if (!scoped) expect(exportEnabled(), isFalse);
          }
          refill.pending!.complete(
            TibahRefillRegister(
              [
                TibahRefillRow({'item_code': 'sku0', 'shortage_qty': '5'}),
              ],
              {'id': 'R', 'as_of': '2026-12-29'},
            ),
          );
          await tester.pumpAndSettle();
          if (stale) {
            expect(find.byType(StockCatalogGrid), findsNothing);
          } else {
            expect(grid().preview, isFalse);
            if (!scoped) expect(exportEnabled(), isTrue);
            expect(grid().items.map((i) => i.code), ['sku1', 'sku0']);
            expect(grid().items.first.shortageQty, isNull);
            expect(catalogExportRow(grid().items.last)['UPP Shortage QTY'], 5);
            expect(catalogExportRow(grid().items.last)['HAAD Code'], 'H0');
            expect(refill.calls, 1);
          }
          await tester.pumpWidget(const SizedBox());
          unawaited(source.client.dispose());
          await tester.pump();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
