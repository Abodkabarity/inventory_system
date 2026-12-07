import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/data_batch_config.dart';

import '../../../domain/entities/upp_index.dart';

class UppIndexRemoteDs implements UppIndexRepository {
  final SupabaseClient client;
  static const batchSize = DataBatchConfig.batchSize;

  const UppIndexRemoteDs(this.client);

  @override
  Future<UppIndexRegister> fetchAll() async {
    final rows = <UppIndexEntry>[];
    final identities = <String>{};
    String? snapshot;
    int? total;
    var products = 0;
    var multipleProducts = 0;
    var after = 0;
    do {
      final batch = Map<String, dynamic>.from(
        await client.rpc(
              'upp_index_page',
              params: {
                'p_after': after,
                'p_limit': batchSize,
                'p_snapshot': snapshot,
              },
            )
            as Map,
      );
      final nextSnapshot = batch['snapshot'] as String;
      final nextTotal = (batch['total'] as num).toInt();
      snapshot ??= nextSnapshot;
      total ??= nextTotal;
      if (snapshot != nextSnapshot || total != nextTotal) {
        throw StateError('The index changed while loading. Please refresh.');
      }
      products = (batch['products'] as num).toInt();
      multipleProducts = (batch['multiple_products'] as num).toInt();
      final page = (batch['rows'] as List)
          .map(
            (row) =>
                UppIndexEntry.fromMap(Map<String, dynamic>.from(row as Map)),
          )
          .toList();
      for (final row in page) {
        if (row.sourceRow <= after || !identities.add(row.identity)) {
          throw StateError(
            'The index returned duplicate rows. Please refresh.',
          );
        }
        after = row.sourceRow;
        rows.add(row);
      }
      if (rows.length > total || (page.isEmpty && rows.length < total)) {
        throw StateError(
          'The index could not be loaded completely. Please refresh.',
        );
      }
    } while (rows.length < total);
    return UppIndexRegister(
      rows: List.unmodifiable(rows),
      products: products,
      multipleProducts: multipleProducts,
    );
  }

  @override
  Future<UppIndexProduct> lookupProduct(String itemCode) async =>
      UppIndexProduct.fromMap(
        Map<String, dynamic>.from(
          await client.rpc(
                'upp_index_lookup_product',
                params: {'p_item_code': itemCode.trim()},
              )
              as Map,
        ),
      );

  @override
  Future<List<UppIndexProduct>> searchProducts(String query) async {
    final response = await client.rpc(
      'upp_index_search_products',
      params: {'p_query': query.trim(), 'p_limit': 30},
    );
    return (response as List)
        .map(
          (row) =>
              UppIndexProduct.fromMap(Map<String, dynamic>.from(row as Map)),
        )
        .toList(growable: false);
  }

  @override
  Future<bool> addLink(
    String itemCode,
    String drugCode, {
    String? catalogKey,
  }) async {
    final result = await client.rpc(
      catalogKey == null ? 'upp_index_add_link' : 'upp_index_add_catalog_link',
      params: {
        'p_item_code': itemCode.trim(),
        'p_drug_code': drugCode.trim(),
        'p_catalog_key': ?catalogKey,
      },
    );
    return (result as Map)['created'] == true;
  }
}
