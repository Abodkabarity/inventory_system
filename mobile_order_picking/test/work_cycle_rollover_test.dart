import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/core/date_utils_uae.dart';
import 'package:mobile_order_picking/data/mobile_order_local_data_source.dart';
import 'package:mobile_order_picking/data/mobile_order_repository_impl.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'offline_repository_test.dart' show OfflineRemote;
import 'pick_completion_test.dart' show product;
import 'blind_verification_test.dart' show Gateway;

class CycleRemote extends OfflineRemote {
  int resumes = 0;
  Completer<Map<String, dynamic>>? delayedSync;
  final syncStarted = Completer<void>();
  Completer<List<BranchOption>>? delayedDirectory;
  final directoryDates = <DateTime>[];
  @override
  Future<Map<String, dynamic>> offlineCall(
    String action, {
    String? request,
    List<dynamic> rows = const [],
  }) {
    if (action == 'sync' && delayedSync != null) {
      calls++;
      syncStarted.complete();
      return delayedSync!.future;
    }
    return super.offlineCall(action, request: request, rows: rows);
  }

  @override
  Future<CategoryLease> resumeCategory() {
    resumes++;
    return super.resumeCategory();
  }

  @override
  Future<void> ensureAllowedUser() async {}
  @override
  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) async {
    directoryDates.add(date);
    if (delayedDirectory != null && date == product('P1').movementDate) {
      return delayedDirectory!.future;
    }
    if (!online) throw TimeoutException('Offline');
    return const [BranchOption('NEW CYCLE')];
  }

  @override
  Stream<PickingLiveUpdate> watchBranches(DateTime date) =>
      const Stream.empty();
  @override
  Future<void> setBranchPresence(
    String? branch,
    DateTime date,
    String pickerName,
  ) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final old = product('P1').movementDate;
  final next = old.add(const Duration(days: 1));
  Future<void> download(MobileOrderRepositoryImpl repo) async {
    await repo.acquireCategory(
      branch: 'TEST',
      date: old,
      category: PickCategory.medicine,
      pickerName: 'Picker',
    );
    await repo.prepareOffline([for (var i = 1; i <= 5; i++) product('P$i')]);
    await repo.batchAction(
      action: 'confirm_pick',
      branch: 'TEST',
      date: old,
      category: PickCategory.medicine,
      pickerName: 'Picker',
      itemCode: 'P1',
      qty: 3,
      barcode: product('P1').barcode,
    );
  }

  Future<MobileOrderState> start(MobileOrderBloc bloc) {
    final result = bloc.stream.firstWhere(
      (s) =>
          s.status == MobileOrderStatus.picking ||
          (s.status == MobileOrderStatus.branchSelection &&
              s.busyMessage.isEmpty),
    );
    bloc.add(AppStarted());
    return result.timeout(const Duration(seconds: 5));
  }

  for (final online in [true, false]) {
    test(
      'cold start ignores previous-cycle work, network $online, without replay or stock release',
      () async {
        var cycle = old;
        final remote = CycleRemote();
        addTearDown(remote.client.dispose);
        final first = MobileOrderRepositoryImpl(
          remote,
          MobileOrderLocalDataSource(),
          currentWorkDate: () => cycle,
        );
        await download(first);
        final prefs = await SharedPreferences.getInstance();
        final key = prefs.getString('offline_active:test-user')!;
        // Include an uncertain upload. It must not be replayed into a later cycle.
        final saved = jsonDecode(prefs.getString(key)!) as Map<String, dynamic>;
        saved['pending'] = {
          'id': 'frozen-old-upload',
          'rows': saved['dirty'].values.toList(),
        };
        saved['edit_open_pending'] = {
          'id': 'frozen-old-open',
          'rows': [
            {'item_code': 'P1', 'revision': 2},
          ],
        };
        final evidence = jsonEncode(saved);
        await prefs.setString(key, evidence);
        cycle = next;
        remote.clearLocalLease();
        remote.online = online;
        final before = remote.calls;
        final restarted = MobileOrderRepositoryImpl(
          remote,
          MobileOrderLocalDataSource(),
          currentWorkDate: () => cycle,
        );
        final bloc = MobileOrderBloc(restarted, currentWorkDate: () => cycle);
        addTearDown(bloc.close);
        final state = await start(bloc);
        expect(state.status, MobileOrderStatus.branchSelection);
        expect(state.date, next);
        expect(state.items, isEmpty);
        expect(state.categoryLease, isNull);
        expect(remote.directoryDates, [next]);
        expect(remote.resumes, 0);
        expect(remote.calls, before);
        expect(remote.pauses, 0);
        expect(prefs.getString('offline_active:test-user'), isNull);
        expect(prefs.getString(key), evidence);
        expect(restarted.offlineReady, isFalse);
        await expectLater(
          restarted.acquireCategory(
            branch: 'TEST',
            date: old,
            category: PickCategory.medicine,
            pickerName: 'Picker',
          ),
          throwsStateError,
        );
      },
    );
  }

  test(
    'same-cycle offline restart keeps saved Qty and original ownership',
    () async {
      final remote = CycleRemote();
      addTearDown(remote.client.dispose);
      final repo = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => old,
      );
      await download(repo);
      remote.clearLocalLease();
      remote.online = false;
      final reopened = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => old,
      );
      final bloc = MobileOrderBloc(reopened, currentWorkDate: () => old);
      addTearDown(bloc.close);
      final state = await start(bloc);
      expect(state.status, MobileOrderStatus.picking);
      expect(state.date, old);
      expect(state.batchPicks['P1']!.qty, 3);
      expect(state.categoryLease!.id, 'claim');
      expect(remote.directoryDates, isEmpty);
    },
  );

  test(
    'new cycle blocks old Qty/upload immediately and foreground switches to current requests',
    () async {
      var cycle = old;
      final remote = CycleRemote();
      addTearDown(remote.client.dispose);
      final repo = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => cycle,
      );
      await download(repo);
      final bloc = MobileOrderBloc(repo, currentWorkDate: () => cycle);
      addTearDown(bloc.close);
      await start(bloc);
      cycle = next;
      final calls = remote.calls;
      await expectLater(
        repo.batchAction(
          action: 'amend_pick',
          branch: 'TEST',
          date: next,
          category: PickCategory.medicine,
          pickerName: 'Picker',
          itemCode: 'P1',
          qty: 1,
          barcode: product('P1').barcode,
        ),
        throwsStateError,
      );
      await expectLater(
        repo.batchAction(
          action: 'amend_pick',
          branch: 'TEST',
          date: old,
          category: PickCategory.medicine,
          pickerName: 'Picker',
          itemCode: 'P1',
          qty: 1,
          barcode: product('P1').barcode,
        ),
        throwsStateError,
      );
      // submitPickedItems is a synchronous guard followed by an async operation.
      expect(
        () => repo.submitPickedItems(
          branch: 'TEST',
          date: old,
          pickerName: 'Picker',
          category: PickCategory.medicine,
          items: [],
          picked: {},
        ),
        throwsStateError,
      );
      final changed = bloc.stream.firstWhere(
        (s) =>
            s.date == next &&
            s.status == MobileOrderStatus.branchSelection &&
            s.busyMessage.isEmpty &&
            s.branches.isNotEmpty,
      );
      bloc.add(WorkspaceResumed());
      final state = await changed.timeout(const Duration(seconds: 5));
      expect(state.items, isEmpty);
      expect(state.batchPicks, isEmpty);
      expect(state.categoryLease, isNull);
      expect(remote.calls, calls);
      expect(remote.pauses, 0);
      expect(repo.offlineReady, isFalse);
      expect(remote.directoryDates, [next]);
      final reloaded = bloc.stream.firstWhere(
        (s) => s.busyMessage.isEmpty && s.branches.isNotEmpty,
      );
      bloc.add(BranchesRequested(date: old));
      await reloaded.timeout(const Duration(seconds: 5));
      expect(remote.directoryDates.last, next);
    },
  );

  test('cycle advances at UAE 9 PM, not midnight', () {
    expect(
      ymd(operationalDateUae(at: DateTime.utc(2026, 12, 10, 16, 59, 59))),
      '2026-12-10',
    );
    expect(
      ymd(operationalDateUae(at: DateTime.utc(2026, 12, 10, 17))),
      '2026-12-11',
    );
    expect(
      ymd(operationalDateUae(at: DateTime.utc(2026, 12, 10, 20))),
      '2026-12-11',
    );
  });

  test(
    'late completed upload from old cycle cannot erase new active workspace',
    () async {
      var cycle = old;
      final remote = CycleRemote()
        ..delayedSync = Completer<Map<String, dynamic>>();
      addTearDown(remote.client.dispose);
      final repo = MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => cycle,
      );
      await download(repo);
      final uploading = repo.submitPickedItems(
        branch: 'TEST',
        date: old,
        pickerName: 'Picker',
        category: PickCategory.medicine,
        items: [],
        picked: {},
      );
      await remote.syncStarted.future.timeout(const Duration(seconds: 5));
      cycle = next;
      await repo.releaseCategory();
      await repo.acquireCategory(
        branch: 'TEST',
        date: next,
        category: PickCategory.medicine,
        pickerName: 'Picker',
      );
      await repo.prepareOffline([
        for (var i = 1; i <= 5; i++)
          MobileOrderItem.fromJson({
            ...product('P$i').toJson(),
            'movementDate': next.toIso8601String(),
          }),
      ]);
      final prefs = await SharedPreferences.getInstance();
      final key = prefs.getString('offline_active:test-user');
      expect(key, contains(ymd(next)));
      remote.delayedSync!.complete({'completed': true, 'lines': remote.rows});
      await uploading;
      expect(prefs.getString('offline_active:test-user'), key);
      expect(repo.offlineReady, isTrue);
      expect(remote.activeLease!.date, next);
    },
  );

  test(
    'verification cycle switch blocks old edits before any network access',
    () async {
      var cycle = '2026-12-10';
      final gateway = Gateway();
      addTearDown(gateway.events.close);
      final controller = VerificationController(
        gateway,
        cycle,
        activeCycleDate: () => cycle,
      );
      addTearDown(controller.dispose);
      await controller.start();
      await controller.acquire('SAMA', 'General', 'Verifier');
      final product = controller.lookup('0001').single;
      await controller.record(product, '0001', 2);
      cycle = '2026-12-11';
      gateway.offline = true;
      gateway.calls.clear();
      await expectLater(
        controller.record(product, '0001', 1),
        throwsStateError,
      );
      await expectLater(controller.synchronize(), throwsStateError);
      expect(gateway.calls, isEmpty);
      await controller.heartbeat();
      expect(controller.hasWork, isFalse);
      expect(controller.date, cycle);
      expect(gateway.calls, isEmpty);
    },
  );

  test('late old-cycle directory cannot replace the new cycle', () async {
    var cycle = old;
    final remote = CycleRemote()
      ..delayedDirectory = Completer<List<BranchOption>>();
    addTearDown(remote.client.dispose);
    final repo = MobileOrderRepositoryImpl(
      remote,
      MobileOrderLocalDataSource(),
      currentWorkDate: () => cycle,
    );
    final bloc = MobileOrderBloc(repo, currentWorkDate: () => cycle);
    addTearDown(bloc.close);
    final loading = bloc.stream.firstWhere(
      (s) => s.busyMessage == 'Loading submitted branches...',
    );
    bloc.add(AppStarted());
    await loading.timeout(const Duration(seconds: 5));
    cycle = next;
    final changed = bloc.stream.firstWhere(
      (s) => s.date == next && s.busyMessage.isEmpty && s.branches.isNotEmpty,
    );
    bloc.add(WorkCycleChanged());
    await changed.timeout(const Duration(seconds: 5));
    remote.delayedDirectory!.complete(const [BranchOption('STALE BRANCH')]);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(bloc.state.date, next);
    expect(bloc.state.branches.single.name, 'NEW CYCLE');
    expect(remote.directoryDates, [old, next]);
  });

  test(
    'mobile verification archives old frozen counts without sending them, even offline',
    () async {
      var cycle = '2026-12-10';
      final gateway = Gateway();
      addTearDown(gateway.events.close);
      var controller = VerificationController(
        gateway,
        cycle,
        activeCycleDate: () => cycle,
      );
      await controller.start();
      await controller.acquire('SAMA', 'General', 'Verifier');
      await controller.record(controller.lookup('0001').single, '0001', 3);
      gateway.offline = true;
      await expectLater(
        controller.synchronize(),
        throwsA(isA<TimeoutException>()),
      );
      final frozen = jsonEncode(controller.workspace);
      controller.dispose();
      cycle = '2026-12-11';
      gateway.calls.clear();
      controller = VerificationController(
        gateway,
        cycle,
        activeCycleDate: () => cycle,
      );
      addTearDown(controller.dispose);
      await controller.start();
      expect(controller.hasWork, isFalse);
      expect(controller.date, cycle);
      expect(controller.counts, isEmpty);
      expect(
        gateway.calls.every(
          (c) => c['name'] == 'mobile_verify_directory' && c['p_date'] == cycle,
        ),
        isTrue,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('blind-verification-v1:account-a'), isNull);
      final archive = prefs.getKeys().singleWhere(
        (k) => k.startsWith('blind-verification-v1:account-a:archive:'),
      );
      expect(prefs.getString(archive), frozen);
    },
  );
}
