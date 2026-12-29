import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/stock_management_load_config.dart';
import '../../../domain/entities/stock_catalog.dart';
import '../../../domain/entities/stock_management.dart';
import 'stock_catalog_memory_cache.dart';
import 'stock_product_image_service.dart';

abstract class StockCatalogDataSource {
  Future<StockCatalogResult> fetchPage(StockCatalogQuery query);
  Future<StockCatalogRegisterBatch> fetchRegisterBatch(int offset) async {
    final page = await fetchPage(
      StockCatalogQuery(
        offset: offset,
        limit: StockManagementLoadConfig.batchSize,
      ),
    );
    return StockCatalogRegisterBatch(
      rows: page.rows,
      total: page.total,
      snapshotAt: page.meta['refreshed_at']?.toString() ?? '',
      referenceVersion: page.meta['reference_version']?.toString() ?? '',
    );
  }

  Future<StockCatalogItem> fetchItem(String code);
  Future<void> requestRefresh();
  Future<Map<String, dynamic>?> refreshState();
}

class StockCatalogRegisterBatch {
  final List<StockCatalogItem> rows;
  final int total;
  final String snapshotAt;
  final String referenceVersion;
  const StockCatalogRegisterBatch({
    required this.rows,
    required this.total,
    required this.snapshotAt,
    this.referenceVersion = '',
  });
  factory StockCatalogRegisterBatch.fromMap(Map<String, dynamic> map) =>
      StockCatalogRegisterBatch(
        rows: (map['rows'] as List? ?? [])
            .map((r) => StockCatalogItem(stockMap(r)))
            .toList(),
        total: stockNumber(map['total']).toInt(),
        snapshotAt: map['snapshot_at']?.toString() ?? '',
        referenceVersion: map['reference_version']?.toString() ?? '',
      );
}

extension StockCatalogCompleteRegister on StockCatalogDataSource {
  Future<StockCatalogResult> fetchAll({
    bool Function()? isCancelled,
    void Function(int loaded, int total)? onProgress,
    void Function(List<StockCatalogItem> rows)? onFirstBatch,
  }) async {
    final remote = this is StockCatalogRemoteDs
        ? this as StockCatalogRemoteDs
        : null;
    final generation = remote?._memory.generation;
    void checkActive() {
      if (isCancelled?.call() ?? false) {
        throw StateError('Stock load cancelled');
      }
      remote?._memory.checkGeneration(generation!);
    }

    checkActive();
    final header = fetchPage(const StockCatalogQuery(limit: 1));
    final pending = <int, Future<StockCatalogRegisterBatch>>{};
    void schedule(int offset) {
      final request = fetchRegisterBatch(offset);
      // A header failure or cancellation can abandon this read.
      request.ignore();
      pending[offset] = request;
    }

    // The global register is independently authorized. Zone batches require
    // the header's version, and a warm register may need no batches at all.
    if (remote != null &&
        !remote.hasScopedBranchMetadata &&
        remote._memory.previewRegister == null) {
      schedule(0);
    }
    final overview = await header;
    checkActive();
    if (remote != null) {
      final cached = remote._memory.reuseRegister(overview);
      if (cached != null) {
        onProgress?.call(cached.rows.length, cached.total);
        return cached;
      }
      onProgress?.call(0, overview.total);
    }
    final rows = <StockCatalogItem>[];
    final codes = <String>{};
    final referenceVersion = overview.meta['reference_version']?.toString();
    final snapshotAt = overview.meta['refreshed_at']?.toString() ?? '';
    const batchSize = StockManagementLoadConfig.batchSize;
    var prefetch = remote != null;
    do {
      checkActive();
      final offset = rows.length;
      final current = pending.remove(offset) ?? fetchRegisterBatch(offset);
      final nextOffset = offset + batchSize;
      // Only widen the pipeline for large registers after the first full
      // batch is validated. Consume in order regardless of response order.
      if (prefetch) {
        final ahead = offset > 0 && overview.total > 4 * batchSize ? 2 : 1;
        for (var i = 1; i <= ahead; i++) {
          final start = offset + i * batchSize;
          if (start >= overview.total) break;
          if (!pending.containsKey(start)) schedule(start);
        }
      }
      final batch = await current;
      checkActive();
      if (batch.total != overview.total ||
          (referenceVersion != null &&
              batch.referenceVersion != referenceVersion) ||
          batch.snapshotAt != snapshotAt ||
          (batch.rows.isEmpty && rows.length < overview.total)) {
        throw StateError(
          'Stock snapshot changed while loading. Please reload.',
        );
      }
      for (final item in batch.rows) {
        if (!codes.add(item.code)) {
          throw StateError(
            'Duplicate product in stock snapshot. Please reload.',
          );
        }
        rows.add(item);
      }
      if (rows.length > overview.total) {
        throw StateError('Inconsistent stock response. Please reload.');
      }
      // A server may cap the response below the requested limit. Resume
      // from the actual row count so that no product can be skipped.
      if (rows.length != nextOffset) {
        pending.clear();
        prefetch = false;
      }
      onProgress?.call(rows.length, overview.total);
      if (offset == 0 && rows.isNotEmpty && rows.length < overview.total) {
        onFirstBatch?.call(List.unmodifiable(rows));
      }
    } while (rows.length < overview.total);
    final result = StockCatalogResult(
      rows: List.unmodifiable(rows),
      summary: overview.summary,
      meta: overview.meta,
      categories: overview.categories,
      suppliers: overview.suppliers,
    );
    checkActive();
    remote?._memory.rememberRegister(result, generation!);
    return result;
  }
}

