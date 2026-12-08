import 'dart:convert';

class BranchExpiryCatalogProgress {
  final int loaded;
  final int? total;
  final bool verified, checking;
  const BranchExpiryCatalogProgress({
    this.loaded = 0,
    this.total,
    this.verified = false,
    this.checking = false,
  });
  double? get fraction => total == null
      ? null
      : verified
      ? 1
      : total == 0
      ? 0
      : (loaded / total!).clamp(0, .99);
  int? get percent => fraction == null ? null : (fraction! * 100).floor();
}

/// APG Scanner's eight-month window starts two months after the current month.
/// Saved expiry months remain available within their original project.
class BranchExpiryDatePolicy {
  final DateTime currentMonth;
  final List<BranchExpiryEntry> entries;
  BranchExpiryDatePolicy(DateTime currentMonth, this.entries)
    : currentMonth = DateTime(currentMonth.year, currentMonth.month);
  late final List<DateTime> generated = List.unmodifiable([
    for (var i = 2; i < 10; i++)
      DateTime(currentMonth.year, currentMonth.month + i),
  ]);
  late final Map<String, Set<DateTime>> _savedMonths = _indexSavedMonths();
  final _options = <String, List<DateTime>>{};
  Map<String, Set<DateTime>> _indexSavedMonths() {
    final result = <String, Set<DateTime>>{};
    for (final entry in entries) {
      result
          .putIfAbsent(entry.sessionId, () => {})
          .add(DateTime(entry.expiry.year, entry.expiry.month));
    }
    return result;
  }

  List<DateTime> optionsFor(String projectId) => _options.putIfAbsent(
    projectId,
    () => List.unmodifiable(
      ({...generated, ...?_savedMonths[projectId]}.toList()..sort()),
    ),
  );
  bool allows(String projectId, DateTime expiry) =>
      optionsFor(projectId).contains(DateTime(expiry.year, expiry.month));
  String get guidance {
    String label(DateTime month) =>
        '${month.month.toString().padLeft(2, '0')}/${month.year}';
    return 'Choose an expiry month from ${label(generated.first)} to ${label(generated.last)}, or a saved expiry month in this project.';
  }
}

class BranchExpiryEntry {
  final Map<String, dynamic> data;
  BranchExpiryEntry(Map<String, dynamic> value)
    : data = Map.unmodifiable(value);
  String get id => data['id'].toString();
  String get sessionId => data['session_id'].toString();
  String get projectName => (data['project_name'] ?? '').toString();
  String get itemCode => data['item_code'].toString();
  String get itemName => (data['item_name'] ?? '').toString();
  String get barcode => (data['barcode'] ?? '').toString();
  String get unit => data['unit_type'].toString();
  num get quantity => num.parse(data['quantity'].toString());
  DateTime get expiry => DateTime.parse(data['expiry_date'].toString());
  String get duplicateKey => data['duplicate_key'].toString();
  String get batch {
    final metadata = data['metadata'];
    for (final key in const ['batch_number', 'batch_no', 'batch']) {
      final value = data[key] ?? (metadata is Map ? metadata[key] : null);
      if (value is String || value is num) {
        final text = value.toString().trim();
        if (text.isNotEmpty) return text;
      }
    }
    return '';
  }
}

class BranchExpiryGroup {
  final List<BranchExpiryEntry> entries;
  final bool reviewed;
  BranchExpiryGroup(List<BranchExpiryEntry> rows, {required this.reviewed})
    : entries = List.unmodifiable(rows);
  BranchExpiryEntry get first => entries.first;
  String get key => first.duplicateKey;
  bool get duplicate => entries.length > 1;
  num get quantity => entries.fold<num>(0, (sum, e) => sum + e.quantity);
}

class BranchExpirySnapshot {
  final bool backendReady;
  final bool excelImportReady;
  final bool saveRecoveryReady;
  final bool projectDeleteReady;
  final bool inventoryReopenReady;
  final BranchExpiryProjectUndo? projectUndo;
  final String? sourceToken;
  final DateTime month;
  final int revision, total, unresolvedDuplicates;
  final DateTime? confirmedAt;
  final List<Map<String, dynamic>> projects;
  final List<BranchExpiryEntry> entries;
  final Set<String> reviewedKeys;

  BranchExpirySnapshot(Map<String, dynamic> data, this.entries)
    : backendReady = data['backend_ready'] != false,
      excelImportReady = data['excel_import_ready'] == true,
      saveRecoveryReady = data['save_recovery_ready'] == true,
      projectDeleteReady = data['project_delete_ready'] == true,
      inventoryReopenReady = data['inventory_reopen_ready'] == true,
      projectUndo = data['project_undo'] is Map
          ? BranchExpiryProjectUndo(
              Map<String, dynamic>.from(data['project_undo'] as Map),
            )
          : null,
      sourceToken = data['source_token']?.toString(),
      month = DateTime.parse(data['month'].toString()),
      revision = (data['revision'] as num).toInt(),
      total = (data['total'] as num).toInt(),
      unresolvedDuplicates = (data['unresolved_duplicates'] as num).toInt(),
      confirmedAt = DateTime.tryParse((data['confirmed_at'] ?? '').toString()),
      projects = List<Map<String, dynamic>>.from(data['projects'] as List),
      reviewedKeys = Set<String>.from(data['reviewed_keys'] as List);

  bool get confirmed => confirmedAt != null;

