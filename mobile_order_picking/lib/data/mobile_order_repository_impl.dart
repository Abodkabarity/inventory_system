import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';
import 'dart:io';
import 'package:http/http.dart' show ClientException;
import '../domain/offline_picking.dart';
import '../domain/preparation_recovery.dart';
import 'dart:convert';
import '../core/date_utils_uae.dart';
import 'offline_workspace.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/entities.dart';
import '../domain/picking_live.dart';
import '../domain/batch_pick.dart';
import '../domain/mobile_order_repository.dart';
import '../domain/transfer_export.dart';
import '../domain/verification_account_access.dart';
import 'mobile_order_local_data_source.dart';
import 'mobile_order_remote_data_source.dart';

class MobileOrderRepositoryImpl
    implements
        MobileOrderRepository,
        OfflinePicking,
        PreparationRecovery,
        VerificationAccountAccess {
  @override
  bool get verificationOnly => remote.verificationOnly;
  @override
  Future<void> loadCachedAccountAccess() => remote.loadCachedAccountAccess();
  String? _recoveryNotice;
  @override
  String? takeRecoveryNotice() {
    final value = _recoveryNotice;
    _recoveryNotice = null;
    return value;
  }

  @override
  Future<List<Map<String, dynamic>>> reviewArchives() async {
    final account = currentSession?.user.id;
    if (account == null) return [];
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where(
      (key) => key.startsWith('offline_pick_archive_v1:$account:'),
    );
    final rows = [
      for (final key in keys)
        Map<String, dynamic>.from(jsonDecode(prefs.getString(key)!) as Map),
    ];
    rows.sort((a, b) => '${b['archived_at']}'.compareTo('${a['archived_at']}'));
    return rows;
  }

  Future<void> _archiveDisconnected(OfflineWorkspace w) async {
    final account = currentSession?.user.id;
    if (account == null || !w.key.startsWith('offline_pick_v1:$account:')) {
      throw StateError(
        'Sign in with the original account to save this review archive.',
      );
    }
    await w.archiveForReview(account);
    // Do not detach a newer workspace if an older asynchronous call finishes.
    if (_offline == w ||
        (_offline?.key == w.key &&
            (_offline?.data['lease'] as Map?)?['claim_id'] ==
                (w.data['lease'] as Map)['claim_id'])) {
      _offline = null;
      _items = [];
    }
    if (remote.activeLease?.id == (w.data['lease'] as Map)['claim_id']) {
      remote.clearLocalLease();
    }
    _recoveryNotice = PreparationArchived.message;
  }

  Future<Never> _archiveAndNotify(OfflineWorkspace w) async {
    await _archiveDisconnected(w);
    throw const PreparationArchived();
  }

  @override
  Future<List<TransferExportRow>> fetchTransferExport({
    required String branch,
    required DateTime date,
    required PickCategory category,
  }) => remote.fetchTransferExport(
    branch: branch,
    date: date,
    category: category,
  );
  @override
  Future<void> reconcileBatch({
    required String lineId,
    required int revision,
    required String transferReference,
    required String ledgerHash,
  }) => remote.reconcileBatch(
    lineId: lineId,
    revision: revision,
    transferReference: transferReference,
    ledgerHash: ledgerHash,
  );
  final MobileOrderRemoteDataSource remote;
  final MobileOrderLocalDataSource local;

  final DateTime Function() currentWorkDate;
  MobileOrderRepositoryImpl(
    this.remote,
    this.local, {
    DateTime Function()? currentWorkDate,
  }) : currentWorkDate = currentWorkDate ?? operationalDateUae;

  bool _current(DateTime date) => ymd(date) == ymd(currentWorkDate());
  void _requireCurrent(DateTime date) {
    if (!_current(date)) {
      throw StateError(
        'This work cycle has ended. Open the current work cycle.',
      );
    }
  }

  Future<void> _detachExpired(OfflineWorkspace workspace) async {
    final prefs = await SharedPreferences.getInstance();
    final active = 'offline_active:${currentSession?.user.id}';
    if (prefs.getString(active) == workspace.key &&
        !await prefs.remove(active)) {
      throw StateError('Could not close the previous work cycle. Retry.');
    }
    // Keep the original frozen evidence privately; never resume or replay it in
    // a later cycle, and never release server allocations as a startup side effect.
    _offline = null;
    _items = [];
    remote.clearLocalLease();
  }

  OfflineWorkspace? _offline;
  bool _transportFailure(Object e) =>
      e is SocketException || e is TimeoutException || e is ClientException;
  void _checkOfflineAccount() {
    if (_offline != null) {
      _requireCurrent(
        DateTime.parse((_offline!.data['lease'] as Map)['date'] as String),
      );
    }
    if (_offline != null &&
        !_offline!.key.startsWith(
          'offline_pick_v1:${currentSession?.user.id}:',
        )) {
      throw StateError(
        'Sign in with the original account to continue this downloaded workspace.',
      );
    }
  }

  List<MobileOrderItem> _items = [];
  @override
  Future<Map<String, dynamic>?> resumeOffline() async {
    try {
      return await _resumeOffline();
    } on PreparationArchived {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _resumeOffline() async {
    final p = await SharedPreferences.getInstance();
    final key = p.getString('offline_active:${currentSession?.user.id}');
    if (key == null) return null;
    final w = await OfflineWorkspace.load(key);
    if (w != null &&
        !_current(DateTime.parse((w.data['lease'] as Map)['date'] as String))) {
      await _detachExpired(w);
      return null;
    }
    if (w == null ||
        (w.data['completed'] == true && w.data['edit_open_pending'] == null) ||
        w.data['closed'] == true) {
      return null;
    }
    if (w.data['blocked'] == true || w.data['archived_to'] != null) {
      await _archiveDisconnected(w);
      return null;
    }
    _offline = w;
    remote.restoreOfflineLease(
      Map<String, dynamic>.from(w.data['lease'] as Map),
    );
    _items = List<Map<String, dynamic>>.from(
      w.data['items'] as List,
    ).map(MobileOrderItem.fromJson).toList();
    if (w.data['edit_open_pending'] != null && w.data['blocked'] != true) {
      await _reopenUpdates(
        ((w.data['edit_open_pending'] as Map)['rows'] as List)
                .first['item_code']
            as String,
      );
    }
    if (w.data['blocked'] != true) {
      if (w.data['leave_pending'] != null) {
        try {
          await _pauseOffline(w);
        } catch (e) {
          if (!_transportFailure(e) ||
              (w.data['leave_pending'] as Map)['keep'] != true) {
            rethrow;
          }
        }
        if (w.data['closed'] == true) {
          _offline = null;
          remote.clearLocalLease();
          return null;
        }
      }
      final l = remote.activeLease!;
      try {
        await acquireCategory(
          branch: l.branch,
          date: l.date,
          category: l.category,
          pickerName: l.pickerName,
        );
        await _offline?.refreshBudgets(() => remote.offlineCall('prepare'));
      } on PostgrestException catch (e) {
        if (!{'PT409', '42501'}.contains(e.code)) rethrow;
        await _archiveDisconnected(w);
        return null;
      } on PreparationArchived {
        return null;
      } catch (e) {
        if (!_transportFailure(e)) rethrow;
      }
      // A confirmed empty exit is no longer an active downloaded section.
      if (_offline == null || _offline!.data['closed'] == true) return null;
      return _offline!.data;
    }
    return w.data;
  }

  @override
  bool get offlineReady => _offline != null;
  @override
  num? offlineLimit(String itemCode) => _offline?.budget(itemCode).qty;
  @override
  List<BatchAllocation> offlineBatchPlan(String itemCode) =>
      _offline?.budget(itemCode).allocations ?? const [];
  String offlineKey(String branch, DateTime date, PickCategory category) =>
      'offline_pick_v1:${currentSession?.user.id}:$branch:${date.toIso8601String().substring(0, 10)}:${category.label}';
  @override
  Future<void> prepareOffline(List<MobileOrderItem> items) async {
    _requireCurrent(remote.activeLease!.date);
    _items = items;
    if (_offline != null) {
      _checkOfflineAccount();
      return;
    }
    final l = remote.activeLease!;
    _requireCurrent(l.date);
    final result = await remote.offlineCall('prepare');
    _requireCurrent(l.date);
    final lines = List<Map<String, dynamic>>.from(result['lines'] as List);
    for (final item in items.where((i) => i.pickCategory == l.category)) {
      final matching = lines.where((row) => row['item_code'] == item.itemCode);
      if (matching.length != 1 ||
          matching.single['expected_qty'] != item.expectedQty) {
        throw StateError('The order changed. Reload it before downloading.');
      }
    }
    final lease = {
      'claim_id': l.id,
      'branch': l.branch,
      'date': l.date.toIso8601String(),
      'category': l.category.label,
      'picker_name': l.pickerName,
      'lease_until': l.expiresAt.toIso8601String(),
    };
    final w = OfflineWorkspace(offlineKey(l.branch, l.date, l.category), {});
    await w.persist({
      'lease': lease,
      'lines': lines,
      'base': {for (final row in lines) row['item_code']: row},
      'batch_unit': result['batch_unit'],
      'budgets': result['budgets'],
      'dirty': {},
      'completed': result['completed'] == true,
      'items': [for (final i in items) i.toJson()],
    });
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
      'offline_active:${currentSession?.user.id}',
      w.key,
    )) {
      throw StateError('Could not persist offline workspace.');
    }
    _offline = w;
  }

  @override
  Stream<PickingLiveUpdate> watchBranches(DateTime date) =>
      remote.watchBranches(date);
  @override
  Future<void> setBranchPresence(
    String? branch,
    DateTime date,
    String pickerName,
  ) => remote.setBranchPresence(branch, date, pickerName);
  @override
  Future<CategoryLease> acquireCategory({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async {
    _requireCurrent(date);
    final cached = await OfflineWorkspace.load(
      offlineKey(branch, date, category),
    );
    if (cached != null &&
        cached.data['completed'] != true &&
        cached.data['closed'] != true) {
      if (cached.data['blocked'] == true ||
          cached.data['archived_to'] != null) {
        await _archiveDisconnected(cached);
        return remote.acquireCategory(
          branch: branch,
          date: date,
          category: category,
          pickerName: pickerName,
        );
      }
      final lease = Map<String, dynamic>.from(cached.data['lease'] as Map);
      if (lease['picker_name'] != pickerName.trim()) {
        throw StateError('Resume using the original preparer name.');
      }
      _offline = cached;
      remote.restoreOfflineLease(lease);
      if (cached.data['leave_pending'] != null) {
        try {
          await _pauseOffline(cached);
        } catch (e) {
          if (!_transportFailure(e) ||
              (cached.data['leave_pending'] as Map)['keep'] != true) {
            rethrow;
          }
        }
        if (cached.data['closed'] == true) {
          _offline = null;
          return remote.acquireCategory(
            branch: branch,
            date: date,
            category: category,
            pickerName: pickerName,
          );
        }
      }
      // A cached download is not proof that Store has not handed it to another device.
      // Only transport failures allow offline resume; server denials always fence it.
      try {
        final lease = await remote.resumeCategory();
        return lease;
      } on PostgrestException catch (e) {
        if ({'PT409', '42501'}.contains(e.code)) {
          return _archiveAndNotify(cached);
        }
        rethrow;
      } on SocketException {
        return remote.activeLease!;
      } on TimeoutException {
        return remote.activeLease!;
      } on ClientException {
        return remote.activeLease!;
      }
    }
    _offline = null;
    return remote.acquireCategory(
      branch: branch,
      date: date,
      category: category,
      pickerName: pickerName,
    );
  }

  @override
  Future<CategoryLease> renewCategory() async {
    _requireCurrent(remote.activeLease!.date);
    if (_offline?.data['completed'] == true) return remote.activeLease!;
    try {
      return await remote.renewCategory();
    } on PostgrestException catch (e) {
      if (_offline != null && {'PT409', '42501'}.contains(e.code)) {
        return _archiveAndNotify(_offline!);
      }
      rethrow;
    }
  }

  @override
  Future<void> releaseCategory() async {
    if (_offline != null) {
      final w = _offline!;
      if (!_current(
        DateTime.parse((w.data['lease'] as Map)['date'] as String),
      )) {
        await _detachExpired(w);
        return;
      }
      try {
        if (w.data['blocked'] == true || w.data['archived_to'] != null) {
          await _archiveDisconnected(w);
        } else if (w.data['completed'] != true) {
          await _pauseOffline(w);
        }
      } finally {
        _offline = null;
        remote.clearLocalLease();
      }
      return;
    }
    await remote.releaseCategory();
  }

  Future<void> _pauseOffline(OfflineWorkspace w) async {
    final request = await w.freezeExit();
    Map<String, dynamic> result;
    try {
      result = await remote.pauseCategory(
        request['id'] as String,
        request['keep'] as bool,
      );
    } on PostgrestException catch (e) {
      if ({'PT409', '42501'}.contains(e.code)) await _archiveAndNotify(w);
      rethrow;
    }
    if (w.data['archived_to'] != null) throw const PreparationArchived();
    await w.persist({
      ...w.data,
      'leave_pending': null,
      'closed': result['released'] == true,
    });
  }

  @override
  Session? get currentSession => remote.currentSession;

  @override
  Future<void> ensureAllowedUser() => remote.ensureAllowedUser();

  @override
  Future<void> signIn({required String email, required String password}) {
    return remote.signIn(email: email, password: password);
  }

  @override
  Future<void> signOut() async {
    _offline = null;
    _items = [];
    await remote.signOut();
  }

  @override
  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) async {
    return remote.fetchBranchesForDate(date);
  }

  @override
  Future<List<String>> loadPickerNames(DateTime date) {
    return local.loadPickerNames(date);
  }

  @override
  Future<void> savePickerName(DateTime date, String name) {
    return local.savePickerName(date, name);
  }

  @override
  Future<List<MobileOrderItem>> fetchBranchOrder({
    required String branch,
    required DateTime date,
  }) {
    return _remoteThenCache(
      remoteCall: () => remote.fetchBranchOrder(branch: branch, date: date),
      cacheSave: (rows) =>
          local.saveOrder(branch: branch, date: date, items: rows),
      cacheLoad: () => local.loadOrder(branch: branch, date: date),
    );
  }

  @override
  Future<Map<String, PickedItem>> loadPicked({
    required String branch,
    required DateTime date,
    required PickCategory category,
  }) {
    return local.loadPicked(branch: branch, date: date, category: category);
  }

  @override
  Future<void> savePicked({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required Map<String, PickedItem> picked,
  }) {
    return local.savePicked(
      branch: branch,
      date: date,
      category: category,
      picked: picked,
    );
  }

  @override
  Future<void> submitPickedItems({
    required String branch,
    required DateTime date,
    required String pickerName,
    required PickCategory category,
    required List<MobileOrderItem> items,
    required Map<String, PickedItem> picked,
  }) {
    _requireCurrent(date);
    if (_offline != null) return _syncOffline();
    return remote.submitPickedItems(
      branch: branch,
      date: date,
      pickerName: pickerName,
      category: category,
      items: items,
      picked: picked,
    );
  }

  Future<void> _syncOffline() async {
    _checkOfflineAccount();
    _requireCurrent(remote.activeLease!.date);
    final w = _offline!;
    final request = await w.freeze();
    _requireCurrent(DateTime.parse((w.data['lease'] as Map)['date'] as String));
    Map<String, dynamic> result;
    try {
      result = await remote.offlineCall(
        'sync',
        request: request['id'] as String,
        rows: request['rows'] as List,
      );
    } on PostgrestException catch (e) {
      if ({'PT409', '42501'}.contains(e.code)) await _archiveAndNotify(w);
      rethrow;
    }
    if (w.data['archived_to'] != null) throw const PreparationArchived();
    final rows = List<Map<String, dynamic>>.from(result['lines'] as List);
    await w.persist({
      ...w.data,
      'lines': rows,
      'base': {for (final row in rows) row['item_code']: row},
      'batch_unit': result['batch_unit'],
      'budgets': result['budgets'] ?? w.data['budgets'],
      'dirty': {},
      'pending': null,
      'completed': result['completed'] == true,
    });
    if (result['completed'] == true) {
      final p = await SharedPreferences.getInstance();
      final active = 'offline_active:${currentSession?.user.id}';
      if (p.getString(active) == w.key) await p.remove(active);
    }
  }

  Future<T> _remoteThenCache<T>({
    required Future<T> Function() remoteCall,
    required Future<void> Function(T value) cacheSave,
    required Future<T> Function() cacheLoad,
  }) async {
    late T value;
    try {
      value = await remoteCall();
    } on PostgrestException {
      rethrow;
    } catch (_) {
      final cached = await cacheLoad();
      if (!_hasCachedValue(cached)) rethrow;
      return cached;
    }
    try {
      await cacheSave(value);
    } catch (_) {
      /* A disk cache failure must not replace fresh server data. */
    }
    return value;
  }

  bool _hasCachedValue<T>(T cached) {
    if (cached is List) return cached.isNotEmpty;
    if (cached is Map) return cached.isNotEmpty;
    return cached != null;
  }

  @override
  Future<BatchWorkspace> batchAction({
    required String action,
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
    required String itemCode,
    num? qty,
    int revision = 0,
    String? barcode,
    bool returned = false,
    List<BatchAllocation>? missingBatches,
  }) async {
    _requireCurrent(date);
    if (_offline != null) {
      _checkOfflineAccount();
      final item = _items.firstWhere((i) => i.itemCode == itemCode);
      if (_offline!.data['edit_open_pending'] != null) {
        await _reopenUpdates(itemCode);
      }
      if (_offline!.data['completed'] == true &&
          !{'view', 'scan_reserve'}.contains(action)) {
        final old = _offline!.lines[itemCode]!;
        if (action == 'amend_pick' &&
            qty == old.qty &&
            (missingBatches == null ||
                missingBatches.length == old.missingBatches.length &&
                    missingBatches.every(old.missingBatches.contains))) {
          return _offline!.view(old);
        }
        await _reopenUpdates(itemCode);
      }
      _requireCurrent(date);
      return _offline!.act(
        action,
        item,
        qty,
        barcode,
        returned,
        missingBatches: missingBatches,
      );
    }
    return remote.batchAction(
      action: action,
      branch: branch,
      date: date,
      category: category,
      pickerName: pickerName,
      itemCode: itemCode,
      qty: qty,
      revision: revision,
      barcode: barcode,
      returned: returned,
      missingBatches: missingBatches,
    );
  }

  Future<void> _reopenUpdates(String code) async {
    final w = _offline!;
    final workDate = DateTime.parse((w.data['lease'] as Map)['date'] as String);
    _requireCurrent(workDate);
    if (w.data['pending'] != null || w.data['blocked'] == true) {
      throw StateError('Check synchronization status before editing.');
    }
    var pending = w.data['edit_open_pending'] as Map?;
    if (pending == null) {
      pending = {
        'id': const Uuid().v4(),
        'rows': [
          {
            'item_code': code,
            'revision': ((w.data['base'] as Map)[code] as Map)['revision'],
          },
        ],
      };
      await w.persist({...w.data, 'edit_open_pending': pending});
    }
    final prefs = await SharedPreferences.getInstance();
    _requireCurrent(workDate);
    if (!await prefs.setString(
      'offline_active:${currentSession?.user.id}',
      w.key,
    )) {
      throw StateError('Could not save the update workspace on this device.');
    }
    Map<String, dynamic> result;
    try {
      result = await remote.offlineCall(
        'edit_prepare',
        request: pending['id'] as String,
        rows: pending['rows'] as List,
      );
    } catch (e) {
      if (_transportFailure(e)) {
        throw StateError(
          'Connect to the internet once to reopen uploaded items for editing. Your previous Qty is safe.',
        );
      }
      if (e is PostgrestException && e.code == 'PT409') {
        final deniedByOwner =
            e.message.contains('ownership changed') ||
            e.message.contains('item changed') ||
            e.message.contains('Transfer was settled');
        await w.persist({
          ...w.data,
          if (deniedByOwner) 'blocked': true,
          if (!deniedByOwner) 'edit_open_pending': null,
        });
        if (e.message.toLowerCase().contains('ownership changed')) {
          await _archiveAndNotify(w);
        }
      }
      rethrow;
    }
    if (w.data['archived_to'] != null) throw const PreparationArchived();
    _requireCurrent(workDate);
    final rows = List<Map<String, dynamic>>.from(result['lines'] as List);
    await w.persist({
      ...w.data,
      'lines': rows,
      'base': {for (final r in rows) r['item_code']: r},
      'batch_unit': result['batch_unit'],
      'budgets': result['budgets'],
      'edit_open_pending': null,
      'completed': false,
    });
    _requireCurrent(workDate);
    if (!await prefs.setString(
      'offline_active:${currentSession?.user.id}',
      w.key,
    )) {
      throw StateError('Could not save the update workspace on this device.');
    }
  }

  @override
  Future<Map<String, BatchPick>> loadBatchPicks({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async {
    if (_offline != null) {
      _checkOfflineAccount();
      final workspace = _offline!;
      try {
        await workspace.refreshBudgets(() => remote.offlineCall('prepare'));
      } catch (e) {
        if (e is PostgrestException && {'PT409', '42501'}.contains(e.code)) {
          return _archiveAndNotify(workspace);
        }
        if (!_transportFailure(e)) rethrow;
      }
      return workspace.lines;
    }
    return remote.loadBatchPicks(
      branch: branch,
      date: date,
      category: category,
      pickerName: pickerName,
    );
  }
}
