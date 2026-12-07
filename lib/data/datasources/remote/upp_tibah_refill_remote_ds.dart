import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/data_batch_config.dart';
import '../../../domain/entities/upp_tibah_refill.dart';

class TibahRefillRemoteDs implements TibahRefillRepository {
  final SupabaseClient client;
  const TibahRefillRemoteDs(this.client);
  Future<dynamic> _call(String action, Map<String, dynamic> payload) =>
      client.rpc(
        'upp_tibah_refill_workspace',
        params: {'p_action': action, 'p_payload': payload},
      );
  @override
  Future<TibahRefillRegister> fetchAll({
    bool force = false,
    void Function(int, int)? onProgress,
  }) async {
    final generation = Map<String, dynamic>.from(
      await client.rpc('prepare_upp_tibah_refill', params: {'p_force': force})
          as Map,
    );
    final expected = ((generation['summary'] as Map)['total'] as num).toInt();
    final rows = <TibahRefillRow>[], codes = <String>{};
    var after = '';
    do {
      final result =
          await _call('page', {
                'generation': generation['id'],
                'after': after,
                'limit': DataBatchConfig.batchSize,
              })
              as Map;
      if (result['generation'] != generation['id'] ||
          (result['total'] as num).toInt() != expected) {
        throw StateError(
          'Refill results changed while loading. Please reload.',
        );
      }
      final page = result['rows'] as List;
      for (final raw in page) {
        final row = TibahRefillRow(Map<String, dynamic>.from(raw as Map));
        if (row.code.isEmpty ||
            row.code.compareTo(after) <= 0 ||
            !codes.add(row.code)) {
          throw StateError('Duplicate or invalid refill rows. Please reload.');
        }
        rows.add(row);
        after = row.code;
      }
      if (rows.length > expected || (page.isEmpty && rows.length < expected)) {
        throw StateError('Refill results are incomplete. Please reload.');
      }
      onProgress?.call(rows.length, expected);
    } while (rows.length < expected);
    return TibahRefillRegister(List.unmodifiable(rows), generation);
  }
}
