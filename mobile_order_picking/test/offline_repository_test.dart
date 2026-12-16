import 'package:flutter_test/flutter_test.dart';
import 'dart:io';
import 'dart:convert';
import 'package:mobile_order_picking/data/offline_workspace.dart';
import 'package:mobile_order_picking/domain/preparation_recovery.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/data/mobile_order_remote_data_source.dart';
import 'package:mobile_order_picking/data/mobile_order_local_data_source.dart';
import 'package:mobile_order_picking/data/mobile_order_repository_impl.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'pick_completion_test.dart' show product;

class OfflineRemote extends MobileOrderRemoteDataSource {
  OfflineRemote()
    : super(SupabaseClient('https://example.supabase.co', 'test-key'));
  bool online = true, loseReply = false;
  bool denied = false, losePauseReply = false;
  bool loseOpenReply = false;
  int opens = 0;
  int pauses = 0, pauseCommits = 0;
  final pauseReceipts = <String, Map<String, dynamic>>{};
  @override
  Future<CategoryLease> resumeCategory() async {
    if (!online) throw const SocketException('Offline');
    if (denied) {
      throw const PostgrestException(
        message: 'Old claim fenced',
        code: 'PT409',
      );
    }
    return activeLease!;
  }

  @override
  Future<Map<String, dynamic>> pauseCategory(String request, bool keep) async {
    pauses++;
    if (!online) throw const SocketException('Offline');
    if (pauseReceipts.containsKey(request)) return pauseReceipts[request]!;
    pauseCommits++;
    final result = {'released': !keep};
    pauseReceipts[request] = result;
    if (losePauseReply) throw const SocketException('Lost reply');
    return result;
  }

