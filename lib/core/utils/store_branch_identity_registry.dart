import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// App-wide display metadata for branches.
///
/// Raw branch names remain untouched for queries, matching, and writes.
/// Screen labels use [displayName]; XLSX reports use [excelName].
/// This registry only decorates names whose authoritative `branch_group` is 71.
class StoreBranchIdentityRegistry {
  StoreBranchIdentityRegistry._();

  static const _branchExportColumns = <String>{
    'branch',
    'branch_name',
    'BRANCH',
    'Branch',
    'Branch Name',
    'Warehouse',
    'warehouse',
    'from_branch',
    'to_branch',
    'source_branch',
    'destination_branch',
    'From Branch',
    'To Branch',
    'Source Branch',
    'Destination Branch',
  };

  static final ValueNotifier<Map<String, String>> groups =
      ValueNotifier<Map<String, String>>(const {});

  static Future<void>? _loading;

  static String _key(String? branchName) =>
      (branchName ?? '').trim().toUpperCase();

  static Future<void> load(SupabaseClient client, {bool force = false}) async {
    if (!force && groups.value.isNotEmpty) return;
    if (!force && _loading != null) return _loading!;

    _loading = _fetch(client);
    try {
      await _loading;
    } finally {
      _loading = null;
    }
  }

  static Future<void> _fetch(SupabaseClient client) async {
    try {
      final response = await client
          .from('branches')
          .select('branch_name, branch_group');
      final next = <String, String>{};
      for (final raw in List<Map<String, dynamic>>.from(response)) {
        final name = (raw['branch_name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        next[_key(name)] = (raw['branch_group'] ?? '').toString().trim();
      }
      if (client.auth.currentSession != null) {
        groups.value = Map<String, String>.unmodifiable(next);
      }
    } catch (_) {
      // Display metadata must never block Store workflows or printing.
    }
  }

  static bool isSeventyOne(String? branchName, [Map<String, String>? source]) {
    final group = (source ?? groups.value)[_key(branchName)];
    return group?.trim() == '71';
  }

  /// Use only for display labels. Keep the original name for
  /// database filters, grouping, imports, and file paths.
  static String displayName(String? branchName, [Map<String, String>? source]) {
    final name = (branchName ?? '').trim();
    if (name.isEmpty || !isSeventyOne(name, source)) return name;
    if (name.startsWith('71 ')) return name;
    return '71 $name';
  }

  /// Original branch identity for Excel; never adds the group 71 display badge.
  /// Resolve a known decorated label only when it is not itself a raw identity.
  static String excelName(String? branchName, [Map<String, String>? source]) {
    final name = (branchName ?? '').trim();
    final known = source ?? groups.value;
    if (!known.containsKey(_key(name)) && name.startsWith('71 ')) {
      final original = name.substring(3);
      if (isSeventyOne(original, known)) return original;
    }
    return name;
  }

  static Object? excelValue(String column, Object? value) =>
      _branchExportColumns.contains(column)
      ? excelName(value?.toString())
      : value;

  static Object? exportValue(String column, Object? value) {
    if (_branchExportColumns.contains(column)) {
      return displayName(value?.toString());
    }
    return value;
  }
}
