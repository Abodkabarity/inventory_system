enum RefillFieldKind { text, number, percent, money }

class RefillField {
  final String key, label;
  final RefillFieldKind kind;
  final double width;
  const RefillField(
    this.key,
    this.label, [
    this.kind = RefillFieldKind.number,
    this.width = 175,
  ]);
}

const tibahRefillFields = [
  RefillField('item_code', 'Item Code', RefillFieldKind.text, 175),
  RefillField('item_name', 'Item Name', RefillFieldKind.text, 330),
  RefillField('tibah_sales', 'Taibah Sales'),
  RefillField('disbursements', 'Disbursements'),
  RefillField('tibah_mrn', 'MRN'),
  RefillField('dvn_from_apg', 'DVN from APG'),
  RefillField('total_value', 'Total Value', RefillFieldKind.money),
  RefillField(
    'supply_from_apg_pct',
    '% of Supply From APG',
    RefillFieldKind.percent,
    210,
  ),
  RefillField(
    'total_pending_supply',
    'Total Pending Supply',
    RefillFieldKind.number,
    200,
  ),
  RefillField(
    'tibah_sales_vs_apg',
    'Tibah Sales Vs APG',
    RefillFieldKind.percent,
    195,
  ),
  RefillField(
    'actual_pending_qty',
    'Actual Pending Qty',
    RefillFieldKind.number,
    190,
  ),
  RefillField(
    'rafed_last_week',
    'Qty from Rafed Last Week',
    RefillFieldKind.number,
    230,
  ),
  RefillField('shortage_qty', 'Shortage Qty'),
  RefillField('total_sales_qty', 'Total Sales Qty'),
  RefillField('total_mrn_qty', 'Total MRN Qty'),
  RefillField('fulfillment_pct', 'Fulfillment %', RefillFieldKind.percent),
  RefillField('upp_scope', 'UPP Scope', RefillFieldKind.text, 145),
  RefillField('included_thiqa', 'Included in Thiqa', RefillFieldKind.text, 190),
  RefillField('included_basic', 'Included In Basic', RefillFieldKind.text, 190),
  RefillField('category', 'Category', RefillFieldKind.text, 200),
  RefillField('sub_category', 'Sub_Cat', RefillFieldKind.text, 200),
  RefillField('supplier', 'Supplier', RefillFieldKind.text, 285),
  RefillField('barcode', 'Item Barcode', RefillFieldKind.text, 190),
  RefillField(
    'store_classification',
    'Store Classification',
    RefillFieldKind.text,
    200,
  ),
];

class TibahRefillRow {
  final Map<String, dynamic> values;
  TibahRefillRow(Map<String, dynamic> values)
    : values = Map.unmodifiable(values);
  String text(String key) => values[key]?.toString() ?? '';
  String get code => text('item_code');
  bool get hasActivity => values['has_activity'] == true;
  bool get hasIndex => values['has_index'] == true;
  bool get missingDoh => values['missing_doh'] == true;
  bool get missingCost => values['missing_cost'] == true;
  bool positive(String key) =>
      num.tryParse(text(key))?.isNegative == false &&
      num.tryParse(text(key)) != 0;
  String? problem(String key) {
    if (values[key] != null) return null;
    return switch (key) {
      'supply_from_apg_pct' =>
        'Not available: minimum of Taibah Sales and Disbursements is zero.',
      'tibah_sales_vs_apg' ||
      'fulfillment_pct' => 'Not available: Total Sales Qty is zero.',
      'total_value' => 'Unit Cost is missing from the catalog.',
      _ => null,
    };
  }

  List<String> get notes => [
    if (!hasIndex)
      'No Drug Code is linked in UPP Index; mapped sales/MRN cannot be assigned to this product.',
    if (missingDoh) 'Current HAAD Code has no matching DOH Drug record.',
    if (missingCost) 'Unit Cost is missing; Total Value is unavailable.',
    if (num.tryParse(text('actual_pending_qty'))?.isNegative == true)
      'Negative pending Qty is preserved by the Excel formulas.',
  ];
}

class TibahRefillRegister {
  final List<TibahRefillRow> rows;
  final Map<String, dynamic> generation;
  const TibahRefillRegister(this.rows, this.generation);
  String get id => generation['id'] as String;
  String get asOf => generation['as_of'] as String;
  Map<String, dynamic> get sources =>
      Map<String, dynamic>.from(generation['sources'] as Map? ?? {});
}

abstract class TibahRefillRepository {
  Future<TibahRefillRegister> fetchAll({
    bool force = false,
    void Function(int, int)? onProgress,
  });
}

String sumTibahRefill(Iterable<TibahRefillRow> rows, String key) {
  var total = BigInt.zero, scale = 0;
  for (final row in rows) {
    final text = row.text(key);
    if (text.isEmpty) continue;
    if (!RegExp(r'^[+-]?\d+(?:\.\d+)?$').hasMatch(text)) {
      throw StateError('Invalid prepared numeric value for $key.');
    }
    final parts = text.replaceFirst(RegExp(r'^[+-]'), '').split('.');
    final digits = parts.length > 1 ? parts[1].length : 0;
    if (digits > scale) {
      total *= BigInt.from(10).pow(digits - scale);
      scale = digits;
    }
    var value =
        BigInt.parse(parts.join()) * BigInt.from(10).pow(scale - digits);
    if (text.startsWith('-')) value = -value;
    total += value;
  }
  var text = total.abs().toString().padLeft(scale + 1, '0');
  if (scale > 0) {
    text =
        '${text.substring(0, text.length - scale)}.${text.substring(text.length - scale)}'
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '');
  }
  return '${total.isNegative ? '-' : ''}$text';
}