  /// Project/row IDs are provenance, not product identity. Automatic removal is
  /// deliberately stricter than merge: names, barcodes and quantities must match.
  List<List<BranchExpiryEntry>> get exactDuplicates {
    final grouped = <Object, List<BranchExpiryEntry>>{};
    for (final e in entries) {
      if (!e.quantity.isFinite || e.quantity <= 0) continue;
      final identity = (
        e.itemCode,
        e.itemName.trim(),
        e.barcode.trim(),
        e.unit.trim().toLowerCase(),
        e.expiry.year,
        e.expiry.month,
        e.batch,
        e.quantity,
      );
      grouped.putIfAbsent(identity, () => []).add(e);
    }
    return grouped.values
        .where((g) => g.length > 1)
        .map((g) => g..sort((a, b) => a.id.compareTo(b.id)))
        .toList();
  }

  int get redundantExactCount =>
      exactDuplicates.fold(0, (count, g) => count + g.length - 1);
  List<BranchExpiryGroup> get groups {
    final grouped = <String, List<BranchExpiryEntry>>{};
    for (final e in entries) {
      grouped.putIfAbsent(e.duplicateKey, () => []).add(e);
    }
    final result = grouped.entries
        .map(
          (e) => BranchExpiryGroup(
            e.value,
            reviewed: reviewedKeys.contains(e.key),
          ),
        )
        .toList();
    result.sort((a, b) {
      final aRank = a.duplicate ? (a.reviewed ? 1 : 0) : 2;
      final bRank = b.duplicate ? (b.reviewed ? 1 : 0) : 2;
      final rank = aRank.compareTo(bRank);
      if (rank != 0) return rank;
      final expiry = a.first.expiry.compareTo(b.first.expiry);
      return expiry != 0
          ? expiry
          : a.first.itemName.compareTo(b.first.itemName);
    });
    return result;
  }
}

class BranchExpiryProjectUndo {
  final String id, projectId, name;
  final int productCount;
  BranchExpiryProjectUndo(Map<String, dynamic> data)
    : id = data['id'].toString(),
      projectId = data['project_id'].toString(),
      name = data['name'].toString(),
      productCount = (data['product_count'] as num).toInt();
}

class BranchExpiryProduct {
  final String code, name, unit, subunit;
  final num subunitCount;
  final Set<String> barcodes;
  BranchExpiryProduct(Map<String, dynamic> data)
    : code = data['item_code'].toString(),
      name = (data['item_name'] ?? '').toString(),
      unit = (data['unit'] ?? 'BOX').toString().trim(),
      subunit = (data['subunit'] ?? '').toString().trim(),
      subunitCount = num.tryParse('${data['subunit_count']}') ?? 0,
      barcodes = _barcodes([data['barcodes'], data['barcode']]);

  List<String> get units => {
    unit,
    if (subunit.isNotEmpty &&
        subunitCount > 0 &&
        subunit.toLowerCase() != unit.toLowerCase())
      subunit,
  }.toList();

  /// The catalogue defines how many subunits make one main unit. Never infer
  /// that ratio from a unit name, barcode or quantity entered by the branch.
  num? toMainUnit(num quantity, String sourceUnit) {
    final source = sourceUnit.trim().toLowerCase();
    if (source == unit.toLowerCase()) return quantity;
    if (subunitCount.isFinite &&
        subunitCount > 0 &&
        source == subunit.toLowerCase()) {
      return quantity / subunitCount;
    }
    return null;
  }

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    return code.toLowerCase().contains(q) ||
        name.toLowerCase().contains(q) ||
        barcodes.any((b) => b.toLowerCase().contains(q));
  }

  static Set<String> _barcodes(dynamic value) {
    final result = <String>{};
    void collect(dynamic raw) {
      if (raw == null) return;
      if (raw is List) {
        for (final v in raw) {
          collect(v);
        }
        return;
      }
      final s = raw.toString().trim();
      if (s.startsWith('[')) {
        try {
          collect(jsonDecode(s));
          return;
        } catch (_) {
          /* Plain barcode. */
        }
      }
      result.addAll(
        s.split(',').map((b) => b.trim()).where((b) => b.isNotEmpty),
      );
    }

    collect(value);
    return result;
  }
}

/// A display-only bundle. Original rows and their units remain available for
/// guarded edits, Excel interchange and duplicate review.
class BranchExpiryUnitSummary {
  final List<BranchExpiryEntry> entries;
  final BranchExpiryProduct? product;
  BranchExpiryUnitSummary(List<BranchExpiryEntry> entries, this.product)
    : entries = List.unmodifiable(entries);

  BranchExpiryEntry get first => entries.first;
  num? get mainQuantity {
    final catalog = product;
    if (catalog == null) return null;
    num total = 0;
    for (final entry in entries) {
      final quantity = catalog.toMainUnit(entry.quantity, entry.unit);
      if (quantity == null) return null;
      total += quantity;
    }
    return total;
  }

  Map<String, num> get quantities {
    final result = <String, num>{};
    for (final entry in entries) {
      final unit = entry.unit.trim().toUpperCase();
      result.update(
        unit,
        (q) => q + entry.quantity,
        ifAbsent: () => entry.quantity,
      );
    }
    final main = product?.unit.toUpperCase();
    return {
      if (main != null && result.containsKey(main)) main: result[main]!,
      for (final entry in result.entries)
        if (entry.key != main) entry.key: entry.value,
    };
  }

  static List<BranchExpiryUnitSummary> group(
    List<BranchExpiryEntry> entries,
    List<BranchExpiryProduct> products, {
    bool combineProjects = false,
  }) {
    final catalog = {for (final product in products) product.code: product};
    final grouped = <Object, List<BranchExpiryEntry>>{};
    for (final entry in entries) {
      final key = (
        combineProjects ? '' : entry.sessionId,
        entry.itemCode,
        entry.batch,
        entry.expiry.year,
        entry.expiry.month,
      );
      grouped.putIfAbsent(key, () => []).add(entry);
    }
    return [
      for (final rows in grouped.values)
        BranchExpiryUnitSummary(rows, catalog[rows.first.itemCode]),
    ];
  }
}
