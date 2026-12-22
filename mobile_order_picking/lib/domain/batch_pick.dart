import 'package:equatable/equatable.dart';

enum PickOutcome { pending, full, short, notFound, barcodeUnreadable }

class BatchAllocation extends Equatable {
  final String batchNo;
  final num qty;
  const BatchAllocation({required this.batchNo, required this.qty});
  factory BatchAllocation.fromJson(Map<String, dynamic> json) =>
      BatchAllocation(
        batchNo: (json['batch_no'] ?? '').toString(),
        qty: _number(json['qty']),
      );
  @override
  List<Object?> get props => [batchNo, qty];
}

class BatchStock extends Equatable {
  final String batchNo;
  final num availableQty;
  const BatchStock({required this.batchNo, required this.availableQty});
  factory BatchStock.fromJson(Map<String, dynamic> json) => BatchStock(
    batchNo: (json['batch_no'] ?? '').toString(),
    availableQty: _number(json['available_qty']),
  );
  @override
  List<Object?> get props => [batchNo, availableQty];
}

class BatchPick extends Equatable {
  final List<BatchAllocation> missingBatches;
  final bool pendingUpdate;
  final String preparedBy;
  final bool notFound;
  final bool barcodeUnreadable;
  final DateTime? handledAt;
  final String id;
  final String itemCode;
  final int revision;
  final String status;
  final num qty;
  final num expectedQty;
  final String scannedBarcode;
  final List<BatchAllocation> allocations;
  const BatchPick({
    this.missingBatches = const [],
    this.pendingUpdate = false,
    this.preparedBy = '',
    this.notFound = false,
    this.barcodeUnreadable = false,
    this.handledAt,
    required this.id,
    required this.itemCode,
    required this.revision,
    required this.status,
    required this.qty,
    required this.expectedQty,
    required this.scannedBarcode,
    required this.allocations,
  });
  factory BatchPick.fromJson(Map<String, dynamic> json) => BatchPick(
    missingBatches: _rows(
      json['missing_batches'],
    ).map(BatchAllocation.fromJson).toList(),
    pendingUpdate: json['update_uploaded'] == true,
    preparedBy: (json['prepared_by'] ?? '').toString(),
    notFound: json['not_found'] == true,
    barcodeUnreadable: json['barcode_unreadable'] == true,
    handledAt: DateTime.tryParse((json['handled_at'] ?? '').toString()),
    id: json['id'].toString(),
    itemCode: json['item_code'].toString(),
    revision: _number(json['revision']).toInt(),
    status: json['status'].toString(),
    qty: _number(json['qty']),
    expectedQty: _number(json['expected_qty']),
    scannedBarcode: (json['scanned_barcode'] ?? '').toString(),
    allocations: _rows(
      json['allocations'],
    ).map(BatchAllocation.fromJson).toList(),
  );
  bool get confirmed =>
      const ['confirmed', 'submitted', 'reconciled'].contains(status);
  bool get uploaded => status == 'submitted' || status == 'reconciled';
  bool get active => status != 'released';
  PickOutcome get outcome => !confirmed
      ? PickOutcome.pending
      : notFound
      ? PickOutcome.notFound
      : barcodeUnreadable
      ? PickOutcome.barcodeUnreadable
      : qty < expectedQty
      ? PickOutcome.short
      : PickOutcome.full;
  @override
  List<Object?> get props => [
    missingBatches,
    pendingUpdate,
    id,
    itemCode,
    revision,
    status,
    qty,
    expectedQty,
    scannedBarcode,
    allocations,
    notFound,
    barcodeUnreadable,
    handledAt,
    preparedBy,
  ];
}

class BatchWorkspace {
  final bool canReconcile;
  final String ledgerHash;
  final int revision;
  final bool busy;
  final String heldBy;
  final String reportDate;
  final BatchPick? line;
  final List<BatchStock> stock;
  const BatchWorkspace({
    this.canReconcile = false,
    this.ledgerHash = '',
    required this.revision,
    required this.busy,
    required this.heldBy,
    required this.reportDate,
    required this.line,
    required this.stock,
  });
  factory BatchWorkspace.fromJson(Map<String, dynamic> json) => BatchWorkspace(
    canReconcile: json['can_reconcile'] == true,
    ledgerHash: (json['ledger_hash'] ?? '').toString(),
    revision: _number(json['revision']).toInt(),
    busy: json['busy'] == true,
    heldBy: (json['held_by'] ?? '').toString(),
    reportDate: (json['report_date'] ?? '').toString(),
    line: json['line'] == null
        ? null
        : BatchPick.fromJson(Map<String, dynamic>.from(json['line'] as Map)),
    stock: _rows(json['stock']).map(BatchStock.fromJson).toList(),
  );
}

num _number(dynamic value) =>
    value is num ? value : num.tryParse('$value') ?? 0;
List<Map<String, dynamic>> _rows(dynamic value) => (value as List? ?? [])
    .map((e) => Map<String, dynamic>.from(e as Map))
    .toList();