class _CatalogClientMemory {
  final cache = StockCatalogMemoryCache();
  String? _scope;
  _CatalogClientMemory(this._scope);
  void synchronize(String? scope) {
    if (scope == _scope) return;
    _scope = scope;
    cache.clear();
  }
}

class StockCatalogRemoteDs implements StockCatalogDataSource {
  static final _memories = Expando<Map<String, _CatalogClientMemory>>();
  final SupabaseClient client;
  final String cacheNamespace;
  const StockCatalogRemoteDs(this.client, {this.cacheNamespace = 'global'});

  StockCatalogMemoryCache get memoryCache => _memory;
  bool get hasScopedBranchMetadata => false;
  StockProductImageService get imageService =>
      StockProductImageService.forClient(client);

  StockCatalogResult? get previewRegister => _memory.previewRegister;

  StockCatalogMemoryCache get _memory {
    final namespaces = _memories[client] ??= {};
    final existing = namespaces[cacheNamespace];
    if (existing != null) {
      existing.synchronize(client.auth.currentSession?.accessToken);
      return existing.cache;
    }
    final memory = _CatalogClientMemory(
      client.auth.currentSession?.accessToken,
    );
    namespaces[cacheNamespace] = memory;
    client.auth.onAuthStateChange.listen(
      // Auth notifications may be queued. Compare the current session rather
      // than invalidating a new request for an already-handled login event.
      (_) => memory.synchronize(client.auth.currentSession?.accessToken),
      onDone: memory.cache.clear,
    );
    return memory.cache;
  }

  @override
  Future<StockCatalogRegisterBatch> fetchRegisterBatch(int offset) async =>
      StockCatalogRegisterBatch.fromMap(
        stockMap(
          await client.rpc(
            'get_stock_catalog_register_batch',
            params: {
              'p_offset': offset,
              'p_limit': StockManagementLoadConfig.batchSize,
            },
          ),
        ),
      );
  @override
  Future<StockCatalogResult> fetchPage(StockCatalogQuery query) async {
    try {
      return StockCatalogResult.fromMap(
        stockMap(
          await client.rpc('get_stock_catalog_page', params: query.params),
        ),
      );
    } catch (_) {
      _memory.clear();
      rethrow;
    }
  }

  @override
  Future<StockCatalogItem> fetchItem(String code) =>
      _memory.item(code, (version) async {
        dynamic data;
        if (version != null) {
          try {
            data = await client.rpc(
              'get_stock_catalog_item_if_changed',
              params: {'p_item_code': code, 'p_known_version': version},
            );
            return data == null ? null : stockMap(data);
          } on PostgrestException catch (error) {
            // Rolling back the server must remain compatible with open clients.
            if (error.code != 'PGRST202' && error.code != '42883') rethrow;
          }
        }
        data = await client.rpc(
          'get_stock_catalog_item',
          params: {'p_item_code': code},
        );
        return data == null ? null : stockMap(data);
      });

  @override
  Future<void> requestRefresh() async {
    _memory.clear();
    await client.rpc('refresh_stock_catalog');
  }

  @override
  Future<Map<String, dynamic>?> refreshState() async => await client
      .from('stock_catalog_refresh_state')
      .select()
      .eq('singleton', true)
      .maybeSingle();
}
