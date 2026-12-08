import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/entities/branch_near_expiry.dart';
import '../../core/config/branch_near_expiry_edit_config.dart';
import '../../core/config/stock_management_load_config.dart';

abstract interface class BranchNearExpiryRepository {
  Future<BranchExpirySnapshot> load(String branch, {DateTime? month});
  Future<void> mutate(
    String branch,
    int revision,
    String action,
    Map<String, dynamic> payload,
  );
  Future<List<BranchExpiryProduct>> catalog({
    void Function(BranchExpiryCatalogProgress)? onProgress,
  });
}

class SupabaseBranchNearExpiryRepository implements BranchNearExpiryRepository {
  final SupabaseClient client;
  SupabaseBranchNearExpiryRepository(
    this.client, {
    String pendingPrefix = 'near_expiry_pending_v1',
  }) : _pendingPrefix = pendingPrefix;
  final String _pendingPrefix;
  static const batchSize = StockManagementLoadConfig.batchSize;
  List<BranchExpiryProduct>? _catalog;
  String? _catalogToken;
  Future<List<BranchExpiryProduct>>? _catalogLoad;
  BranchExpiryCatalogProgress _catalogProgress =
      const BranchExpiryCatalogProgress();
  final _catalogListeners = <void Function(BranchExpiryCatalogProgress)>{};
  void _reportCatalog(BranchExpiryCatalogProgress progress) {
    _catalogProgress = progress;
    for (final listener in List.of(_catalogListeners)) {
      listener(progress);
    }
  }

  bool _saveRecoveryReady = false;
  bool hasPendingSave = false;
  int recoveredSaveEpoch = 0;
  String _pendingKey(String branch, String user) =>
      '$_pendingPrefix:$user:${Uri.encodeComponent(branch)}';
  List<String> _pendingKeys(SharedPreferences prefs, String scope) =>
      prefs
          .getKeys()
          .where((key) => key == scope || key.startsWith('$scope:'))
          .toList()
        ..sort();

  static const pendingSaveMessage =
      'The last save is still being checked. Use Check last save before making another change.';

  Future<void> _clearPending(
    SharedPreferences prefs,
    String key,
    String scope,
  ) async {
    try {
      if (!await prefs.remove(key)) {
        hasPendingSave = true;
        return;
      }
    } catch (_) {
      // The receipt already established the server result. Retain recovery
      // if local cleanup fails instead of presenting a committed save as failed.
      hasPendingSave = true;
      return;
    }
    hasPendingSave = _pendingKeys(prefs, scope).isNotEmpty;
  }

  Future<void> recoverPendingSave(String branch) async {
    final user = client.auth.currentUser?.id;
    if (user == null) throw StateError('Sign in to check the last save.');
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final scope = _pendingKey(branch, user);
    final keys = _pendingKeys(prefs, scope);
    if (keys.isEmpty) {
      hasPendingSave = false;
      return;
    }
    for (final key in keys) {
      final stored = prefs.getString(key)!;
      final operation = Map<String, dynamic>.from(jsonDecode(stored) as Map);
      final request = Map<String, dynamic>.from(operation['payload'] as Map);
      if (client.auth.currentUser?.id != user) {
        throw StateError(pendingSaveMessage);
      }
      final status = await _call(branch, 'operation_status', {
        'month': request['month'],
        'operation_id': request['operation_id'],
      });
      if (client.auth.currentUser?.id != user) {
        throw StateError(pendingSaveMessage);
      }
      if (status['committed'] != true) {
        try {
          await _call(branch, operation['action'] as String, request);
        } on PostgrestException catch (error) {
          if (error.code == 'PT409' ||
              error.code == '55000' ||
              error.code == '42501' ||
              error.code == 'P0001') {
            await _clearPending(prefs, key, scope);
          }
          rethrow;
        }
      }
      await _clearPending(prefs, key, scope);
      recoveredSaveEpoch++;
    }
  }

