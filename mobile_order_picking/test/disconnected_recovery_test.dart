import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/data/mobile_order_repository_impl.dart';
import 'package:mobile_order_picking/data/mobile_order_local_data_source.dart';
import 'package:mobile_order_picking/data/offline_workspace.dart';
import 'package:mobile_order_picking/domain/preparation_recovery.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/preparation_review_archives.dart';
import 'offline_repository_test.dart' show OfflineRemote;
import 'pick_completion_test.dart' show product;

class RecoveryRemote extends OfflineRemote {
  bool handedOff = false, rejectSync = false;
  int claims = 0, resumes = 0;
  @override
  Future<CategoryLease> resumeCategory() async {
    resumes++;
    if (handedOff) {
      throw const PostgrestException(
        message: 'Device assignment changed',
        code: 'PT409',
      );
    }
    return super.resumeCategory();
  }

  @override
  Future<CategoryLease> renewCategory() => resumeCategory();
  @override
  Future<CategoryLease> acquireCategory({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async {
    await super.acquireCategory(
      branch: branch,
      date: date,
      category: category,
      pickerName: pickerName,
    );
    restoreOfflineLease({
      'claim_id': 'claim-${++claims}',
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
  }) {
    if (rejectSync && action == 'sync') {
      throw const PostgrestException(
        message: 'Device disconnected',
        code: 'PT409',
      );
    }
    return super.offlineCall(action, request: request, rows: rows);
  }

  @override
  Future<void> ensureAllowedUser() async {}
  @override
  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) async =>
      const [BranchOption('TEST')];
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

class RecoveryBloc extends MobileOrderBloc {
  RecoveryBloc(super.repository, CategoryLease lease)
    : super(currentWorkDate: () => product('P1').movementDate) {
    emit(
      state.copyWith(
        status: MobileOrderStatus.picking,
        selectedBranch: 'TEST',
        pickerName: 'Picker',
        categoryLease: lease,
        selectedCategory: PickCategory.medicine,
        items: [product('P1')],
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final date = product('P1').movementDate;
  MobileOrderRepositoryImpl repository(RecoveryRemote remote) =>
      MobileOrderRepositoryImpl(
        remote,
        MobileOrderLocalDataSource(),
        currentWorkDate: () => date,
      );
  Future<void> open(MobileOrderRepositoryImpl repo) async {
    await repo.acquireCategory(
      branch: 'TEST',
      date: date,
      category: PickCategory.medicine,
      pickerName: 'Picker',
    );
    await repo.prepareOffline([for (var i = 1; i <= 5; i++) product('P$i')]);
  }

  Future<void> count(MobileOrderRepositoryImpl repo) async => repo.batchAction(
    action: 'confirm_pick',
    branch: 'TEST',
    date: date,
    category: PickCategory.medicine,
    pickerName: 'Picker',
    itemCode: 'P1',
    qty: 3,
    barcode: product('P1').barcode,
  );

  test(
    'handoff archives exact frozen work, restart opens fresh claim without mixing old counts',
    () async {
      final remote = RecoveryRemote();
      addTearDown(remote.client.dispose);
      var repo = repository(remote);
      await open(repo);
      await count(repo);
      final key = repo.offlineKey('TEST', date, PickCategory.medicine);
      final workspace = (await OfflineWorkspace.load(key))!;
      final frozen = await workspace.freeze();
      remote.handedOff = true;
      repo = repository(remote);
      expect(await repo.resumeOffline(), isNull);
      final archived = (await repo.reviewArchives()).single;
      expect((archived['workspace'] as Map)['pending'], frozen);
      expect(((archived['workspace'] as Map)['dirty'] as Map).length, 1);
      expect(remote.commits, 0);
      expect(repo.offlineReady, isFalse);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'offline_active:test-user',
        ),
        isNull,
      );
      final original = jsonEncode(archived);
      final oldSession = (await OfflineWorkspace.load(key))!;
      await oldSession.archiveForReview('test-user');
      repo = repository(remote);
      expect(await repo.resumeOffline(), isNull);
      await open(repo);
      expect(remote.claims, 2);
      expect(repo.offlineReady, isTrue);
      final fresh = (await OfflineWorkspace.load(key))!;
      expect((fresh.data['lease'] as Map)['claim_id'], 'claim-2');
      expect(fresh.data['dirty'], isEmpty);
      expect(fresh.data['pending'], isNull);
      expect(fresh.lines['P1']!.qty, 10);
      expect(jsonEncode((await repo.reviewArchives()).single), original);
      await oldSession.archiveForReview('test-user');
      expect((await SharedPreferences.getInstance()).getString('offline_active:test-user'), key);
      expect(((await OfflineWorkspace.load(key))!.data['lease'] as Map)['claim_id'], 'claim-2');
      remote.handedOff = false;
      await count(repo);
      expect((await OfflineWorkspace.load(key))!.lines['P1']!.qty, 3);
    },
  );

  test(
    'archive verification failure keeps original Qty and prevents a replacement claim',
    () async {
      final remote = RecoveryRemote(); addTearDown(remote.client.dispose);
      var repo = repository(remote); await open(repo); await count(repo);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('offline_pick_archive_v1:test-user:claim-1', jsonEncode({'source_key':'different','account':'test-user','workspace':{}}));
      remote.handedOff = true;
      await expectLater(repo.renewCategory(), throwsStateError);
      final key = repo.offlineKey('TEST',date,PickCategory.medicine);
      expect((await OfflineWorkspace.load(key))!.lines['P1']!.qty, 3);
      repo = repository(remote);
      await expectLater(open(repo), throwsStateError);
      expect(remote.claims, 1);
      expect(prefs.getString('offline_active:test-user'), key);
    },
  );

  test(
    'legacy blocked startup archives and returns no old picking workspace; offline cannot claim anew',
    () async {
      final remote = RecoveryRemote();
      addTearDown(remote.client.dispose);
      var repo = repository(remote);
      await open(repo);
      await count(repo);
      final key = repo.offlineKey('TEST', date, PickCategory.medicine);
      final w = (await OfflineWorkspace.load(key))!;
      await w.persist({...w.data, 'blocked': true});
      remote.online = false;
      repo = repository(remote);
      expect(await repo.resumeOffline(), isNull);
      expect(repo.takeRecoveryNotice(), PreparationArchived.message);
      expect((await repo.reviewArchives()).length, 1);
      await expectLater(open(repo), throwsA(isNot(isA<PreparationArchived>())));
      expect(remote.claims, 1);
      expect(
        jsonEncode((await repo.reviewArchives()).single),
        contains('"qty":3'),
      );
    },
  );

  test(
    'resume denial archives once and allows explicit next selection; sync denial preserves request',
    () async {
      final remote = RecoveryRemote();
      addTearDown(remote.client.dispose);
      var repo = repository(remote);
      await open(repo);
      await count(repo);
      remote.handedOff = true;
      repo = repository(remote);
      expect(await repo.resumeOffline(), isNull);
      expect((await repo.reviewArchives()).length, 1);
      await open(repo);
      await count(repo);
      remote.rejectSync = true;
      await expectLater(
        repo.submitPickedItems(
          branch: 'TEST',
          date: date,
          pickerName: 'Picker',
          category: PickCategory.medicine,
          items: [product('P1')],
          picked: {},
        ),
        throwsA(isA<PreparationArchived>()),
      );
      final all = await repo.reviewArchives();
      expect(all.length, 2);
      expect(
        all.any((a) => (a['workspace'] as Map)['pending'] != null),
        isTrue,
      );
      expect(remote.commits, 0);
    },
  );

  test(
    'live disconnect returns to section choice without Bad state or stale counts',
    () async {
      final remote = RecoveryRemote();
      final repo = repository(remote);
      await open(repo);
      await count(repo);
      final bloc = RecoveryBloc(repo, remote.activeLease!);
      remote.handedOff = true;
      final changed = bloc.stream.firstWhere(
        (s) => s.status == MobileOrderStatus.categorySelection,
      );
      bloc.add(CategoryHeartbeat());
      final state = await changed.timeout(const Duration(seconds: 5));
      expect(state.categoryLease, isNull);
      expect(state.batchPicks, isEmpty);
      expect(state.error, isEmpty);
      expect(state.info, PreparationArchived.message);
      expect((await repo.reviewArchives()).length, 1);
      await bloc.close();
      await remote.client.dispose();
    },
  );

  testWidgets('review page shows archived Qty read only', (t) async {
    await t.pumpWidget(MaterialApp(home: PreparationReviewArchives(repository: ArchiveViewFake())));
    await t.pumpAndSettle();
    await t.tap(find.text('TEST / Medicine'));
    await t.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('cannot be edited or uploaded'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}

class ArchiveViewFake implements PreparationRecovery {
  @override
  String? takeRecoveryNotice() => null;
  @override
  Future<List<Map<String,dynamic>>> reviewArchives() async => [{
    'archived_at':'2026-12-11T10:00:00Z',
    'workspace': {
      'lease': {'branch':'TEST','category':'Medicine','picker_name':'Picker','date':'2026-12-11T00:00:00'},
      'items': [product('P1').toJson()],
      'dirty': {'P1':true},
      'lines': [{'item_code':'P1','qty':3}],
    },
  }];
}