  int calls = 0, commits = 0;
  final receipts = <String, Map<String, dynamic>>{};
  final rows = [
    for (var i = 1; i <= 5; i++)
      {
        'id': 'L$i',
        'item_code': 'P$i',
        'revision': 2,
        'status': 'reserved',
        'qty': 10,
        'expected_qty': 10,
        'allocations': [
          {'batch_no': '001', 'qty': 10},
        ],
      },
  ];
  @override
  Session? get currentSession => Session(
    accessToken: 'test',
    tokenType: 'bearer',
    user: User(
      id: 'test-user',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '2026-12-07',
    ),
  );
  @override
  Future<CategoryLease> acquireCategory({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async {
    if (!online) throw const SocketException('Offline');
    if (denied) {
      throw const PostgrestException(
        message: 'Device handed over',
        code: 'PT409',
      );
    }
    restoreOfflineLease({
      'claim_id': 'claim',
      'branch': branch,
      'date': date.toIso8601String(),
      'category': category.label,
      'picker_name': pickerName,
      'lease_until': date.add(const Duration(days: 1)).toIso8601String(),
    });
    return activeLease!;
  }

  @override
  Future<Map<String, dynamic>> offlineCall(
    String action, {
    String? request,
    List<dynamic> rows = const [],
  }) async {
    calls++;
    if (!online) throw const SocketException('Connection lost');
    final budgets = {
      for (final row in this.rows)
        row['item_code']: {
          'qty': 10,
          'allocations': [
            {'batch_no': '001', 'qty': 10},
          ],
        },
    };
    Map<String, dynamic> snapshot(bool completed) =>
        jsonDecode(
              jsonEncode({
                'lines': this.rows,
                'budgets': budgets,
                'completed': completed,
              }),
            )
            as Map<String, dynamic>;
    if (action == 'prepare') return snapshot(false);
    if (receipts.containsKey(request)) return receipts[request]!;
    if (action == 'edit_prepare') {
      opens++;
      final result = snapshot(false);
      receipts[request!] = result;
      if (loseOpenReply) throw const SocketException('Open reply lost');
      return result;
    }
    commits++;
    for (final r in rows) {
      final saved = this.rows.firstWhere(
        (s) => s['item_code'] == r['item_code'],
      );
      saved.addAll({
        'status': r['qty'] == 0 ? 'reconciled' : 'submitted',
        'not_found': r['outcome'] == 'not_found',
        'barcode_unreadable': r['outcome'] == 'barcode_unreadable',
        'qty': r['qty'],
        'revision': (saved['revision'] as int) + 1,
      });
    }
    final result = snapshot(
      this.rows.every(
        (r) => r['status'] == 'submitted' || r['status'] == 'reconciled',
      ),
    );
    receipts[request!] = result;
    if (loseReply) throw Exception('Reply lost');
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<MobileOrderRepositoryImpl> setup(OfflineRemote remote) async {
    SharedPreferences.setMockInitialValues({});
    final repo = MobileOrderRepositoryImpl(
      remote,
      MobileOrderLocalDataSource(),
      currentWorkDate: () => product('P1').movementDate,
    );
    await repo.acquireCategory(
      branch: 'TEST',
      date: product('P1').movementDate,
      category: PickCategory.medicine,
      pickerName: 'Picker',
    );
    await repo.prepareOffline([for (var i = 1; i <= 5; i++) product('P$i')]);
    return repo;
  }

  Future<void> prepareAll(MobileOrderRepositoryImpl repo) async {
    for (var i = 1; i <= 5; i++) {
      final p = product('P$i');
      await repo.batchAction(
        action: 'confirm_pick',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: p.itemCode,
        qty: 5,
        barcode: p.barcode,
      );
    }
    await repo.submitPickedItems(
      branch: 'TEST',
      date: product('P1').movementDate,
      pickerName: 'Picker',
      category: PickCategory.medicine,
      items: [for (var i = 1; i <= 5; i++) product('P$i')],
      picked: {},
    );
  }

  for (final unreadableQty in <num?>[null, 5]) {
    test(
      'unreadable Qty $unreadableQty persists offline through restart and exact upload replay',
      () async {
        final remote = OfflineRemote();
        addTearDown(remote.client.dispose);
        final repo = await setup(remote);
        final productOne = product('P1');
        final before = remote.calls;
        remote.online = false;
        final saved = await repo.batchAction(
          action: 'barcode_unreadable',
          branch: 'TEST',
          date: productOne.movementDate,
          category: PickCategory.medicine,
          pickerName: 'Picker',
          itemCode: 'P1',
          qty: unreadableQty,
          barcode: '',
        );
        expect(saved.line!.qty, unreadableQty ?? 0);
        expect(saved.line!.barcodeUnreadable, true);
        expect(
          saved.line!.allocations.fold<num>(0, (sum, b) => sum + b.qty),
          unreadableQty ?? 0,
        );
        expect(remote.calls, before);
        final restarted = MobileOrderRepositoryImpl(
          remote,
          MobileOrderLocalDataSource(),
          currentWorkDate: () => productOne.movementDate,
        );
        expect(await restarted.resumeOffline(), isNotNull);
        final restored = await restarted.loadBatchPicks(
          branch: 'TEST',
          date: productOne.movementDate,
          category: PickCategory.medicine,
          pickerName: 'Picker',
        );
        expect(restored['P1']!.qty, unreadableQty ?? 0);
        expect(restored['P1']!.barcodeUnreadable, true);
        remote.online = true;
        remote.loseReply = true;
        Future<void> upload() => restarted.submitPickedItems(
          branch: 'TEST',
          date: productOne.movementDate,
          pickerName: 'Picker',
          category: PickCategory.medicine,
          items: [productOne],
          picked: {},
        );
        await expectLater(upload(), throwsException);
        expect(remote.commits, 1);
        remote.loseReply = false;
        await upload();
        expect(remote.commits, 1);
        expect(remote.rows.first['qty'], unreadableQty ?? 0);
        expect(remote.rows.first['barcode_unreadable'], true);
      },
    );
  }

  test(
    'uploaded Qty can decrease, survive offline restart and replay one update upload',
    () async {
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final repo = await setup(remote);
      await prepareAll(repo);
      final p = product('P1');
      final original = await repo.batchAction(
        action: 'scan_reserve',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: p.itemCode,
        barcode: p.barcode,
      );
      expect(original.line!.qty, 5);
      expect(remote.opens, 0);
      final edited = await repo.batchAction(
        action: 'amend_pick',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: p.itemCode,
        qty: 3,
        barcode: p.barcode,
      );
      expect(edited.line!.pendingUpdate, true);
      expect(edited.line!.qty, 3);
      expect(remote.opens, 1);
      expect(repo.offlineLimit(p.itemCode), 10);
      remote.online = false;
      final restarted = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      expect(await restarted.resumeOffline(), isNotNull);
      remote.online = true;
      remote.loseReply = true;
      Future<void> upload() => restarted.submitPickedItems(
        branch: 'TEST',
        date: p.movementDate,
        pickerName: 'Picker',
        category: PickCategory.medicine,
        items: [p],
        picked: {},
      );
      await expectLater(upload(), throwsException);
      expect(remote.commits, 2);
      remote.loseReply = false;
      await upload();
      expect(remote.commits, 2);
      final lines = await restarted.loadBatchPicks(
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
      );
      expect(lines['P1']!.qty, 3);
      expect(lines['P1']!.uploaded, true);
    },
  );
  test(
    'zero update survives restart, uploads Not found exactly once, and can be rescanned later',
    () async {
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final repo = await setup(remote);
      await prepareAll(repo);
      final p = product('P1');
      final zero = await repo.batchAction(
        action: 'not_found',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: p.itemCode,
      );
      expect(zero.line!.qty, 0);
      expect(zero.line!.notFound, true);
      expect(zero.line!.pendingUpdate, true);
      remote.online = false;
      final restarted = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      await restarted.resumeOffline();
      remote.online = true;
      remote.loseReply = true;
      Future<void> upload() => restarted.submitPickedItems(
        branch: 'TEST',
        date: p.movementDate,
        pickerName: 'Picker',
        category: PickCategory.medicine,
        items: [p],
        picked: {},
      );
      await expectLater(upload(), throwsException);
      remote.loseReply = false;
      await upload();
      expect(remote.commits, 2);
      final saved = await restarted.loadBatchPicks(
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
      );
      expect(saved['P1']!.qty, 0);
      expect(saved['P1']!.notFound, true);
      expect(saved['P1']!.uploaded, true);
      final scanned = await restarted.batchAction(
        action: 'scan_reserve',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: p.itemCode,
        barcode: p.barcode,
      );
      expect(scanned.line!.status, 'reserved');
      expect(scanned.line!.qty, 10);
      expect(scanned.line!.notFound, false);
    },
  );
  test(
    'uncertain reopen persists before sending and recovers on app restart',
    () async {
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final repo = await setup(remote);
      await prepareAll(repo);
      final p = product('P1');
      remote.loseOpenReply = true;
      await expectLater(
        repo.batchAction(
          action: 'amend_pick',
          branch: 'TEST',
          date: p.movementDate,
          category: PickCategory.medicine,
          pickerName: 'Picker',
          itemCode: p.itemCode,
          qty: 3,
          barcode: p.barcode,
        ),
        throwsStateError,
      );
      expect(remote.opens, 1);
      final restarted = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      expect(await restarted.resumeOffline(), isNotNull);
      expect(remote.opens, 1);
      final lines = await restarted.loadBatchPicks(
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
      );
      expect(lines['P1']!.qty, 5);
      await restarted.batchAction(
        action: 'amend_pick',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: p.itemCode,
        qty: 3,
        barcode: p.barcode,
      );
      expect(remote.opens, 1);
    },
  );

  test(
    'empty exit closes cache and clears local lease, retaining batch data',
    () async {
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final repo = await setup(remote);
      final key = repo.offlineKey(
        'TEST',
        product('P1').movementDate,
        PickCategory.medicine,
      );
      await repo.releaseCategory();
      expect(remote.activeLease, isNull);
      expect(repo.offlineReady, false);
      final saved = (await OfflineWorkspace.load(key))!;
      expect(saved.data['closed'], true);
      expect(saved.lines.length, 5);
      expect(await repo.resumeOffline(), isNull);
    },
  );
  test(
    'lost empty exit reply replays exact receipt before reopening',
    () async {
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final repo = await setup(remote);
      remote.losePauseReply = true;
      await expectLater(
        repo.releaseCategory(),
        throwsA(isA<SocketException>()),
      );
      final restarted = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      expect(await restarted.resumeOffline(), isNull);
      expect(remote.pauseCommits, 1);
      expect(remote.pauses, 2);
    },
  );
  test(
    'offline worked exit keeps counts and allows same-device offline resume',
    () async {
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final repo = await setup(remote);
      final p = product('P1');
      await repo.batchAction(
        action: 'confirm_pick',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: 'P1',
        qty: 5,
        barcode: p.barcode,
      );
      remote.online = false;
      await expectLater(
        repo.releaseCategory(),
        throwsA(isA<SocketException>()),
      );
      final restarted = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      final data = await restarted.resumeOffline();
      expect(data!['closed'], isNull);
      await restarted.batchAction(
        action: 'amend_pick',
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
        itemCode: 'P1',
        qty: 6,
        barcode: p.barcode,
      );
      final lines = await restarted.loadBatchPicks(
        branch: 'TEST',
        date: p.movementDate,
        category: PickCategory.medicine,
        pickerName: 'Picker',
      );
      expect(lines['P1']!.qty, 6);
      expect(remote.commits, 0);
    },
  );
  test(
    'cached owner is fenced immediately after online Store handoff',
    () async {
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final repo = await setup(remote);
      remote.denied = true;
      await expectLater(
        repo.acquireCategory(
          branch: 'TEST',
          date: product('P1').movementDate,
          category: PickCategory.medicine,
          pickerName: 'Picker',
        ),
        throwsA(isA<PreparationArchived>()),
      );
      final key = repo.offlineKey(
        'TEST',
        product('P1').movementDate,
        PickCategory.medicine,
      );
      expect((await OfflineWorkspace.load(key))!.data['blocked'], true);
      expect(repo.offlineReady, false);
      expect((await repo.reviewArchives()).length, 1);
    },
  );
  test(
    'five actual repository products save offline, restart, recover uncertain upload and close completed workspace',
    () async {
      SharedPreferences.setMockInitialValues({});
      final remote = OfflineRemote();
      addTearDown(remote.client.dispose);
      final items = [for (var i = 1; i <= 5; i++) product('P$i')];
      final date = items.first.movementDate;
      var repo = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      await repo.acquireCategory(
        branch: 'TEST',
        date: date,
        category: PickCategory.medicine,
        pickerName: 'Picker',
      );
      await repo.prepareOffline(items);
      remote.online = false;
      for (final item in items) {
        await repo.batchAction(
          action: 'scan_reserve',
          branch: 'TEST',
          date: date,
          category: PickCategory.medicine,
          pickerName: 'Picker',
          itemCode: item.itemCode,
          barcode: item.barcode,
        );
        await repo.batchAction(
          action: 'confirm_pick',
          branch: 'TEST',
          date: date,
          category: PickCategory.medicine,
          pickerName: 'Picker',
          itemCode: item.itemCode,
          barcode: item.barcode,
          qty: 5,
        );
      }
      expect(remote.calls, 1);
      repo = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      expect(await repo.resumeOffline(), isNotNull);
      Future<void> upload() => repo.submitPickedItems(
        branch: 'TEST',
        date: date,
        pickerName: 'Picker',
        category: PickCategory.medicine,
        items: items,
        picked: {},
      );
      await expectLater(upload(), throwsException);
      await expectLater(
        repo.batchAction(
          action: 'amend_pick',
          branch: 'TEST',
          date: date,
          category: PickCategory.medicine,
          pickerName: 'Picker',
          itemCode: 'P1',
          barcode: items.first.barcode,
          qty: 6,
        ),
        throwsStateError,
      );
      remote.online = true;
      remote.loseReply = true;
      await expectLater(upload(), throwsException);
      expect(remote.commits, 1);
      remote.loseReply = false;
      await upload();
      expect(remote.commits, 1);
      final lines = await repo.loadBatchPicks(
        branch: 'TEST',
        date: date,
        category: PickCategory.medicine,
        pickerName: 'Picker',
      );
      expect(lines.values.every((l) => l.uploaded), true);
      final reopened = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => product('P1').movementDate,
      );
      expect(await reopened.resumeOffline(), isNull);
    },
  );
}
