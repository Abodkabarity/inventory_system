import 'picking_monitor_models.dart';

/// Frozen before any write. Retrying must reuse this exact request and payload.
class CorrectionAttempt {
  final String requestId, note, outcome;
  final MonitorItem item;
  final num qty;
  final bool returned;
  final DateTime createdAt;
  CorrectionAttempt({
    required this.requestId,
    required this.item,
    required this.qty,
    required this.outcome,
    required this.returned,
    required this.note,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().toUtc();
  Map<String, dynamic> toJson() => {
    'request_id': requestId,
    'item': item.toJson(),
    'qty': qty,
    'outcome': outcome,
    'returned': returned,
    'note': note,
    'created_at': createdAt.toIso8601String(),
  };
  factory CorrectionAttempt.fromJson(Map<String, dynamic> j) =>
      CorrectionAttempt(
        requestId: j['request_id'] as String,
        item: MonitorItem.fromJson(Map<String, dynamic>.from(j['item'] as Map)),
        qty: j['qty'] as num,
        outcome: j['outcome'] as String,
        returned: j['returned'] == true,
        note: j['note'] as String,
        createdAt: DateTime.parse(j['created_at'] as String),
      );
}
