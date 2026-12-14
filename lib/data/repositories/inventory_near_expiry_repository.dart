import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/stock_management_load_config.dart';
import '../../core/utils/store_branch_identity_registry.dart';
import '../../domain/entities/branch_near_expiry.dart';
import '../../domain/entities/inventory_near_expiry.dart';
import 'branch_near_expiry_repository.dart';

/// Read-only adapter. Uses the installed scanner permissions and month locks;
/// never creates a month, confirms a branch, recovers a write or changes stock.
abstract interface class InventoryExpiryReader {
  Future<void> checkInventoryAccess();
  Future<List<Map<String, dynamic>>> branches();
  Future<Map<String, dynamic>> page(
    String branch,
    DateTime month,
    int offset,
    int limit,
  );
  Future<List<BranchExpiryProduct>> products(Set<String> codes);
}

abstract interface class InventoryExpiryMonthActions {
  Future<List<String>> pendingReopens();
  Future<void> reopen(
    InventoryExpiryBranch branch,
    DateTime month,
    String reason,
  );
  Future<void> recoverReopen(String branch, DateTime month);
}

class SupabaseInventoryExpiryReader
    implements InventoryExpiryReader, InventoryExpiryMonthActions {
  SupabaseInventoryExpiryReader(this.client)
    : _user = client.auth.currentUser?.id,
      _catalog = SupabaseBranchNearExpiryRepository(client),
      _reopen = SupabaseBranchNearExpiryRepository(
        client,
        pendingPrefix: _reopenPrefix,
      );
  static const _reopenPrefix = 'inventory_near_expiry_reopen_v1';
  final SupabaseBranchNearExpiryRepository _reopen;
  final SupabaseClient client;
  final SupabaseBranchNearExpiryRepository _catalog;
  final String? _user;
  static const _timeout = Duration(seconds: 45);
  void _checkAccount() {
    if (_user == null || client.auth.currentUser?.id != _user) {
      throw StateError('Your account changed. Open Near Expiry again.');
    }
  }

  @override
  Future<void> checkInventoryAccess() async {
    _checkAccount();
    final user = await client
        .from('app_users')
        .select('role,is_active')
        .eq('user_id', _user!)
        .maybeSingle()
        .timeout(_timeout);
    _checkAccount();
    if (user?['is_active'] != true ||
        '${user?['role']}'.trim().toLowerCase() != 'inventory') {
      throw StateError(
        'An active Inventory account is required to view this page.',
      );
    }
  }

  @override
  Future<List<String>> pendingReopens() async {
    _checkAccount();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    _checkAccount();
    final prefix = '$_reopenPrefix:$_user:';
    return (prefs
        .getKeys()
        .where((k) => k.startsWith(prefix))
        .map(
          (k) =>
              Uri.decodeComponent(k.substring(prefix.length).split(':').first),
        )
        .toSet()
        .toList()
      ..sort());
  }

  @override
  Future<void> reopen(
    InventoryExpiryBranch branch,
    DateTime month,
    String reason,
  ) async {
    await checkInventoryAccess();
    if (month != nearExpiryUaeMonth()) {
      throw StateError('Only the current month can be reopened.');
    }
    final snapshot = await _reopen.load(branch.name, month: month);
    if (!snapshot.inventoryReopenReady || !snapshot.saveRecoveryReady) {
      throw StateError(
        'Inventory reopening is not activated on the server yet.',
      );
    }
    if (_reopen.hasPendingSave) {
      throw StateError(SupabaseBranchNearExpiryRepository.pendingSaveMessage);
    }
    if (snapshot.revision != branch.revision ||
        snapshot.confirmedAt != branch.confirmedAt ||
        !snapshot.confirmed) {
      throw StateError(
        'The branch status changed. Refresh before cancelling confirmation.',
      );
    }
    await checkInventoryAccess();
    _checkAccount();
    await _reopen.mutate(branch.name, branch.revision, 'inventory_reopen', {
      'month': month.toIso8601String().substring(0, 10),
      'expected_confirmed_at': branch.confirmedAt!.toUtc().toIso8601String(),
      'reason': reason.trim(),
    });
    _checkAccount();
  }

  @override
  Future<void> recoverReopen(String branch, DateTime month) async {
    await checkInventoryAccess();
    await _reopen.load(branch, month: month);
    _checkAccount();
    await _reopen.recoverPendingSave(branch);
    _checkAccount();
  }

  @override
  Future<List<Map<String, dynamic>>> branches() async {
    _checkAccount();
    final rows = <Map<String, dynamic>>[];
    final names = <String>{};
    int? total;
    for (var offset = 0; ;) {
      final page = await client
          .from('branches')
          .select('branch_name,is_active,branch_group')
          .order('branch_name')
          .range(offset, offset + StockManagementLoadConfig.batchSize - 1)
          .count(CountOption.exact)
          .timeout(_timeout);
      _checkAccount();
      total ??= page.count;
      if (page.count != total || (page.data.isEmpty && rows.length < total)) {
        throw StateError(
          'The branch list changed or is incomplete. Please refresh.',
        );
      }
      for (final row in page.data) {
        if (!names.add('${row['branch_name']}')) {
          throw StateError('Duplicate branches were returned. Please refresh.');
        }
        rows.add(row);
      }
      if (rows.length == total) {
        StoreBranchIdentityRegistry.groups.value = Map.unmodifiable({
          for (final branch in rows)
            '${branch['branch_name']}'.trim().toUpperCase():
                '${branch['branch_group'] ?? ''}'.trim(),
        });
        return rows;
      }
      if (rows.length > total) {
        throw StateError('The branch list changed. Please refresh.');
      }
      offset += page.data.length;
    }
  }

  @override
  Future<Map<String, dynamic>> page(
    String branch,
    DateTime month,
    int offset,
    int limit,
  ) async {
    _checkAccount();
    final raw = await client
        .rpc(
          'branch_near_expiry_workspace',
          params: {
            'p_branch': branch,
            'p_action': 'load',
            'p_payload': {
              'month': month.toIso8601String().substring(0, 10),
              'offset': offset,
              'limit': limit,
            },
          },
        )
        .timeout(_timeout);
    _checkAccount();
    return Map<String, dynamic>.from(raw as Map);
  }

  @override
  Future<List<BranchExpiryProduct>> products(Set<String> codes) async {
    if (codes.isEmpty) return [];
    _checkAccount();
    // item_report_apg deliberately has no direct client SELECT grant. Keep the
    // installed active/unblocked catalogue reader and its completeness checks.
    // Saved rows are not removed when catalogue eligibility changes: unknown
    // subunit conversions remain explicitly flagged in the report.
    final products = await _catalog.catalog();
    _checkAccount();
    return products.where((p) => codes.contains(p.code)).toList();
  }
}

