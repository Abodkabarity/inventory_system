class SavedOrderDraft {
  final String id;
  final String itemCode;
  final String itemName;
  final int oldQty;
  final int newQty;
  final String reason;
  final bool applyMaxAdj;

  const SavedOrderDraft({
    required this.id,
    required this.itemCode,
    required this.itemName,
    required this.oldQty,
    required this.newQty,
    required this.reason,
    required this.applyMaxAdj,
  });

  factory SavedOrderDraft.fromMap(Map<String, dynamic> row) {
    int quantity(String field) {
      final value = num.tryParse('${row[field]}');
      if (value == null ||
          !value.isFinite ||
          value < 0 ||
          value != value.round()) {
        throw const FormatException('A saved quantity is invalid.');
      }
      return value.toInt();
    }

    final code = '${row['item_code'] ?? ''}';
    final id = '${row['id'] ?? ''}';
    final reason = '${row['reason'] ?? ''}';
    if (code.isEmpty || id.isEmpty || reason.trim().isEmpty) {
      throw const FormatException('A saved change is incomplete.');
    }
    return SavedOrderDraft(
      id: id,
      itemCode: code,
      itemName: '${row['item_name'] ?? ''}',
      oldQty: quantity('old_qty'),
      newQty: quantity('new_qty'),
      reason: reason,
      applyMaxAdj: row['apply_max_adj'] == true,
    );
  }
}

class OrderSubmissionSnapshot {
  final String runDate;
  final String branch;
  final String status;
  final String reviewToken;
  final List<SavedOrderDraft> drafts;

  OrderSubmissionSnapshot({
    required this.runDate,
    required this.branch,
    required this.status,
    required this.reviewToken,
    required List<SavedOrderDraft> drafts,
  }) : drafts = List.unmodifiable(drafts);

  factory OrderSubmissionSnapshot.fromMap(
    Map<String, dynamic> value, {
    required String runDate,
    required String branch,
  }) {
    final raw = value['drafts'];
    if (value['run_date'] != runDate ||
        value['branch'] != branch ||
        !const ['draft', 'submitted'].contains(value['status']) ||
        raw is! List ||
        value['draft_count'] != raw.length ||
        value['review_token'] is! String ||
        (value['review_token'] as String).isEmpty) {
      throw const FormatException(
        'Saved changes could not be verified. Refresh and retry.',
      );
    }
    final rows = raw
        .map(
          (r) => SavedOrderDraft.fromMap(Map<String, dynamic>.from(r as Map)),
        )
        .toList();
    if (rows.map((r) => r.itemCode).toSet().length != rows.length ||
        rows.map((r) => r.id).toSet().length != rows.length) {
      throw const FormatException('Saved changes contain duplicate products.');
    }
    return OrderSubmissionSnapshot(
      runDate: runDate,
      branch: branch,
      status: value['status'] as String,
      reviewToken: value['review_token'] as String,
      drafts: rows,
    );
  }
}
