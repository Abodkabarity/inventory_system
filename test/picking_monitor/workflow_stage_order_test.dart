import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/widgets/dashboard_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'picking_monitor_test.dart' show now, section;
import 'finish_branch_test.dart' show FinishRepository;

MonitorSection verified(String category, {bool allowed = true}) =>
    MonitorSection(
      category: category,
      required: 10,
      uploaded: 10,
      prepared: 10,
      verification: {'phase': 'completed', 'export_allowed': allowed},
    );

void main() {
  test(
    'one export-ready section is partial completion, never a finished branch',
    () {
      final general = verified('General');
      for (final other in [
        section('Medicine'),
        section('Medicine', uploaded: 4),
        const MonitorSection(
          category: 'Medicine',
          required: 10,
          uploaded: 10,
          verification: {'phase': 'available'},
        ),
        const MonitorSection(
          category: 'Medicine',
          required: 10,
          verification: {'phase': 'working'},
        ),
      ]) {
        final branch = MonitorBranch('Mixed', [
          general,
          other,
        ], finishedAt: now);
        expect(branch.status, PreparationStatus.partiallyCompleted);
        expect(branch.completed, false);
        expect(branch.finished, false);
        expect(branch.canExport('General'), true);
        expect(branch.canExport('Medicine'), false);
        expect(branch.canExport('Both'), false);
        expect(general.workflowStatus, PreparationStatus.completed);
      }
      expect(
        MonitorBranch('Partial upload', [
          section('General', uploaded: 4),
          section('Medicine'),
        ]).status,
        PreparationStatus.partial,
      );
      expect(
        MonitorBranch('Review', [
          general,
          verified('Medicine', allowed: false),
        ]).status,
        PreparationStatus.reviewRequired,
      );
      expect(
        MonitorBranch('Ready', [general, verified('Medicine')]).status,
        PreparationStatus.completed,
      );
      expect(
        MonitorBranch('One nonempty section', [
          general,
          section('Medicine', required: 0),
        ]).status,
        PreparationStatus.completed,
      );
    },
  );

  for (final width in [390.0, 1460.0]) {
    testWidgets(
      'metrics follow work stages at width $width; partial finish stays disabled',
      (t) async {
        t.view.physicalSize = Size(width, 1800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final repo = FinishRepository()
          ..branches = [
            MonitorBranch('Partially ready', [
              verified('General'),
              section('Medicine'),
            ]),
            MonitorBranch('Not ready', [
              section('General'),
              section('Medicine'),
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
        expect(
          t
              .widgetList<DashboardMetricCard>(find.byType(DashboardMetricCard))
              .map((c) => c.title),
          [
            'All Branches',
            'Not started',
            'Preparing',
            'Partial preparation',
            'Waiting for scanning',
            'Scanning in progress',
            'Review required',
            'Partially completed',
            'Completed',
            'Completed & Exported',
          ],
        );
        final metric = find.byWidgetPredicate(
          (w) => w is DashboardMetricCard && w.id == 'partiallyCompleted',
        );
        expect(t.widget<DashboardMetricCard>(metric).count, 1);
        await t.ensureVisible(metric);
        await t.tap(metric);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('Not ready')), findsNothing);
        final finish = find.byKey(
          const ValueKey('finish-branch:Partially ready'),
        );
        await t.ensureVisible(finish);
        expect(t.widget<OutlinedButton>(finish).onPressed, isNull);
        expect(repo.corrections, 0);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await repo.events.close();
      },
    );
  }
}
