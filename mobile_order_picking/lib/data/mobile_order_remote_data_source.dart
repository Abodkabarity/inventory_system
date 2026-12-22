import 'dart:convert';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain/picking_live.dart';
import 'package:uuid/uuid.dart';
import '../domain/batch_pick.dart';
import '../core/store_branch_identity_registry.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/date_utils_uae.dart';
import '../domain/entities.dart';
import '../domain/transfer_export.dart';

class MobileOrderRemoteDataSource {
  Future<List<TransferExportRow>> fetchTransferExport({
    required String branch,
    required DateTime date,
    required PickCategory category,
  }) async {
    final data = await client
        .rpc(
          'mobile_pick_transfer_export',
          params: {
            'p_branch': branch,
            'p_date': ymd(date),
            'p_category': category.label,
          },
        )
        .timeout(const Duration(seconds: 20));
    if (data['branch'] != branch ||
        data['movement_date'] != ymd(date) ||
        data['category'] != category.label) {
      throw const FormatException(
        'Export does not match this branch and section.',
      );
    }
    return (data['rows'] as List)
        .map(
          (r) =>
              TransferExportRow.fromJson(Map<String, dynamic>.from(r as Map)),
        )
        .toList();
  }

  Future<void> reconcileBatch({
    required String lineId,
    required int revision,
    required String transferReference,
    required String ledgerHash,
  }) async {
    await client.rpc(
      'mobile_pick_reconcile',
      params: {
        'p_line_id': lineId,
        'p_revision': revision,
        'p_transfer_reference': transferReference,
        'p_ledger_hash': ledgerHash,
      },
    );
  }

  final SupabaseClient client;
  String? _roleAccount;
  String _accountRole = '';
  bool get verificationOnly =>
      _roleAccount == currentSession?.user.id &&
      _accountRole == 'store_scanner';

  Future<void> loadCachedAccountAccess() async {
    final account = currentSession?.user.id;
    _roleAccount = account;
    _accountRole = account == null
        ? ''
        : (await SharedPreferences.getInstance()).getString(
                'mobile-account-role-v1:$account',
              ) ??
              '';
  }

  MobileOrderRemoteDataSource(this.client);

  Session? get currentSession => client.auth.currentSession;

  Future<void> signIn({required String email, required String password}) async {
    try {
      await client.auth.signInWithPassword(email: email, password: password);
      await ensureAllowedUser();
    } on AuthException catch (e) {
      throw Exception(_friendlyAuthMessage(e.message));
    } catch (e) {
      await client.auth.signOut();
      rethrow;
    }
  }

  Future<void> signOut() => client.auth.signOut();

  Future<void> ensureAllowedUser() async {
    final uid = client.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) {
      throw Exception('Login failed. Please check your email and password.');
    }

    final data = await client.rpc('get_my_app_profile');

    if (data == null) {
      throw Exception(
        'This account is not registered in app_users. Please ask admin to add mobile access.',
      );
    }

    final role = (data['role'] ?? '').toString().trim().toLowerCase();
    final isActive = data['is_active'] == true;

    if (!isActive) {
      throw Exception('This account is inactive. Please contact admin.');
    }