  Future<Map<String, dynamic>> _call(
    String branch,
    String action,
    Map<String, dynamic> payload,
  ) async {
    final value = await client
        .rpc(
          'branch_near_expiry_workspace',
          params: {
            'p_branch': branch,
            'p_action': action,
            'p_payload': payload,
          },
        )
        .timeout(const Duration(seconds: 45));
    return Map<String, dynamic>.from(value as Map);
  }

  @override
  Future<BranchExpirySnapshot> load(String branch, {DateTime? month}) async {
    final selected = month == null ? null : DateTime(month.year, month.month);
    try {
      final snapshot = await _loadWorkspace(branch, month: selected);
      final user = client.auth.currentUser?.id;
      hasPendingSave = false;
      if (_saveRecoveryReady && user != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        hasPendingSave = _pendingKeys(
          prefs,
          _pendingKey(branch, user),
        ).isNotEmpty;
      }
      return snapshot;
    } on PostgrestException catch (e) {
      // Counting uses the scanner's existing tables and RLS. Atomic monthly
      // review/merge/confirmation still requires the separate review RPC.
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      return _sourcePreview(branch, month: selected);
    }
  }

  Future<BranchExpirySnapshot> _loadWorkspace(
    String branch, {
    DateTime? month,
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final entries = <BranchExpiryEntry>[];
      final ids = <String>{};
      Map<String, dynamic>? first;
      var changed = false;
      for (var offset = 0; ; offset += batchSize) {
        final page = await _call(branch, 'load', {
          'offset': offset,
          'limit': batchSize,
          if (first != null)
            'month': first['month']
          else if (month != null)
            'month': month.toIso8601String().substring(0, 10),
        });
        final returnedMonth = DateTime.tryParse('${page['month']}');
        if (month != null &&
            (returnedMonth?.year != month.year ||
                returnedMonth?.month != month.month)) {
          throw StateError(
            'The server returned a different review month. Refresh.',
          );
        }
        first ??= page;
        if (page['revision'] != first['revision'] ||
            page['total'] != first['total'] ||
            page['month'] != first['month']) {
          changed = true;
          break;
        }
        final rows = List<Map<String, dynamic>>.from(page['rows'] as List);
        for (final row in rows) {
          final e = BranchExpiryEntry(row);
          if (!ids.add(e.id)) {
            throw StateError(
              'Duplicate entries in the server response. Refresh.',
            );
          }
          entries.add(e);
        }
        if (entries.length == first['total']) break;
        if (rows.length != batchSize ||
            entries.length > (first['total'] as num)) {
          throw StateError(
            'Incomplete Near Expiry data. Refresh before reviewing.',
          );
        }
      }
      if (!changed) {
        _saveRecoveryReady = first['save_recovery_ready'] == true;
        return BranchExpirySnapshot(first, List.unmodifiable(entries));
      }
    }
    throw StateError(
      'Counts are changing on another device. Refresh after scanning finishes.',
    );
  }

  Future<List<Map<String, dynamic>>> _sourceRows(
    String table, {
    String? branch,
    List<String>? sessions,
  }) async {
    final rows = <Map<String, dynamic>>[];
    final seen = <String>{};
    int? total;
    for (var offset = 0; ;) {
      var query = client.from(table).select();
      if (branch != null) {
        query = query
            .eq('branch_name', branch)
            .eq('source_kind', 'near_expiry')
            .neq('status', 'archived');
      }
      if (sessions != null) {
        query = query
            .inFilter('session_id', sessions)
            .isFilter('deleted_at', null);
      }
      final page = await query
          .order('id')
          .range(offset, offset + batchSize - 1)
          .count(CountOption.exact)
          .timeout(const Duration(seconds: 45));
      total ??= page.count;
      if (page.count != total) {
        throw StateError('Source counts changed. Refresh the preview.');
      }
      for (final row in page.data) {
        if (!seen.add('${row['id']}')) {
          throw StateError('Source counts changed. Refresh the preview.');
        }
        rows.add(row);
      }
      if (rows.length == total) return rows;
      if (page.data.isEmpty || rows.length > total) {
        throw StateError('Incomplete source preview. Refresh.');
      }
      // Data API installations may cap a requested 5,000-row page at 1,000.
      offset += page.data.length;
    }
  }