class InventoryNearExpiryRepository {
  InventoryNearExpiryRepository(this.reader);
  final InventoryExpiryReader reader;

  /// Preserve the branch's explicit merge decisions. Different projects never
  /// collapse into one report row. Repeated rows of the same unit within one
  /// project also stay separate; do not guess how subunits belong to them.
  Iterable<BranchExpiryUnitSummary> _reportSummaries(
    List<BranchExpiryEntry> entries,
    List<BranchExpiryProduct> products,
  ) sync* {
    for (final summary in BranchExpiryUnitSummary.group(entries, products)) {
      final units = <String>{};
      final repeated = summary.entries.any(
        (entry) => !units.add(entry.unit.trim().toLowerCase()),
      );
      if (repeated) {
        for (final entry in summary.entries) {
          yield BranchExpiryUnitSummary([entry], summary.product);
        }
      } else {
        // A single BOX and its STRIP component are one project's quantity.
        yield summary;
      }
    }
  }

  bool get canReopen => reader is InventoryExpiryMonthActions;
  Future<List<String>> pendingReopens() => reader is InventoryExpiryMonthActions
      ? (reader as InventoryExpiryMonthActions).pendingReopens()
      : Future.value(const []);
  Future<void> reopen(
    InventoryExpiryBranch branch,
    DateTime month,
    String reason,
  ) async {
    await reader.checkInventoryAccess();
    if (reader is! InventoryExpiryMonthActions) {
      throw StateError('Reopening is unavailable.');
    }
    await (reader as InventoryExpiryMonthActions).reopen(branch, month, reason);
  }

  Future<void> recoverReopen(String branch, DateTime month) async {
    await reader.checkInventoryAccess();
    if (reader is! InventoryExpiryMonthActions) {
      throw StateError('Reopening is unavailable.');
    }
    await (reader as InventoryExpiryMonthActions).recoverReopen(branch, month);
  }

  Future<void> _tail = Future.value();

