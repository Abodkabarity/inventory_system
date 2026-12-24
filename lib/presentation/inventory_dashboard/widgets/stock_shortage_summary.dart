import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import '../../../domain/entities/stock_catalog.dart';
import 'stock_catalog_visuals.dart';

final _shortageNumber = NumberFormat('#,##0.####', 'en');
String stockShortageLabel(StockCatalogItem item) => item.shortageQty == null
    ? '\u2014'
    : _shortageNumber.format(item.shortageQty);

class StockShortageSummary extends StatelessWidget {
  final StockCatalogItem item;
  const StockShortageSummary({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final qty = item.shortageQty;
    final color = (qty ?? 0) > 0 ? catalogRose : catalogMuted;
    return Tooltip(
      message:
          'UPP Shortage QTY: max(Total Sales Qty \u2212 Total MRN Qty, 0).',
      child: CatalogMetric(
        key: const ValueKey('stock-shortage-summary'),
        title: 'UPP Shortage QTY',
        value: stockShortageLabel(item),
        caption: qty == null
            ? 'Not available'
            : catalogDate(item.data['shortage_as_of']),
        color: color,
        icon: Icons.inventory_2_outlined,
      ),
    );
  }
}
