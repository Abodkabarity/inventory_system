import 'dart:convert';

class UppDeliveryField {
  final String key, label;
  final double width;
  const UppDeliveryField(this.key, this.label, this.width);
}

const uppDeliveryFields = [
  UppDeliveryField('dvn_no', 'DVN No', 140),
  UppDeliveryField('dvn_date', 'DVN Date', 140),
  UppDeliveryField('item_code', 'Item Code', 175),
  UppDeliveryField('item_name', 'Item Name', 350),
  UppDeliveryField('qty', 'Qty', 120),
  UppDeliveryField('warehouse', 'Warehouse', 175),
  UppDeliveryField('reference', 'Reference', 190),
  UppDeliveryField('customer', 'Customer', 350),
  UppDeliveryField('customer_ref', 'Customer Ref', 190),
  UppDeliveryField('unit_type', 'Unit Type', 140),
  UppDeliveryField('batch_no', 'Batch No', 160),
  UppDeliveryField('expiry_date', 'Expiry Date', 150),
];

class UppDeliveryNote {
  final Map<String, dynamic> values;
  UppDeliveryNote(Map<String, dynamic> values)
    : values = Map.unmodifiable(values);
  String text(String key) => values[key]?.toString() ?? '';
  List<dynamic> get cursor => [
    values['company_id'],
    values['customer_id'],
    values['source_month'],
    values['source_row'],
  ];
  String get identity => jsonEncode(cursor);
  String get documentIdentity => jsonEncode([
    values['company_id'],
    values['customer_id'],
    values['dvn_no'],
    values['dvn_date'],
  ]);
  static int compareCursor(List<dynamic> left, List<dynamic> right) {
    for (var i = 0; i < 4; i++) {
      final result = i == 2
          ? (left[i] as String).compareTo(right[i] as String)
          : (left[i] as num).compareTo(right[i] as num);
      if (result != 0) return result;
    }
    return 0;
  }
}

/// Exact decimal summation for Qty; never round database values through double.
String sumUppDeliveryQty(Iterable<UppDeliveryNote> rows) {
  var total = BigInt.zero, scale = 0;
  for (final row in rows) {
    final value = row.text('qty');
    if (value.isEmpty) continue;
    if (!RegExp(r'^[+-]?\d+(?:\.\d+)?$').hasMatch(value)) {
      throw StateError('Invalid delivery Qty.');
    }
    final parts = value.replaceFirst(RegExp(r'^[+-]'), '').split('.');
    final digits = parts.length == 2 ? parts[1].length : 0;
    if (digits > scale) {
      total *= BigInt.from(10).pow(digits - scale);
      scale = digits;
    }
    var amount =
        BigInt.parse(parts.join()) * BigInt.from(10).pow(scale - digits);
    if (value.startsWith('-')) amount = -amount;
    total += amount;
  }
  final negative = total.isNegative;
  var text = total.abs().toString().padLeft(scale + 1, '0');
  if (scale > 0) {
    text =
        '${text.substring(0, text.length - scale)}.${text.substring(text.length - scale)}';
    text = text
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
  return '${negative ? '-' : ''}$text';
}

String formatUppDeliveryQty(String value) {
  final parts = value.split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
  return '$whole${parts.length > 1 ? '.${parts[1]}' : ''}';
}

abstract class UppDeliveryRepository {
  Future<List<UppDeliveryNote>> fetchAll({void Function(int, int)? onProgress});
}