  Future<BranchExpirySnapshot> _sourcePreview(
    String branch, {
    DateTime? month,
  }) async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 4));
    month ??= DateTime(now.year, now.month);
    final selectedMonth = month;
    final projects = (await _sourceRows('stock_take_sessions', branch: branch))
        .where((p) {
          final timestamp = DateTime.parse(
            '${p['source_created_at'] ?? p['created_at']}',
          ).toUtc().add(const Duration(hours: 4));
          return timestamp.year == selectedMonth.year &&
              timestamp.month == selectedMonth.month;
        })
        .toList();
    final byId = {for (final p in projects) '${p['id']}': p};
    final ids = byId.keys.toList();
    final entries = <BranchExpiryEntry>[];
    final entryIds = <String>{};
    // These are filter-parameter chunks, not bulk result page sizes.
    for (var start = 0; start < ids.length; start += 200) {
      final rows = await _sourceRows(
        'stock_take_near_expiry_items',
        sessions: ids.sublist(start, (start + 200).clamp(0, ids.length)),
      );
      for (final row in rows) {
        if (!entryIds.add('${row['id']}')) {
          throw StateError('Source counts changed. Refresh the preview.');
        }
        final date = DateTime.parse('${row['expiry_date']}');
        entries.add(
          BranchExpiryEntry({
            ...row,
            'project_name': byId['${row['session_id']}']!['name'],
            'duplicate_key': jsonEncode([
              row['item_code'],
              '${row['unit_type']}'.trim().toLowerCase(),
              date.year,
              date.month,
            ]),
          }),
        );
      }
    }
    final counts = <String, int>{};
    for (final e in entries) {
      counts.update(e.duplicateKey, (n) => n + 1, ifAbsent: () => 1);
    }
    return BranchExpirySnapshot({
      'backend_ready': false,
      'source_token': _sourceToken(projects, entries),
      'month': selectedMonth.toIso8601String(),
      'revision': 0,
      'total': entries.length,
      'unresolved_duplicates': counts.values.where((n) => n > 1).length,
      'projects': projects,
      'reviewed_keys': <String>[],
    }, List.unmodifiable(entries));
  }

  @override
  Future<void> mutate(
    String branch,
    int revision,
    String action,
    Map<String, dynamic> payload,
  ) async {
    _validateMutationMonth(payload, action);
    if (_saveRecoveryReady) {
      final user = client.auth.currentUser?.id;
      if (user == null) throw StateError('Sign in before saving.');
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final scope = _pendingKey(branch, user);
      if (_pendingKeys(prefs, scope).isNotEmpty) {
        throw StateError(pendingSaveMessage);
      }
      final operationId = const Uuid().v4();
      final key = '$scope:$operationId';
      final request = {
        ...payload,
        'revision': revision,
        'operation_id': operationId,
      };
      if (!await prefs.setString(
        key,
        jsonEncode({'action': action, 'payload': request}),
      )) {
        throw StateError(
          'Could not prepare this save. Check browser storage and try again.',
        );
      }
      hasPendingSave = true;
      if (client.auth.currentUser?.id != user) {
        throw StateError(pendingSaveMessage);
      }
      try {
        await _call(branch, action, request);
      } on PostgrestException catch (error) {
        if (error.code == 'PT409' ||
            error.code == '55000' ||
            error.code == '42501' ||
            error.code == 'P0001' ||
            error.code?.startsWith('22') == true ||
            error.code?.startsWith('23') == true) {
          await _clearPending(prefs, key, scope);
          rethrow;
        }
        throw StateError(pendingSaveMessage);
      } catch (_) {
        try {
          final status = await _call(branch, 'operation_status', {
            'month': request['month'],
            'operation_id': request['operation_id'],
          });
          if (status['committed'] == true) {
            await _clearPending(prefs, key, scope);
            return;
          }
        } catch (_) {
          /* Keep the frozen request available for recovery. */
        }
        throw StateError(pendingSaveMessage);
      }
      await _clearPending(prefs, key, scope);
      return;
    }
    try {
      await _call(branch, action, {...payload, 'revision': revision});
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      await _countInSource(branch, action, payload);
    }
  }

  DateTime _validateMutationMonth(Map<String, dynamic> payload, String action) {
    final now = DateTime.now().toUtc().add(const Duration(hours: 4));
    final current = DateTime(now.year, now.month);
    final value = payload['month'];
    if (value == null) return current;
    final parsed = DateTime.tryParse('$value');
    if (parsed == null ||
        parsed.day != 1 ||
        parsed.hour != 0 ||
        parsed.minute != 0) {
      throw StateError('Select a valid review month.');
    }
    final month = DateTime(parsed.year, parsed.month);
    if (month.isAfter(current)) {
      throw StateError('Future months cannot be edited.');
    }
    if (month != current &&
        (action == 'create_project' ||
            action == 'confirm' ||
            !BranchNearExpiryEditConfig.allowHistoricalEditing)) {
      throw StateError('This action is only available for the current month.');
    }
    return month;
  }

  String _sourceToken(
    List<Map<String, dynamic>> projects,
    List<BranchExpiryEntry> entries,
  ) {
    final projectRows =
        projects
            .map(
              (p) => [
                p['id'],
                p['name'],
                p['status'],
                p['updated_at'],
                p['created_at'],
                p['source_created_at'],
              ],
            )
            .toList()
          ..sort((a, b) => '${a.first}'.compareTo('${b.first}'));
    final itemRows =
        entries
            .map(
              (e) => [
                e.id,
                e.sessionId,
                e.itemCode,
                e.unit,
                e.quantity,
                e.data['expiry_date'],
                e.data['updated_at'],
                e.data['deleted_at'],
              ],
            )
            .toList()
          ..sort((a, b) => '${a.first}'.compareTo('${b.first}'));
    return sha256
        .convert(utf8.encode(jsonEncode([projectRows, itemRows])))
        .toString();
  }

  Future<void> _replaceSourceRow(
    BranchExpiryEntry row,
    Map<String, dynamic> changes,
  ) async {
    final version = row.data['updated_at'];
    if (version == null) {
      throw StateError('This entry has no version. Refresh before editing.');
    }
    final saved = await client
        .from('stock_take_near_expiry_items')
        .update(changes)
        .eq('id', row.id)
        .eq('session_id', row.sessionId)
        .eq('updated_at', version)
        .eq('quantity', row.quantity)
        .eq('expiry_date', row.data['expiry_date'])
        .isFilter('deleted_at', null)
        .select('id');
    if (saved.length != 1) {
      throw StateError(
        'This entry changed on another device. Refresh before saving.',
      );
    }
  }

  Future<void> _countInSource(
    String branch,
    String action,
    Map<String, dynamic> payload,
  ) async {
    if (!const ['create_project', 'add', 'update', 'delete'].contains(action)) {
      throw StateError(
        'Bulk delete, duplicate removal, merge and confirmation need the monthly workspace activation. Single-entry counting and editing are available.',
      );
    }
    final month = _validateMutationMonth(payload, action);
    final current = await _sourcePreview(branch, month: month);
    if (payload['source_token'] == null ||
        payload['source_token'] != current.sourceToken) {
      throw StateError(
        'The count changed on another device. Refresh and try again.',
      );
    }
    final requestedMonth = payload['month'];
    if (requestedMonth != null &&
        '$requestedMonth' != current.month.toIso8601String().substring(0, 10)) {
      throw StateError('The month changed. Refresh before counting.');
    }
    if (action == 'create_project') {
      final name = '${payload['name'] ?? ''}'.trim();
      final uid = client.auth.currentUser?.id;
      if (name.isEmpty || uid == null) {
        throw StateError('Sign in and enter a project name.');
      }
      await client.from('stock_take_sessions').insert({
        'id': const Uuid().v4(),
        'name': name,
        'branch_name': branch,
        'source_branch_name': branch,
        'source_kind': 'near_expiry',
        'status': 'draft',
        'created_by': uid,
      });
      return;
    }
    if (action == 'delete' || action == 'update') {
      final row = current.entries
          .where((e) => e.id == payload['id'])
          .firstOrNull;
      if (row == null) {
        throw StateError('This entry is no longer available. Refresh.');
      }
      if ((payload.containsKey('expected_updated_at') &&
              DateTime.tryParse('${payload['expected_updated_at']}') !=
                  DateTime.tryParse('${row.data['updated_at']}')) ||
          (payload.containsKey('expected_quantity') &&
              num.tryParse('${payload['expected_quantity']}') !=
                  row.quantity) ||
          (payload.containsKey('expected_expiry_date') &&
              '${payload['expected_expiry_date']}'.substring(0, 10) !=
                  '${row.data['expiry_date']}'.substring(0, 10))) {
        throw StateError(
          'This entry changed on another device. Refresh before saving.',
        );
      }
      if (action == 'delete') {
        await _replaceSourceRow(row, {
          'deleted_at': DateTime.now().toUtc().toIso8601String(),
        });
      } else {
        final qty = _positiveQuantity(payload['quantity']);
        final expiry = payload['expiry_date'] == row.data['expiry_date']
            ? row.data['expiry_date']
            : _expiryDate(payload['expiry_date']);
        await _replaceSourceRow(row, {'quantity': qty, 'expiry_date': expiry});
      }
      return;
    }
    final session = '${payload['session_id']}';
    if (!current.projects.any(
      (p) =>
          p['id'] == session &&
          const ['draft', 'imported'].contains(p['status']),
    )) {
      throw StateError('Choose an open Near Expiry project for this month.');
    }
    final products = await catalog();
    final product = products
        .where((p) => p.code == payload['item_code'])
        .firstOrNull;
    final unit = '${payload['unit_type'] ?? ''}'.trim();
    if (product == null ||
        !product.units.any((u) => u.toLowerCase() == unit.toLowerCase())) {
      throw StateError(
        'Product or unit changed. Refresh products before counting.',
      );
    }
    final qty = _positiveQuantity(payload['quantity']);
    final expiry = _expiryDate(payload['expiry_date']);
    final existing = current.entries
        .where(
          (e) =>
              e.sessionId == session &&
              e.itemCode == product.code &&
              e.unit.trim().toLowerCase() == unit.toLowerCase() &&
              e.data['expiry_date'].toString().substring(0, 7) ==
                  expiry.substring(0, 7),
        )
        .firstOrNull;
    if (existing != null) {
      if (payload['require_new_unit'] == true) {
        throw StateError(
          'This unit already has a count. Refresh before editing.',
        );
      }
      await _replaceSourceRow(existing, {'quantity': existing.quantity + qty});
    } else {
      await client.from('stock_take_near_expiry_items').insert({
        'id': const Uuid().v4(),
        'session_id': session,
        'item_code': product.code,
        'item_name': product.name,
        'barcode': payload['barcode'],
        'unit_type': product.units.firstWhere(
          (u) => u.toLowerCase() == unit.toLowerCase(),
        ),
        'quantity': qty,
        'expiry_date': expiry,
      });
    }
  }

  num _positiveQuantity(Object? value) {
    final qty = num.tryParse('$value');
    if (qty == null || !qty.isFinite || qty <= 0) {
      throw StateError('Enter a quantity greater than zero.');
    }
    return qty;
  }

  String _expiryDate(Object? value) {
    final date = DateTime.tryParse('$value');
    if (date == null) throw StateError('Select an expiry month.');
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-01';
  }

  @override
  Future<List<BranchExpiryProduct>> catalog({
    void Function(BranchExpiryCatalogProgress)? onProgress,
  }) {
    if (onProgress != null) {
      _catalogListeners.add(onProgress);
      onProgress(
        _catalogLoad == null
            ? const BranchExpiryCatalogProgress()
            : _catalogProgress,
      );
    }
    return _catalogLoad ??= _loadCatalog().whenComplete(() {
      _catalogLoad = null;
      _catalogListeners.clear();
    });
  }

  Future<({String revision, int? total})> _catalogInfo() async {
    try {
      final raw = await client
          .rpc('branch_near_expiry_catalog_info')
          .timeout(const Duration(seconds: 45));
      final info = Map<String, dynamic>.from(raw as Map);
      final total = info['total'];
      if (info['revision'] is! String ||
          total is! num ||
          total < 0 ||
          total != total.toInt()) {
        throw StateError('Invalid APG catalogue total. Please refresh.');
      }
      return (revision: info['revision'] as String, total: total.toInt());
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202' && error.code != '42883') rethrow;
      // Older installations can still load, but never fabricate a percentage.
      return (
        revision: (await client.rpc('stock_take_catalog_revision')) as String,
        total: null,
      );
    }
  }

  Future<List<BranchExpiryProduct>> _loadCatalog() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      _reportCatalog(const BranchExpiryCatalogProgress());
      final before = await _catalogInfo();
      if (_catalog != null &&
          _catalogToken == before.revision &&
          (before.total == null || _catalog!.length == before.total)) {
        _reportCatalog(
          BranchExpiryCatalogProgress(
            loaded: _catalog!.length,
            total: _catalog!.length,
            verified: true,
          ),
        );
        return _catalog!;
      }
      _reportCatalog(BranchExpiryCatalogProgress(total: before.total));
      final products = <BranchExpiryProduct>[];
      final seen = <String>{};
      for (
        var offset = 0;
        before.total == null || offset < before.total!;
        offset += batchSize
      ) {
        final raw = await client
            .rpc(
              'stock_take_catalog_batch',
              params: {'p_offset': offset, 'p_limit': batchSize},
            )
            .timeout(const Duration(seconds: 45));
        final rows = List<Map<String, dynamic>>.from(raw as List);
        if (rows.length > batchSize) {
          throw StateError('Invalid APG catalogue batch.');
        }
        for (final row in rows) {
          final p = BranchExpiryProduct(row);
          if (p.code.isEmpty ||
              !seen.add(p.code) ||
              '${row['status']}'.trim().toLowerCase() != 'active' ||
              '${row['is_block']}'.trim().toLowerCase() != 'unchecked') {
            throw StateError('Invalid APG catalogue. Refresh products.');
          }
          products.add(p);
        }
        _reportCatalog(
          BranchExpiryCatalogProgress(
            loaded: products.length,
            total: before.total,
          ),
        );
        if (rows.length < batchSize) break;
      }
      _reportCatalog(
        BranchExpiryCatalogProgress(
          loaded: products.length,
          total: before.total,
          checking: true,
        ),
      );
      final after = await _catalogInfo();
      if (before.revision == after.revision && before.total == after.total) {
        if (before.total != null && products.length != before.total) {
          throw StateError(
            'Incomplete APG catalogue. Please retry the download.',
          );
        }
        _catalog = products;
        _catalogToken = before.revision;
        _reportCatalog(
          BranchExpiryCatalogProgress(
            loaded: products.length,
            total: products.length,
            verified: true,
          ),
        );
        return products;
      }
    }
    throw StateError('The APG catalogue changed. Refresh products again.');
  }
}
