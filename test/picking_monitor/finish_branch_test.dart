import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_repository.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository, section, now;

MonitorSection stage(String phase, {bool allowed = false, int uploaded = 10}) =>
    MonitorSection(
      category: 'General',
      required: 10,
      uploaded: uploaded,
      prepared: uploaded,
      verification: {'phase': phase, 'export_allowed': allowed},
    );

class FinishRepository extends FakeMonitorRepository
    implements BranchFinishRepository {
  int finishes = 0;
  @override
  Future<void> finishBranch(String branch, String date) async {
    finishes++;
    branches = branches
        .map(
          (b) => b.branch == branch
              ? MonitorBranch(b.branch, b.sections, finishedAt: now)
              : b,
        )
        .toList();
  }
}

void main() {
  test(
    'completed requires preparation, scanning and approval; stored finish invalidates with work',
    () {
      expect(
        MonitorBranch('A', [stage('available')]).status,
        PreparationStatus.waitingForScan,
      );
      expect(
        MonitorBranch('A', [stage('working')]).status,
        PreparationStatus.scanning,
      );
      expect(
        MonitorBranch('A', [stage('completed')]).status,
        PreparationStatus.reviewRequired,
      );
      expect(
        MonitorBranch('A', [stage('completed', allowed: true)]).status,
        PreparationStatus.completed,
      );
      expect(
        MonitorBranch('A', [
          stage('completed', allowed: true),
        ], finishedAt: now).status,
        PreparationStatus.finished,
      );
      expect(
        MonitorBranch('A', [
          stage('completed', allowed: true, uploaded: 1),
        ], finishedAt: now).finished,
        false,
      );
      expect(
        MonitorBranch('A', [
          stage('completed', allowed: true),
          section('Medicine'),
        ]).completed,
        false,
      );
    },
  );
  testWidgets(
    'finish is separate from Excel, confirmation cancels safely and success moves the branch last',
    (t) async {
      t.view.physicalSize = const Size(1460, 1800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = FinishRepository()
        ..branches = [
          MonitorBranch('Ready', [stage('completed', allowed: true)]),
          MonitorBranch('Review', [stage('completed')]),
          MonitorBranch('Waiting', [stage('available')]),
          MonitorBranch('Preparing', [
            section('General', connection: 'working'),
          ]),
        ];
      await t.pumpWidget(
        MaterialApp(
          home: PickingMonitorPage(
            runDate: '2026-11-27',
            repository: repo,
            clock: () => now,
          ),
        ),
      );
      await t.pumpAndSettle();
      final ready = find.byKey(const ValueKey('finish-branch:Ready'));
      final waiting = find.byKey(const ValueKey('finish-branch:Waiting'));
      expect(t.widget<OutlinedButton>(waiting).onPressed, isNull);
      expect(
        t
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('finish-branch:Review')),
            )
            .onPressed,
        isNull,
      );
      expect(t.widget<OutlinedButton>(ready).onPressed, isNotNull);
      await t.tap(ready);
      await t.pumpAndSettle();
      expect(
        find.textContaining('Confirm that you have uploaded all Excel files'),
        findsOneWidget,
      );
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(repo.finishes, 0);
      await t.tap(ready);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Finish branch'));
      await t.pumpAndSettle();
      expect(repo.finishes, 1);
      expect(repo.branches.first.finished, true);
      expect(t.widget<OutlinedButton>(ready).onPressed, isNull);
      expect(find.text('Completed & Exported'), findsWidgets);
      expect(
        t.getTopLeft(find.byKey(const ValueKey('Ready'))).dy,
        greaterThan(t.getTopLeft(find.byKey(const ValueKey('Preparing'))).dy),
      );
      expect(repo.corrections, 0);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await repo.events.close();
    },
  );
}
