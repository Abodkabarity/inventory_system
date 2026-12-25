import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/data_batch_config.dart';
import '../../../domain/entities/upp_tibah_refill.dart';

/// Quantity-only access for every existing Overview reader, including scoped zones.
/// Full Refill data and its force-refresh API remain separate.
class StockOverviewShortageRemoteDs implements TibahRefillRepository {
  const StockOverviewShortageRemoteDs(this.client);
  final SupabaseClient client;

  @override
  Future<TibahRefillRegister> fetchAll({
    bool force = false,
    void Function(int, int)? onProgress,
  }) async {
    String? generation, scope, asOf;
    int? expected;
    var after = '';
    final rows = <TibahRefillRow>[];
    final codes = <String>{};
    do {
      final page = Map<String, dynamic>.from(
        await client.rpc(
              'get_stock_overview_shortages',
              params: {
                'p_generation': generation,
                'p_after': after,
                'p_limit': DataBatchConfig.batchSize,
                'p_scope': scope,
              },
            )
            as Map,
      );
      final pageGeneration = page['generation'] as String?;
      final pageScope = page['scope'] as String?;
      final pageDate = page['as_of'] as String?;
      final total = (page['total'] as num).toInt();
      if (pageGeneration == null ||
          pageGeneration.isEmpty ||
          pageScope == null ||
          pageScope.isEmpty ||
          pageDate == null ||
          DateTime.tryParse(pageDate) == null ||
          total < 0) {
        throw StateError(
          'Invalid Overview shortage response. Reload Overview.',
        );
      }
      generation ??= pageGeneration;
      scope ??= pageScope;
      asOf ??= pageDate;
      expected ??= total;
      if (generation != pageGeneration ||
          scope != pageScope ||
          asOf != pageDate ||
          expected != total) {
        throw StateError(
          'Shortage results or your scope changed. Reload Overview.',
        );
      }
      final batch = page['rows'] as List;
      for (final raw in batch) {
        final row = TibahRefillRow(Map<String, dynamic>.from(raw as Map));
        if (row.code.isEmpty ||
            row.code.compareTo(after) <= 0 ||
            !codes.add(row.code)) {
          throw StateError('Invalid shortage rows. Reload Overview.');
        }
        rows.add(row);
        after = row.code;
      }
      if (rows.length > expected || (batch.isEmpty && rows.length < expected)) {
        throw StateError('Shortage results are incomplete. Reload Overview.');
      }
      onProgress?.call(rows.length, expected);
    } while (rows.length < expected);
    return TibahRefillRegister(List.unmodifiable(rows), {
      'id': generation,
      'as_of': asOf,
      'summary': {'total': expected},
    });
  }
}
