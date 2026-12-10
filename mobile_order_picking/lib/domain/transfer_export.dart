/// Only the six ERP template fields. Never populate these from local drafts.
class TransferExportRow {
  final String itemCode;
  final num quantity;
  final String description;
  final String batchNo;
  final DateTime? expiryDate;
  final num batchQty;

  const TransferExportRow({
    required this.itemCode,
    required this.quantity,
    required this.description,
    required this.batchNo,
    required this.expiryDate,
    required this.batchQty,
  });

  factory TransferExportRow.fromJson(Map<String, dynamic> row) {
    final expiry = row['expiry_date'];
    DateTime? date;
    if (expiry != null) {
      if (expiry is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(expiry)) {
        throw const FormatException('Invalid export expiry date.');
      }
      date = DateTime.tryParse('${expiry}T00:00:00Z');
      if (date == null || date.toIso8601String().substring(0, 10) != expiry) {
        throw const FormatException('Invalid export expiry date.');
      }
    }
    return TransferExportRow(
      itemCode: row['item_code'] as String,
      quantity: row['quantity'] as num,
      description: row['description'] as String,
      batchNo: row['batch_no'] as String,
      expiryDate: date,
      batchQty: row['batch_qty'] as num,
    );
  }
}
