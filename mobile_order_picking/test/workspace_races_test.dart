import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/app_shell.dart';
import 'live_workspace_test.dart' show LiveRepository, TestBloc, openSection;
import 'batch_pick_dialog_test.dart' show item, reserved;

class DelayedRepository extends LiveRepository {
  Completer<List<BranchOption>>? directory;
  Completer<Map<String, BatchPick>>? restore;
  Completer<void>? saveName;
  bool failHeartbeat = false;
  @override
  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) =>
      directory?.future ?? super.fetchBranchesForDate(date);
  @override
  Future<void> savePickerName(DateTime date, String name) =>
      saveName?.future ?? super.savePickerName(date, name);
  @override
  Future<Map<String, BatchPick>> loadBatchPicks({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) {
    final delayed = restore;
    restore = null;
    return delayed?.future ??
        super.loadBatchPicks(
          branch: branch,
          date: date,
          category: category,
          pickerName: pickerName,
        );
  }

  @override
  Future<CategoryLease> renewCategory() async {
    if (failHeartbeat) throw Exception('Offline');
    return lease();
  }
}

Future<void> finish(WidgetTester tester, TestBloc bloc) async {
  bloc.add(WorkspaceSuspended());
  await tester.pumpAndSettle();
  unawaited(bloc.close());
  await tester.pump();
}

void main() {
  testWidgets(
    'submit during a slow directory read queues one resync without reloading products',
    (tester) async {
      final repo = DelayedRepository();
      final bloc = TestBloc(repo);
      await openSection(tester, bloc);
      final pending = Completer<List<BranchOption>>();
      repo.directory = pending;
      bloc.add(DirectoryRefreshRequested());
      await tester.pumpAndSettle();
      repo.branches = const [BranchOption('TEST'), BranchOption('NEW SUBMIT')];
      for (var i = 0; i < 20; i++) {
        repo.live.add(const PickingLiveUpdate(refresh: true));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      repo.directory = null;
      pending.complete(const [BranchOption('TEST')]);
      await tester.pumpAndSettle();
      expect(bloc.state.branches.any((b) => b.name == 'NEW SUBMIT'), isTrue);
      expect(repo.orderLoads, 1);
      await finish(tester, bloc);
    },
  );

  for (final lateError in [false, true]) {
    testWidgets(
      'old section restore ${lateError ? 'error' : 'response'} cannot overwrite a reopened section',
      (tester) async {
        final repo = DelayedRepository()
          ..line = reserved(status: 'confirmed', amount: 7);
        final bloc = TestBloc(repo);
        await openSection(tester, bloc);
        final previous = Map<String, BatchPick>.from(bloc.state.batchPicks);
        final pending = Completer<Map<String, BatchPick>>();
        repo.restore = pending;
        bloc.add(BatchPicksRequested());
        await tester.pumpAndSettle();
        bloc.add(BackToCategorySelection());
        await tester.pumpAndSettle();
        repo.line = reserved(status: 'confirmed', amount: 5);
        bloc.add(const CategorySelected(PickCategory.medicine));
        await tester.pumpAndSettle();
        expect(bloc.state.batchPicks[item.itemCode]!.qty, 5);
        if (lateError) {
          pending.completeError(Exception('Old failure'));
        } else {
          pending.complete(previous);
        }
        await tester.pumpAndSettle();
        expect(bloc.state.batchPicks[item.itemCode]!.qty, 5);
        expect(bloc.state.error, isEmpty);
        await finish(tester, bloc);
      },
    );
  }

  testWidgets(
    'concurrent restore reads keep the newest request even if the oldest finishes last',
    (tester) async {
      final repo = DelayedRepository()
        ..line = reserved(status: 'confirmed', amount: 7);
      final bloc = TestBloc(repo);
      await openSection(tester, bloc);
      final previous = Map<String, BatchPick>.from(bloc.state.batchPicks);
      final pending = Completer<Map<String, BatchPick>>();
      repo.restore = pending;
      bloc.add(BatchPicksRequested());
      await tester.pumpAndSettle();
      repo.line = reserved(status: 'confirmed', amount: 3);
      bloc.add(BatchPicksRequested());
      await tester.pumpAndSettle();
      pending.complete(previous);
      await tester.pumpAndSettle();
      expect(bloc.state.batchPicks[item.itemCode]!.qty, 3);
      await finish(tester, bloc);
    },
  );

  testWidgets(
    'background while saving picker name cannot later reopen branch or start a product read',
    (tester) async {
      final repo = DelayedRepository();
      final bloc = TestBloc(repo);
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      final pending = Completer<void>();
      repo.saveName = pending;
      bloc.add(OrderRequested());
      await tester.pumpAndSettle();
      bloc.add(WorkspaceSuspended());
      await tester.pumpAndSettle();
      bloc.add(WorkspaceResumed());
      await tester.pumpAndSettle();
      pending.complete();
      await tester.pumpAndSettle();
      expect(bloc.state.status, MobileOrderStatus.branchSelection);
      expect(bloc.state.busyMessage, isEmpty);
      expect(repo.orderLoads, 0);
      expect(repo.presence, isNull);
      await finish(tester, bloc);
    },
  );

  testWidgets(
    'removed selected branch clears selection during live directory update',
    (tester) async {
      final repo = DelayedRepository();
      final bloc = TestBloc(repo);
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      expect(bloc.state.selectedBranch, 'TEST');
      repo.branches = const [BranchOption('OTHER')];
      bloc.add(DirectoryRefreshRequested());
      await tester.pumpAndSettle();
      expect(bloc.state.selectedBranch, isEmpty);
      await finish(tester, bloc);
    },
  );

  testWidgets(
    'losing section ownership closes open scanner and quantity routes without recording an item outcome',
    (tester) async {
      final repo = DelayedRepository()..line = reserved();
      final bloc = TestBloc(repo);
      await openSection(tester, bloc);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const AppShell(),
          ),
        ),
      );
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Simulated camera')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      unawaited(
        showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const AlertDialog(content: Text('Open Qty')),
        ),
      );
      await tester.pumpAndSettle();
      bloc.add(WorkspaceSuspended());
      await tester.pumpAndSettle();
      expect(find.text('Simulated camera'), findsNothing);
      expect(find.text('Open Qty'), findsNothing);
      expect(bloc.state.status, MobileOrderStatus.categorySelection);
      expect(repo.line!.status, 'reserved');
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, bloc);
    },
  );
}
