import 'dart:convert';
import 'branch_near_expiry.dart';

/// Local review decisions; writes happen only during final confirmation.
class BranchExpiryDuplicateDraft {
  final BranchExpirySnapshot source;
  final List<BranchExpiryEntry> originals;
  late List<BranchExpiryEntry> _entries = List.of(originals);
  List<BranchExpiryEntry>? _previous;
  BranchExpiryDuplicateDraft(this.source)
    : originals = List.unmodifiable(source.entries);
  List<BranchExpiryEntry> get entries => List.unmodifiable(_entries);
  bool get canUndo => _previous != null;
  static Object identity(BranchExpiryEntry e) =>
      (e.itemCode, e.batch, e.expiry.year, e.expiry.month);
  static Object mergeIdentity(BranchExpiryEntry e) =>
      (identity(e), e.unit.trim().toLowerCase());
  static String fingerprint(Iterable<BranchExpiryEntry> rows) {
    final sorted = rows.toList()..sort((a, b) => a.id.compareTo(b.id));
    return jsonEncode(
      sorted
          .map(
            (e) => [
              e.id,
              e.sessionId,
              e.projectName,
              e.itemCode,
              e.itemName,
              e.barcode,
              e.unit.trim().toLowerCase(),
              e.quantity.toString().replaceFirst(RegExp(r'\.0$'), ''),
              e.expiry.toIso8601String(),
              e.batch,
            ],
          )
          .toList(),
    );
  }

  List<List<BranchExpiryEntry>> get cases {
    final duplicateKeys = <String, int>{};
    for (final e in originals) {
      duplicateKeys.update(e.duplicateKey, (n) => n + 1, ifAbsent: () => 1);
    }
    final ids = originals
        .where((e) => duplicateKeys[e.duplicateKey]! > 1)
        .map((e) => e.id)
        .toSet();
    final groups = <Object, List<BranchExpiryEntry>>{};
    for (final e in originals) {
      if (ids.contains(e.id)) groups.putIfAbsent(identity(e), () => []).add(e);
    }
    return groups.values.toList();
  }

  List<BranchExpiryEntry> rowsFor(BranchExpiryEntry e) =>
      _entries.where((row) => identity(row) == identity(e)).toList();
  List<List<BranchExpiryEntry>> get mergeable => _mergeGroups(_entries);
  static List<List<BranchExpiryEntry>> _mergeGroups(
    Iterable<BranchExpiryEntry> rows,
  ) {
    final groups = <Object, List<BranchExpiryEntry>>{};
    for (final e in rows) {
      groups.putIfAbsent(mergeIdentity(e), () => []).add(e);
    }
    return groups.values
        .where(
          (g) =>
              g.length > 1 &&
              g.every((e) => e.quantity.isFinite && e.quantity > 0) &&
              g.fold<num>(0, (sum, e) => sum + e.quantity).isFinite,
        )
        .toList();
  }

  List<List<BranchExpiryEntry>> get identical => BranchExpirySnapshot({
    'month': source.month.toIso8601String(),
    'revision': source.revision,
    'total': _entries.length,
    'unresolved_duplicates': 0,
    'projects': source.projects,
    'reviewed_keys': <String>[],
  }, _entries).exactDuplicates;
  int get identicalCount => identical.fold(0, (n, g) => n + g.length - 1);
  void remove(String id) => removeRows([id]);

  /// Remove one project's complete displayed quantity for this product/month.
  void removeRows(Iterable<String> rowIds) {
    final ids = rowIds.toSet();
    if (!_entries.any((e) => ids.contains(e.id))) return;
    _previous = _entries;
    _entries = _entries.where((e) => !ids.contains(e.id)).toList();
  }

  void removeIdentical() {
    final ids = identical.expand((g) => g.skip(1)).map((e) => e.id).toSet();
    if (ids.isEmpty) return;
    _previous = _entries;
    _entries = _entries.where((e) => !ids.contains(e.id)).toList();
  }