  Future<InventoryExpiryReport> load(
    DateTime month, {
    void Function(InventoryExpiryProgress)? onProgress,
    bool Function()? isCurrent,
  }) {
    final result = Completer<InventoryExpiryReport>();
    // Rapid month changes cancel queued work and do not multiply in-flight
    // requests. At most two branch reads run across loads of this page.
    _tail = _tail.then((_) async {
      try {
        result.complete(
          await _load(month, onProgress: onProgress, isCurrent: isCurrent),
        );
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<InventoryExpiryReport> _load(
    DateTime month, {
    void Function(InventoryExpiryProgress)? onProgress,
    bool Function()? isCurrent,
  }) async {
    void current() {
      if (isCurrent?.call() == false) throw StateError('Loading cancelled.');
    }

    current();
    await reader.checkInventoryAccess();
    current();
    final roster = await reader.branches();
    current();
    final statuses = <InventoryExpiryBranch>[];
    final confirmed = <(String, DateTime, List<BranchExpiryEntry>)>[];
    var next = 0, checked = 0;
    Object? failure;
    onProgress?.call(
      InventoryExpiryProgress(
        0,
        roster.length,
        'Checking branch confirmations…',
      ),
    );
    Future<void> worker() async {
      while (failure == null && next < roster.length) {
        current();
        final branch = roster[next++];
        final name = branch['branch_name'] as String;
        try {
          // Only one row is read for unfinished branches. Their product data
          // never enters the report or export. Confirmed rows are immutable.
          final first = await reader.page(name, month, 0, 1);
          current();
          final date = DateTime.tryParse('${first['month']}');
          if (date?.year != month.year || date?.month != month.month) {
            throw StateError('A different month was returned. Please refresh.');
          }
          final rawTotal = first['total'];
          if (rawTotal is! num ||
              !rawTotal.isFinite ||
              rawTotal < 0 ||
              rawTotal != rawTotal.toInt()) {
            throw StateError(
              'Invalid branch totals were returned. Please refresh.',
            );
          }
          final total = rawTotal.toInt();
          final time = DateTime.tryParse('${first['confirmed_at'] ?? ''}');
          if (first['confirmed_at'] != null && time == null) {
            throw StateError(
              'The branch confirmation could not be checked. Please refresh.',
            );
          }
          final projects = first['projects'] as List;
          if (branch['is_active'] == true ||
              time != null ||
              projects.isNotEmpty ||
              total > 0) {
            statuses.add(
              InventoryExpiryBranch(
                name: name,
                active: branch['is_active'] == true,
                projectCount: projects.length,
                entryCount: total,
                confirmedAt: time,
                revision: (first['revision'] as num).toInt(),
              ),
            );
          }
          if (time != null) {
            final entries = <BranchExpiryEntry>[];
            final seen = <String>{};
            var page = first;
            while (true) {
              current();
              if (page['revision'] != first['revision'] ||
                  page['total'] != total ||
                  page['month'] != first['month'] ||
                  page['confirmed_at'] != first['confirmed_at']) {
                throw StateError(
                  'Confirmed results changed. Please refresh before exporting.',
                );
              }
              final rows = page['rows'] as List;
              for (final row in rows) {
                final entry = BranchExpiryEntry(
                  Map<String, dynamic>.from(row as Map),
                );
                if (!seen.add(entry.id) ||
                    !entry.quantity.isFinite ||
                    entry.quantity <= 0) {
                  throw StateError(
                    'Invalid or duplicate confirmed entries. Please refresh.',
                  );
                }
                entries.add(entry);
              }
              if (entries.length == total) break;
              if (rows.isEmpty || entries.length > total) {
                throw StateError(
                  'Some confirmed entries are missing. Please refresh before exporting.',
                );
              }
              page = await reader.page(
                name,
                month,
                entries.length,
                StockManagementLoadConfig.batchSize,
              );
            }
            confirmed.add((name, time, entries));
          }
          checked++;
          onProgress?.call(
            InventoryExpiryProgress(
              checked,
              roster.length,
              'Checking branches… $checked / ${roster.length}',
            ),
          );
        } catch (error) {
          failure ??= error;
        }
      }
    }

    // A failed branch is never reported as Not started. Wait for both workers
    // before failing, rather than showing/exporting a partial directory.
    await Future.wait([worker(), worker()]);
    current();
    if (failure != null) throw failure!;
    onProgress?.call(
      const InventoryExpiryProgress(
        0,
        0,
        'Preparing confirmed product quantities…',
      ),
    );
    final products = await reader.products({
      for (final (_, _, entries) in confirmed)
        for (final e in entries) e.itemCode,
    });
    current();
    await reader.checkInventoryAccess();
    current();
    final rows = <InventoryExpiryRow>[
      for (final (branch, time, entries) in confirmed)
        for (final summary in _reportSummaries(entries, products))
          InventoryExpiryRow(
            branch: branch,
            confirmedAt: time,
            summary: summary,
          ),
    ];
    statuses.sort((a, b) => a.name.compareTo(b.name));
    rows.sort((a, b) {
      final branch = a.branch.compareTo(b.branch);
      if (branch != 0) return branch;
      final product = a.first.itemName.compareTo(b.first.itemName);
      return product != 0 ? product : a.first.expiry.compareTo(b.first.expiry);
    });
    return InventoryExpiryReport(month: month, branches: statuses, rows: rows);
  }
}
