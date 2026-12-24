import 'stock_catalog.dart';
import 'upp_tibah_refill.dart';

/// Reuses a single pinned refill generation for the entire Overview register.
class StockRefillShortages {
  final TibahRefillRegister register;
  final Map<String, String> _quantities;
  StockRefillShortages(this.register)
    : _quantities = {
        for (final row in register.rows) row.code: row.text('shortage_qty'),
      };

  static StockCatalogItem apply(
    StockCatalogItem item,
    StockRefillShortages? source,
  ) => StockCatalogItem({
    ...item.data,
    'shortage_qty': source?._quantities[item.code],
    'shortage_as_of': source?.register.asOf,
    'shortage_generation': source?.register.id,
  }, distributionRules: item.distributionRules);
}
