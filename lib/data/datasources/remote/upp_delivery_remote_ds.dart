import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/data_batch_config.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../../../domain/entities/upp_delivery_note.dart';

class UppDeliveryRemoteDs implements UppDeliveryRepository {
  final SupabaseClient client;
  const UppDeliveryRemoteDs(this.client);
  @override
  Future<List<UppDeliveryNote>> fetchAll({
    void Function(int, int)? onProgress,
  }) async {
    final registry = StoreBranchIdentityRegistry.load(client);
    final rows = <UppDeliveryNote>[], identities = <String>{};
    List<dynamic>? after;
    String? snapshot;
    int? total;
    do {
      final result =
          await client.rpc(
                'get_upp_delivery_notes',
                params: {
                  'p_after': after,
                  'p_limit': DataBatchConfig.batchSize,
                  'p_snapshot': snapshot,
                },
              )
              as Map;
      snapshot ??= result['snapshot'] as String;
      total ??= (result['total'] as num).toInt();
      if (snapshot != result['snapshot'] ||
          total != (result['total'] as num).toInt()) {
        throw StateError(
          'Delivery notes changed while loading. Please refresh.',
        );
      }
      final page = result['rows'] as List;
      for (final raw in page) {
        final row = UppDeliveryNote(Map<String, dynamic>.from(raw as Map));
        if (!identities.add(row.identity) ||
            (after != null &&
                UppDeliveryNote.compareCursor(row.cursor, after) <= 0)) {
          throw StateError(
            'Duplicate or invalid delivery rows. Please refresh.',
          );
        }
        after = row.cursor;
        rows.add(row);
      }
      if (rows.length > total || (page.isEmpty && rows.length < total)) {
        throw StateError(
          'Delivery notes could not be loaded completely. Please refresh.',
        );
      }
      onProgress?.call(rows.length, total);
    } while (rows.length < total);
    await registry;
    return List.unmodifiable(rows);
  }
}