  void merge({
    BranchExpiryEntry? product,
    List<BranchExpiryProduct> products = const [],
  }) {
    final scope = product == null ? _entries : rowsFor(product);
    final groups = _mergeGroups(scope);
    if (groups.isEmpty) return;
    _previous = _entries;
    final removed = <String>{};
    final totals = <String, num>{};
    final handled = <String>{};
    final catalog = {for (final p in products) p.code: p};
    final identities = {for (final group in groups) identity(group.first)};
    // Only an explicit Merge may normalize compatible units to one BOX row.
    // Otherwise Inventory must retain every project's unresolved quantities.
    for (final key in identities) {
      final rows = scope.where((entry) => identity(entry) == key).toList();
      final item = catalog[rows.first.itemCode];
      if (item == null ||
          item.unit.trim().toLowerCase() != 'box' ||
          rows.map((e) => e.unit.trim().toLowerCase()).toSet().length < 2) {
        continue;
      }
      final boxes =
          rows.where((e) => e.unit.trim().toLowerCase() == 'box').toList()
            ..sort((a, b) => a.id.compareTo(b.id));
      final quantities = rows
          .map((e) => item.toMainUnit(e.quantity, e.unit))
          .toList();
      if (boxes.isEmpty ||
          quantities.any((q) => q == null || !q.isFinite || q <= 0)) {
        continue;
      }
      final total = quantities.fold<num>(0, (sum, q) => sum + q!);
      if (!total.isFinite) continue;
      final survivor = boxes.first.id;
      totals[survivor] = total;
      removed.addAll(rows.where((e) => e.id != survivor).map((e) => e.id));
      handled.addAll(rows.map((e) => e.id));
    }
    for (final group in groups) {
      if (handled.contains(group.first.id)) continue;
      group.sort((a, b) => a.id.compareTo(b.id));
      totals[group.first.id] = group.fold<num>(0, (sum, e) => sum + e.quantity);
      removed.addAll(group.skip(1).map((e) => e.id));
    }
    _entries = [
      for (final e in _entries)
        if (!removed.contains(e.id))
          if (totals.containsKey(e.id))
            BranchExpiryEntry({...e.data, 'quantity': totals[e.id]})
          else
            e,
    ];
  }

  void undo() {
    if (_previous == null) return;
    _entries = _previous!;
    _previous = null;
  }

  List<Map<String, dynamic>> get changes {
    final current = {for (final e in _entries) e.id: e};
    return [
      for (final (index, original) in originals.indexed)
        if (!current.containsKey(original.id) ||
            current[original.id]!.quantity != original.quantity)
          {
            'excel_row': index + 6,
            'id': original.id,
            'action': current.containsKey(original.id) ? 'update' : 'delete',
            if (current.containsKey(original.id)) ...{
              'quantity': current[original.id]!.quantity,
              'expiry_date': original.data['expiry_date'],
            },
            'expected_quantity': original.quantity,
            'expected_expiry_date': original.data['expiry_date'],
            'expected_updated_at': original.data['updated_at'],
          },
    ];
  }

  /// A merge and all its removed copies always share one transaction.
  List<List<Map<String, dynamic>>> batches(int limit) {
    final originalById = {for (final e in originals) e.id: e};
    final groups = <Object, List<Map<String, dynamic>>>{};
    for (final change in changes) {
      groups
          .putIfAbsent(identity(originalById[change['id']]!), () => [])
          .add(change);
    }
    final result = <List<Map<String, dynamic>>>[];
    var batch = <Map<String, dynamic>>[];
    for (final group in groups.values) {
      if (group.length > limit) {
        throw StateError(
          'One product has more than $limit changed entries. Close this review and ask Inventory to help with this product.',
        );
      }
      if (batch.length + group.length > limit) {
        result.add(batch);
        batch = [];
      }
      batch.addAll(group);
    }
    if (batch.isNotEmpty) result.add(batch);
    return result;
  }
}