    if (role != 'inventory' && role != 'store' && role != 'store_scanner') {
      throw Exception('This account does not have Store Picking access.');
    }
    _roleAccount = uid;
    _accountRole = role;
    if (!await (await SharedPreferences.getInstance()).setString(
      'mobile-account-role-v1:$uid',
      role,
    )) {
      throw StateError('Could not save account access. Please retry.');
    }
  }

  String _friendlyAuthMessage(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('invalid login credentials')) {
      return 'Invalid email or password.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Email is not confirmed yet.';
    }
    return message;
  }

  CategoryLease? get activeLease => _lease;
  Future<CategoryLease> resumeCategory() async {
    final l = _lease!;
    final result = await client
        .rpc(
          'mobile_pick_category',
          params: {
            'p_action': 'resume',
            'p_branch': l.branch,
            'p_date': ymd(l.date),
            'p_category': l.category.label,
            'p_picker': l.pickerName,
            'p_client_id': await _clientId(),
            'p_claim_id': l.id,
          },
        )
        .timeout(const Duration(seconds: 15));
    final resumed = CategoryLease.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
    if (resumed.id != l.id) {
      throw StateError(
        'Section ownership changed. Ask Store to review this device.',
      );
    }
    if (_lease?.id == l.id) _lease = resumed;
    return resumed;
  }

  void clearLocalLease() => _lease = null;
  Future<Map<String, dynamic>> pauseCategory(String request, bool keep) async {
    final l = _lease!;
    return Map<String, dynamic>.from(
      await client
              .rpc(
                'mobile_pick_pause',
                params: {
                  'p_branch': l.branch,
                  'p_date': ymd(l.date),
                  'p_category': l.category.label,
                  'p_picker': l.pickerName,
                  'p_client_id': await _clientId(),
                  'p_claim_id': l.id,
                  'p_request_id': request,
                  'p_keep_workspace': keep,
                },
              )
              .timeout(const Duration(seconds: 15))
          as Map,
    );
  }

  void restoreOfflineLease(Map<String, dynamic> value) {
    _lease = CategoryLease.fromJson(value);
  }

  Future<Map<String, dynamic>> offlineCall(
    String action, {
    String? request,
    List<dynamic> rows = const [],
  }) async {
    final l = _lease;
    if (l == null) throw StateError('Reopen the offline workspace.');
    return Map<String, dynamic>.from(
      await client
              .rpc(
                'mobile_pick_offline',
                params: {
                  'p_action': action,
                  'p_branch': l.branch,
                  'p_date': ymd(l.date),
                  'p_category': l.category.label,
                  'p_picker': l.pickerName,
                  'p_client_id': await _clientId(),
                  'p_claim_id': l.id,
                  'p_request_id': request,
                  'p_rows': rows,
                },
              )
              .timeout(const Duration(seconds: 65))
          as Map,
    );
  }

  CategoryLease? _lease;
  Future<String>? _deviceId;
  RealtimeChannel? _liveChannel;
  bool _channelReady = false;
  Map<String, dynamic>? _presence;

  Future<String> _clientId() => _deviceId ??= () async {
    final prefs = await SharedPreferences.getInstance();
    const key = 'mobile_picking_device_id_v1';
    final saved = prefs.getString(key);
    if (saved != null) return saved;
    final id = const Uuid().v4();
    await prefs.setString(key, id);
    return id;
  }();

  Future<CategoryLease> acquireCategory({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async {
    final result = await client
        .rpc(
          'mobile_pick_category',
          params: {
            'p_action': 'acquire',
            'p_branch': branch,
            'p_date': ymd(date),
            'p_category': category.label,
            'p_picker': pickerName.trim(),
            'p_client_id': await _clientId(),
          },
        )
        .timeout(const Duration(seconds: 15));
    return _lease = CategoryLease.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
  }

  Future<CategoryLease> renewCategory() async {
    final lease = _lease;
    if (lease == null) throw Exception('Reopen the section to continue.');
    final result = await client
        .rpc(
          'mobile_pick_category',
          params: {
            'p_action': 'heartbeat',
            'p_branch': lease.branch,
            'p_date': ymd(lease.date),
            'p_category': lease.category.label,
            'p_picker': lease.pickerName,
            'p_client_id': await _clientId(),
            'p_claim_id': lease.id,
          },
        )
        .timeout(const Duration(seconds: 15));
    final renewed = CategoryLease.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
    if (_lease?.id == lease.id) _lease = renewed;
    return renewed;
  }

  Future<void> releaseCategory() async {
    final lease = _lease;
    _lease =
        null; // Fence local writes immediately, including a late camera result.
    if (lease == null) return;
    await client
        .rpc(
          'mobile_pick_category',
          params: {
            'p_action': 'release',
            'p_branch': lease.branch,
            'p_date': ymd(lease.date),
            'p_category': lease.category.label,
            'p_picker': lease.pickerName,
            'p_client_id': await _clientId(),
            'p_claim_id': lease.id,
          },
        )
        .timeout(const Duration(seconds: 15));
  }

  Future<Map<String, dynamic>> _proof(
    String branch,
    DateTime date,
    PickCategory category,
    String picker,
  ) async {
    final lease = _lease;
    if (lease == null ||
        lease.branch != branch ||
        ymd(lease.date) != ymd(date) ||
        lease.category != category ||
        lease.pickerName != picker.trim()) {
      throw Exception(
        'This section is no longer open on this device. Reopen it.',
      );
    }
    return {'p_client_id': await _clientId(), 'p_claim_id': lease.id};
  }

  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) async {
    final result = await client
        .rpc('mobile_pick_directory', params: {'p_date': ymd(date)})
        .timeout(const Duration(seconds: 20));
    final rows = List<Map<String, dynamic>>.from(result as List);
    StoreBranchIdentityRegistry.groups.value = Map.unmodifiable({
      ...StoreBranchIdentityRegistry.groups.value,
      for (final row in rows)
        '${row['name']}'.trim().toUpperCase(): '${row['branch_group'] ?? ''}',
    });
    return rows
        .map(
          (row) => BranchOption(
            '${row['name']}',
            completionStatus: (row['completion_status'] ?? 'pending')
                .toString(),
            categories: (row['categories'] as List? ?? [])
                .map(
                  (r) => CategoryWorkStatus.fromJson(
                    Map<String, dynamic>.from(r as Map),
                  ),
                )
                .toList(),
          ),
        )
        .toList();
  }

  Stream<PickingLiveUpdate> watchBranches(DateTime date) {
    late StreamController<PickingLiveUpdate> controller;
    RealtimeChannel? channel;
    Timer? retry;
    bool stopped = false;
    int failures = 0;
    late Future<void> Function() connect;
    void scheduleRetry() {
      if (stopped || retry != null) return;
      const delays = [5, 15, 30, 60];
      final delay = delays[failures.clamp(0, delays.length - 1)];
      failures++;
      retry = Timer(Duration(seconds: delay), () {
        retry = null;
        if (!stopped) unawaited(connect());
      });
    }

    void send(PickingLiveUpdate event) {
      if (!controller.isClosed) controller.add(event);
    }

    connect = () async {
      if (stopped) return;
      final previous = channel;
      if (_liveChannel == previous) _liveChannel = null;
      if (previous != null) await client.removeChannel(previous);
      try {
        final token = client.auth.currentSession?.accessToken;
        if (token != null) await client.realtime.setAuth(token);
        if (stopped) return;
        final ch = client.channel(
          'mobile-pick-live:${ymd(date)}',
          opts: RealtimeChannelConfig(private: true, key: const Uuid().v4()),
        );
        channel = ch;
        _liveChannel = ch;
        _channelReady = false;
        ch
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'mobile_pick_reservation_updates',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'movement_date',
                value: ymd(date),
              ),
              callback: (_) => send(const PickingLiveUpdate(refresh: true)),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'order_submissions',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'run_date',
                value: ymd(date),
              ),
              callback: (_) => send(const PickingLiveUpdate(refresh: true)),
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'mobile_pick_category_status',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'movement_date',
                value: ymd(date),
              ),
              callback: (_) => send(const PickingLiveUpdate(refresh: true)),
            )
            .onPresenceSync((_) {
              final viewers = <String, Set<String>>{};
              for (final state in ch.presenceState()) {
                for (final presence in state.presences) {
                  final payload = presence.payload;
                  final branch = (payload['branch'] ?? '').toString();
                  final picker = (payload['picker'] ?? '').toString();
                  if (payload['date'] == ymd(date) &&
                      branch.isNotEmpty &&
                      picker.isNotEmpty) {
                    viewers.putIfAbsent(branch, () => {}).add(picker);
                  }
                }
              }
              send(
                PickingLiveUpdate(
                  viewers: {
                    for (final e in viewers.entries)
                      e.key: e.value.toList()..sort(),
                  },
                ),
              );
            })
            .subscribe((status, error) {
              if (_liveChannel != ch) return;
              _channelReady = status == RealtimeSubscribeStatus.subscribed;
              send(
                PickingLiveUpdate(
                  connected: _channelReady,
                  refresh: _channelReady,
                ),
              );
              if (_channelReady) {
                failures = 0;
                retry?.cancel();
                retry = null;
              } else {
                scheduleRetry();
              }
              if (_channelReady && _presence != null) {
                unawaited(
                  ch.track(_presence!).then((_) {}).catchError((Object _) {}),
                );
              }
            });
      } catch (_) {
        send(const PickingLiveUpdate(connected: false));
        scheduleRetry();
      }
    };
    controller = StreamController<PickingLiveUpdate>(
      onListen: () => unawaited(connect()),
      onCancel: () async {
        stopped = true;
        retry?.cancel();
        if (_liveChannel == channel) {
          _liveChannel = null;
          _channelReady = false;
        }
        if (channel != null) await client.removeChannel(channel!);
      },
    );
    return controller.stream;
  }

  Future<void> setBranchPresence(
    String? branch,
    DateTime date,
    String pickerName,
  ) async {
    _presence = branch == null
        ? null
        : {'branch': branch, 'date': ymd(date), 'picker': pickerName.trim()};
    final channel = _liveChannel;
    if (channel == null || !_channelReady) return;
    if (_presence == null) {
      await channel.untrack();
    } else {
      await channel.track(_presence!);
    }
  }

  Future<List<MobileOrderItem>> fetchBranchOrder({
    required String branch,
    required DateTime date,
  }) async {
    final dateText = ymd(date);
    final movements = <Map<String, dynamic>>[];
    const pageSize = 1000;
    var from = 0;

    while (true) {
      final movementRows = await client
          .from('product_movement_history')
          .select(
            'id,branch,movement_date,item_code,item_name,movement_type,qty,source_id,created_at,store_item_classifications',
          )
          .eq('branch', branch)
          .eq('movement_date', dateText)
          .order('item_code', ascending: true)
          .range(from, from + pageSize - 1);

      final page = List<Map<String, dynamic>>.from(movementRows);
      movements.addAll(
        page.where((row) => _isDailyOrder(row['movement_type'])),
      );
      if (page.length < pageSize) break;
      from += pageSize;
    }

    if (movements.isEmpty) return [];

    final detailByCode = await _fetchDailyOrderDetails(
      branch: branch,
      dateText: dateText,
      itemCodes: movements
          .map((e) => (e['item_code'] ?? '').toString())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList(),
    );
    final validBarcodesByCode = await _fetchItemReportBarcodes(
      movements
          .map((e) => (e['item_code'] ?? '').toString())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList(),
    );

    final grouped = <String, MobileOrderItem>{};
    for (final row in movements) {
      final itemCode = (row['item_code'] ?? '').toString();
      if (itemCode.isEmpty) continue;
      final details = detailByCode[itemCode] ?? const <String, dynamic>{};
      final qty = _num(row['qty']);
      if (qty <= 0) continue;

      final old = grouped[itemCode];
      if (old == null) {
        grouped[itemCode] = MobileOrderItem(
          movementId: (row['id'] ?? '').toString(),
          branch: (row['branch'] ?? branch).toString(),
          movementDate:
              DateTime.tryParse((row['movement_date'] ?? '').toString()) ??
              date,
          itemCode: itemCode,
          itemName: _firstText([details['item_name'], row['item_name']]),
          barcode: _barcode(details['barcode']),
          validBarcodes: validBarcodesByCode[itemCode] ?? const [],
          supplier: (details['supplier'] ?? '').toString(),
          category: (details['category'] ?? '').toString(),
          classification: _firstText([
            details['store_item_classifications'],
            row['store_item_classifications'],
          ]),
          expectedQty: qty,
          sourceId: (row['source_id'] ?? '').toString(),
        );
      } else {
        grouped[itemCode] = MobileOrderItem(
          movementId: old.movementId,
          branch: old.branch,
          movementDate: old.movementDate,
          itemCode: old.itemCode,
          itemName: old.itemName,
          barcode: old.barcode,
          validBarcodes: old.validBarcodes,
          supplier: old.supplier,
          category: old.category,
          classification: old.classification,
          expectedQty: old.expectedQty + qty,
          sourceId: old.sourceId,
        );
      }
    }

    final items = grouped.values.toList();
    items.sort(_printSort);
    return items;
  }

  Future<Map<String, Map<String, dynamic>>> _fetchDailyOrderDetails({
    required String branch,
    required String dateText,
    required List<String> itemCodes,
  }) async {
    final out = <String, Map<String, dynamic>>{};
    const size = 200;
    for (var i = 0; i < itemCodes.length; i += size) {
      final batch = itemCodes.skip(i).take(size).toList();
      final rows = await client
          .from('daily_order')
          .select(
            'item_code,item_name,barcode,supplier,store_item_classifications,category',
          )
          .eq('branch', branch)
          .eq('run_date', dateText)
          .inFilter('item_code', batch);
      for (final row in List<Map<String, dynamic>>.from(rows)) {
        final code = (row['item_code'] ?? '').toString();
        if (code.isNotEmpty) out[code] = row;
      }
    }
    return out;
  }

  Future<Map<String, List<String>>> _fetchItemReportBarcodes(
    List<String> itemCodes,
  ) async {
    final out = <String, List<String>>{};
    const size = 200;
    for (var i = 0; i < itemCodes.length; i += size) {
      final batch = itemCodes.skip(i).take(size).toList();
      final rows = await client
          .from('item_report')
          .select('item_code,all_barcode')
          .inFilter('item_code', batch);

      for (final row in List<Map<String, dynamic>>.from(rows)) {
        final code = (row['item_code'] ?? '').toString().trim();
        if (code.isEmpty) continue;
        final barcodes = _barcodeList(row['all_barcode']);
        if (barcodes.isNotEmpty) out[code] = barcodes;
      }
    }
    return out;
  }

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
    final result = await client
        .rpc(
          missingBatches == null
              ? 'mobile_pick_batch_claimed'
              : 'mobile_pick_batch_reported',
          params: {
            ...await _proof(branch, date, category, pickerName),
            if (missingBatches != null)
              'p_missing_batches': [
                for (final batch in missingBatches)
                  {'batch_no': batch.batchNo, 'qty': batch.qty},
              ],
            'p_action': action,
            'p_branch': branch,
            'p_date': ymd(date),
            'p_category': category.label,
            'p_picker': pickerName.trim(),
            'p_item': itemCode,
            'p_qty': qty,
            'p_revision': revision,
            'p_barcode': barcode,
            'p_returned': returned,
            'p_request_id': action == 'view' ? null : const Uuid().v4(),
          },
        )
        .timeout(const Duration(seconds: 20));
    return BatchWorkspace.fromJson(Map<String, dynamic>.from(result as Map));
  }

  Future<Map<String, BatchPick>> loadBatchPicks({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async {
    final result = await client
        .rpc(
          'mobile_pick_batch_claimed',
          params: {
            ...await _proof(branch, date, category, pickerName),
            'p_action': 'restore',
            'p_branch': branch,
            'p_date': ymd(date),
            'p_category': category.label,
            'p_picker': pickerName.trim(),
          },
        )
        .timeout(const Duration(seconds: 20));
    final rows = (result['lines'] as List).map(
      (row) => BatchPick.fromJson(Map<String, dynamic>.from(row as Map)),
    );
    return {for (final line in rows) line.itemCode: line};
  }

  Future<void> submitPickedItems({
    required String branch,
    required DateTime date,
    required String pickerName,
    required PickCategory category,
    required List<MobileOrderItem> items,
    required Map<String, PickedItem> picked,
  }) async {
    final lines = await loadBatchPicks(
      branch: branch,
      date: date,
      category: category,
      pickerName: pickerName,
    );
    final validCodes = items.map((e) => e.itemCode).toSet();
    final confirmed = lines.values.where(
      (e) => e.status == 'confirmed' && validCodes.contains(e.itemCode),
    );
    if (confirmed.isEmpty && !lines.values.any((e) => e.uploaded)) {
      throw Exception(
        'Complete an item or mark it not found before uploading.',
      );
    }
    // Each item is atomic and resumable. A lost response is recovered by restore;
    // previously uploaded items are not inserted again on a later attempt.
    for (final line in confirmed) {
      await batchAction(
        action: 'submit',
        branch: branch,
        date: date,
        category: category,
        pickerName: pickerName,
        itemCode: line.itemCode,
        revision: line.revision,
      );
    }
  }

  int _printSort(MobileOrderItem a, MobileOrderItem b) {
    int compare(String x, String y) {
      return x.trim().toLowerCase().compareTo(y.trim().toLowerCase());
    }

    if (a.pickCategory == PickCategory.general &&
        b.pickCategory == PickCategory.general) {
      final byCategory = compare(a.category, b.category);
      if (byCategory != 0) return byCategory;
      final bySupplier = compare(a.supplier, b.supplier);
      if (bySupplier != 0) return bySupplier;
      return compare(a.itemName, b.itemName);
    }

    final byClassification = compare(a.classification, b.classification);
    if (byClassification != 0) return byClassification;
    final bySupplier = compare(a.supplier, b.supplier);
    if (bySupplier != 0) return bySupplier;
    return compare(a.itemName, b.itemName);
  }

  num _num(dynamic value) {
    if (value is num) return value;
    return num.tryParse((value ?? '0').toString()) ?? 0;
  }

  bool _isDailyOrder(dynamic value) {
    return (value ?? '').toString().trim().toLowerCase() == 'daily_order';
  }

  String _firstText(List<dynamic> values) {
    for (final value in values) {
      final text = (value ?? '').toString().trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  String _barcode(dynamic value) {
    final text = (value ?? '').toString().trim();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  List<String> _barcodeList(dynamic value) {
    if (value == null) return const [];
    var rawItems = value is List ? value : <dynamic>[value];
    if (value is String) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is List) rawItems = decoded;
      } catch (_) {
        rawItems = [value];
      }
    }
    final seen = <String>{};
    final out = <String>[];
    for (final raw in rawItems) {
      final barcode = _barcode(raw);
      if (barcode.isEmpty || seen.contains(barcode)) continue;
      seen.add(barcode);
      out.add(barcode);
    }
    return out;
  }
}
