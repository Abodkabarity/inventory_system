import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/core/store_branch_identity_registry.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/branch_select_page.dart';
import 'package:mobile_order_picking/presentation/pages/category_select_page.dart';
import 'package:mobile_order_picking/presentation/pages/app_shell.dart';
import 'batch_pick_dialog_test.dart' show FakeRepository, item, reserved;

class LiveRepository extends FakeRepository {
  final live = StreamController<PickingLiveUpdate>();
  int directoryLoads = 0, orderLoads = 0, releases = 0, acquisitions = 0;
  String? presence;
  Completer<CategoryLease>? delayedClaim;
  Object? releaseError;
  List<BranchOption> branches = const [BranchOption('TEST')];
  @override
  Stream<PickingLiveUpdate> watchBranches(DateTime date) => live.stream;
  @override
  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) async {
    directoryLoads++;
    return branches;
  }

  @override
  Future<List<String>> loadPickerNames(DateTime date) async => ['Picker'];
  @override
  Future<void> savePickerName(DateTime date, String name) async {}
  @override
  Future<List<MobileOrderItem>> fetchBranchOrder({
    required String branch,
    required DateTime date,
  }) async {
    orderLoads++;
    return [item];
  }

  @override
  Future<void> setBranchPresence(
    String? branch,
    DateTime date,
    String pickerName,
  ) async {
    presence = branch;
  }

  CategoryLease lease() => CategoryLease(
    id: 'claim-${++acquisitions}',
    branch: 'TEST',
    pickerName: 'Picker',
    date: item.movementDate,
    expiresAt: DateTime.now().add(const Duration(minutes: 2)),
    category: PickCategory.medicine,
  );
  @override
  Future<CategoryLease> acquireCategory({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async => delayedClaim?.future ?? lease();
  @override
  Future<void> releaseCategory() async {
    releases++;
    if (releaseError != null) throw releaseError!;
  }
}

class TestBloc extends MobileOrderBloc {
  void showError(String message) {
    emit(state.copyWith(error: message));
  }

  TestBloc(super.repo) : super(currentWorkDate: () => item.movementDate) {
    emit(
      state.copyWith(
        status: MobileOrderStatus.branchSelection,
        pickerName: 'Picker',
        date: item.movementDate,
      ),
    );
  }
}

Future<void> openSection(WidgetTester tester, MobileOrderBloc bloc) async {
  bloc.add(BranchesRequested(date: item.movementDate));
  await tester.pumpAndSettle();
  bloc.add(OrderRequested());
  await tester.pumpAndSettle();
  bloc.add(const CategorySelected(PickCategory.medicine));
  await tester.pumpAndSettle();
}

void main() {
  test('live reconnect never claims the device has lost internet', () {
    final state = MobileOrderState.initial();
    final reachable = state.copyWith(
      serverReachable: true,
      liveConnected: false,
    );
    expect(reachable.liveConnected, isFalse);
    expect(
      reachable.liveConnectionLabel,
      'Connected. Live updates are reconnecting.',
    );
    expect(
      reachable.copyWith(serverReachable: false).liveConnectionLabel,
      'Live updates are reconnecting. Refresh to check the connection.',
    );
  });

  testWidgets(
    'expired pinned section says Reserved for device without claiming internet is offline',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = LiveRepository()
        ..branches = const [
          BranchOption(
            'TEST',
            categories: [
              CategoryWorkStatus('Medicine', 'reserved_offline', 'Cv'),
            ],
          ),
        ];
      final bloc = TestBloc(repo);
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
      });
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      bloc.add(OrderRequested());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const CategorySelectPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Reserved for device'), findsOneWidget);
      expect(find.text('In progress'), findsNothing);
      expect(find.text('Cv'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(CategorySelectPage),
        matchesGoldenFile('goldens/category_reserved_offline.png'),
      );
    },
  );
  testWidgets(
    'unconfirmed section exit does not promise offline ownership expires after two minutes',
    (tester) async {
      final repo = LiveRepository()..releaseError = TimeoutException('offline');
      final bloc = TestBloc(repo);
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
      });
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      expect(bloc.state.status, MobileOrderStatus.branchSelection);
      expect(
        bloc.state.error,
        contains('Could not confirm leaving this section'),
      );
      expect(bloc.state.error, contains('saved offline work is protected'));
      expect(bloc.state.error, isNot(contains('2 minutes')));
    },
  );
  testWidgets(
    'formerly persistent message banner expires without clearing a newer message early',
    (tester) async {
      final repo = LiveRepository();
      final bloc = TestBloc(repo);
      addTearDown(bloc.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const AppShell(),
          ),
        ),
      );
      bloc.showError('First error');
      await tester.pumpAndSettle();
      expect(find.text('First error'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      bloc.showError('Second error');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Second error'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Second error'), findsNothing);
      expect(bloc.state.error, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('live changes refresh metadata only and preserve active work', (
    tester,
  ) async {
    final repo = LiveRepository()
      ..line = reserved(status: 'confirmed', amount: 7);
    final bloc = TestBloc(repo);
    addTearDown(() async {
      await bloc.close();
      await repo.live.close();
    });
    await openSection(tester, bloc);
    expect(bloc.state.status, MobileOrderStatus.picking);
    final lines = bloc.state.batchPicks;
    final loads = repo.directoryLoads;
    repo.branches = const [
      BranchOption(
        'TEST',
        categories: [CategoryWorkStatus('General', 'in_process', 'Other')],
      ),
      BranchOption('NEW'),
    ];
    repo.live.add(const PickingLiveUpdate(refresh: true, connected: true));
    repo.live.add(const PickingLiveUpdate(refresh: true));
    repo.live.add(
      const PickingLiveUpdate(
        viewers: {
          'TEST': ['Other'],
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(repo.directoryLoads, loads + 1);
    expect(repo.orderLoads, 1);
    expect(bloc.state.status, MobileOrderStatus.picking);
    expect(bloc.state.batchPicks, lines);
    expect(bloc.state.branches.last.name, 'NEW');
    expect(bloc.state.processingPickers('TEST'), ['Other']);
    await tester.runAsync(bloc.close);
  });

  testWidgets(
    'exit releases section while saved server work remains resumable; background does not auto-reclaim',
    (tester) async {
      final repo = LiveRepository()
        ..line = reserved(status: 'confirmed', amount: 7);
      final bloc = TestBloc(repo);
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
      });
      await openSection(tester, bloc);
      final workspace = bloc.state;
      final count = repo.releases;
      bloc.add(BackToCategorySelection());
      await tester.pumpAndSettle();
      expect(repo.releases, count + 1);
      expect(bloc.state.categoryLease, isNull);
      expect(repo.line!.qty, 7);
      expect(repo.presence, 'TEST');
      bloc.add(const CategorySelected(PickCategory.medicine));
      await tester.pumpAndSettle();
      expect(bloc.state.batchPicks[item.itemCode]!.qty, 7);
      expect(bloc.state.categoryLease!.id, isNot(workspace.categoryLease!.id));
      final acquisitions = repo.acquisitions;
      bloc.add(WorkspaceSuspended());
      await tester.pumpAndSettle();
      expect(repo.presence, isNull);
      expect(bloc.state.status, MobileOrderStatus.categorySelection);
      bloc.add(WorkspaceResumed());
      await tester.pumpAndSettle();
      expect(repo.acquisitions, acquisitions);
      expect(bloc.state.categoryLease, isNull);
      expect(repo.presence, 'TEST');
      final saved = bloc.state.batchPicks;
      bloc.add(BatchWorkspaceChanged(workspace, repo.view));
      await tester.pumpAndSettle();
      expect(bloc.state.batchPicks, saved);
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      expect(repo.presence, isNull);
    },
  );

  testWidgets(
    'late section acquisition after background is released and cannot reopen picking',
    (tester) async {
      final repo = LiveRepository()..delayedClaim = Completer<CategoryLease>();
      final bloc = TestBloc(repo);
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
      });
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      bloc.add(OrderRequested());
      await tester.pumpAndSettle();
      bloc.add(const CategorySelected(PickCategory.medicine));
      await tester.pump();
      bloc.add(WorkspaceSuspended());
      await tester.pumpAndSettle();
      bloc.add(WorkspaceResumed());
      await tester.pumpAndSettle();
      repo.delayedClaim!.complete(repo.lease());
      await tester.pumpAndSettle();
      expect(bloc.state.categoryLease, isNull);
      expect(bloc.state.status, MobileOrderStatus.categorySelection);
      expect(repo.releases, greaterThanOrEqualTo(3));
    },
  );

  testWidgets(
    'branch and category badges show independent pickers and authoritative 71 name',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = LiveRepository()
        ..branches = const [
          BranchOption(
            'TEST',
            categories: [
              CategoryWorkStatus('Medicine', 'in_process', 'Ali'),
              CategoryWorkStatus('General', 'in_process', 'Sara'),
            ],
          ),
        ];
      final bloc = TestBloc(repo);
      StoreBranchIdentityRegistry.groups.value = {'TEST': '71'};
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
        StoreBranchIdentityRegistry.groups.value = {};
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const BranchSelectPage(),
          ),
        ),
      );
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      expect(find.text('71 TEST'), findsWidgets);
      expect(find.text('In progress'), findsWidgets);
      expect(find.text('Ali, Sara'), findsWidgets);
      await expectLater(
        find.byType(BranchSelectPage),
        matchesGoldenFile('goldens/branch_in_progress.png'),
      );
      bloc.add(OrderRequested());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const CategorySelectPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('71 TEST'), findsOneWidget);
      expect(find.text('In progress'), findsNWidgets(2));
      expect(find.text('Ali'), findsOneWidget);
      expect(find.text('Sara'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(CategorySelectPage),
        matchesGoldenFile('goldens/category_in_process.png'),
      );
    },
  );
}
