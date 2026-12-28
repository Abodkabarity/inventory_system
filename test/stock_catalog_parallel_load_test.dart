import 'dart:async';
import 'package:daily_order/core/config/stock_management_load_config.dart';
import 'package:daily_order/data/datasources/remote/stock_catalog_remote_ds.dart';
import 'package:daily_order/domain/entities/stock_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _size = StockManagementLoadConfig.batchSize;

class _ControlledCatalog extends StockCatalogRemoteDs {
  _ControlledCatalog({this.scoped = false})
    : super(SupabaseClient('https://example.supabase.co', 'test'));

  final bool scoped;
  @override
  bool get hasScopedBranchMetadata => scoped;

  final header = Completer<StockCatalogResult>();
  final batches = <int, Completer<StockCatalogRegisterBatch>>{};
  final total = _size * 2 + 3;

  @override
  Future<StockCatalogResult> fetchPage(StockCatalogQuery query) =>
      header.future;

  void allowHeader() {
    header.complete(
      StockCatalogResult(
        rows: const [],
        summary: {'items': total},
        meta: const {
          'refreshed_at': 'snapshot',
          'reference_version': 'references',
          'catalog_cache_version': 'catalog',
        },
      ),
    );
  }

  @override
  Future<StockCatalogRegisterBatch> fetchRegisterBatch(int offset) {
    final request = Completer<StockCatalogRegisterBatch>();
    batches[offset] = request;
    return request.future;
  }

  void deliver(int offset, {int count = _size, String version = 'references'}) {
    batches[offset]!.complete(
      StockCatalogRegisterBatch(
        rows: [
          for (var i = offset; i < offset + count && i < total; ++i)
            StockCatalogItem({'item_code': 'SKU-$i', 'total_stock': i}),
        ],
        total: total,
        snapshotAt: 'snapshot',
        referenceVersion: version,
      ),
    );
  }
}

void main() {
  for (final scoped in [false, true]) {
    test('bounded ordered reads and early count, scoped=$scoped', () async {
      final source = _ControlledCatalog(scoped: scoped);
      addTearDown(source.client.dispose);
      final progress = <int>[];
      final result = source.fetchAll(
        onProgress: (loaded, total) {
          expect(total, source.total);
          progress.add(loaded);
        },
      );
      expect(source.batches.keys, scoped ? <int>[] : [0]);
      source.allowHeader();
      await pumpEventQueue();
      expect(progress, [0]);
      expect(source.batches.keys, [0, _size]);
      source.deliver(_size);
      await pumpEventQueue();
      expect(progress, [0]);
      expect(source.memoryCache.previewRegister, isNull);
      source.deliver(0);
      await pumpEventQueue();
      expect(source.batches.keys, [0, _size, 2 * _size]);
      source.deliver(2 * _size);
      final completed = await result;
      expect(progress, [0, _size, _size * 2, source.total]);
      expect(
        completed.rows.map((r) => r.code),
        List.generate(source.total, (i) => 'SKU-$i'),
      );
      expect(completed.rows.last.number('total_stock'), source.total - 1);
      expect((await source.fetchAll()).rows, same(completed.rows));
    });
  }

  test('short pages resume from the actual offset', () async {
    final source = _ControlledCatalog();
    addTearDown(source.client.dispose);
    final result = source.fetchAll();
    source.allowHeader();
    await pumpEventQueue();
    source.deliver(_size);
    source.deliver(0, count: 3);
    await pumpEventQueue();
    source.deliver(3);
    await pumpEventQueue();
    source.deliver(_size + 3);
    expect((await result).rows.length, source.total);
    expect(source.batches.keys, [0, _size, 3, _size + 3]);
  });

  test(
    'mixed references and failed speculative reads never populate cache',
    () async {
      for (final fail in [false, true]) {
        final source = _ControlledCatalog();
        addTearDown(source.client.dispose);
        final rejected = expectLater(source.fetchAll(), throwsStateError);
        source.allowHeader();
        await pumpEventQueue();
        if (fail) {
          source.batches[_size]!.completeError(StateError('network failure'));
        } else {
          source.deliver(_size, version: 'another revision');
        }
        await pumpEventQueue();
        source.deliver(0);
        await rejected;
        source.deliver(2 * _size);
        expect(source.memoryCache.previewRegister, isNull);
      }
    },
  );

  test('cancellation stops the pipeline and ignores late failures', () async {
    final source = _ControlledCatalog();
    addTearDown(source.client.dispose);
    var cancelled = false;
    final rejected = expectLater(
      source.fetchAll(isCancelled: () => cancelled),
      throwsStateError,
    );
    source.allowHeader();
    await pumpEventQueue();
    cancelled = true;
    source.deliver(0);
    await rejected;
    source.batches[_size]!.completeError(StateError('late response'));
    await pumpEventQueue();
    expect(source.batches.keys, [0, _size]);
    expect(source.memoryCache.previewRegister, isNull);
  });
}
