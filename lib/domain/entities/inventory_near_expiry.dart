import 'branch_near_expiry.dart';

DateTime nearExpiryUaeMonth([DateTime? now]) {
  final uae = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 4));
  return DateTime(uae.year, uae.month);
}

enum NearExpiryBranchStatus {
  confirmed('Confirmed'),
  inProgress('In progress'),
  notStarted('Not started');

  const NearExpiryBranchStatus(this.label);
  final String label;
}

class InventoryExpiryBranch {
  const InventoryExpiryBranch({
    required this.name,
    required this.active,
    required this.projectCount,
    required this.entryCount,
    this.confirmedAt,
    this.revision = 0,
  });
  final String name;
  final bool active;
  final int projectCount, entryCount;
  final int revision;
  final DateTime? confirmedAt;
  NearExpiryBranchStatus get status => confirmedAt != null
      ? NearExpiryBranchStatus.confirmed
      : projectCount > 0 || entryCount > 0
      ? NearExpiryBranchStatus.inProgress
      : NearExpiryBranchStatus.notStarted;
}

class InventoryExpiryRow {
  InventoryExpiryRow({
    required this.branch,
    required this.confirmedAt,
    required this.summary,
  });
  final String branch;
  final DateTime confirmedAt;
  final BranchExpiryUnitSummary summary;
  BranchExpiryEntry get first => summary.first;
  // A saved BOX quantity needs no conversion. A missing catalogue ratio must
  // never turn STRIP values into guessed BOX values or remove historical rows.
  bool get _savedBoxesOnly =>
      summary.product == null &&
      summary.entries.every((e) => e.unit.trim().toUpperCase() == 'BOX');
  num? get quantity {
    final value =
        summary.mainQuantity ??
        (_savedBoxesOnly
            ? summary.entries.fold<num>(0, (sum, e) => sum + e.quantity)
            : null);
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  String get unit =>
      summary.product?.unit.toUpperCase() ?? (_savedBoxesOnly ? 'BOX' : '');
  String get projects =>
      (summary.entries.map((e) => e.projectName).toSet().toList()..sort()).join(
        ', ',
      );
}

class InventoryExpiryReport {
  InventoryExpiryReport({
    required this.month,
    required List<InventoryExpiryBranch> branches,
    required List<InventoryExpiryRow> rows,
  }) : branches = List.unmodifiable(branches),
       rows = List.unmodifiable(rows);
  final DateTime month;
  final List<InventoryExpiryBranch> branches;
  final List<InventoryExpiryRow> rows;
  int count(NearExpiryBranchStatus status) =>
      branches.where((b) => b.status == status).length;
  int get conversionIssues => rows.where((r) => r.quantity == null).length;
}

class InventoryExpiryProgress {
  const InventoryExpiryProgress(this.checked, this.total, this.message);
  final int checked, total;
  final String message;
  double? get fraction => total == 0 ? null : (checked / total).clamp(0, 1);
}
