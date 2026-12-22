import 'dart:io';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_batch_issues_report.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_repository.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_time_report.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_issues_report.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository, now;

final reportSection = MonitorSection(
  category: 'General',
  required: 10,
  uploaded: 10,
  prepared: 10,
  picker: '001025',
  preparers: const ['001025'],
  verification: const {
    'phase': 'completed',
    'verifier': '001200',
    'export_allowed': true,
  },
  timing: SectionWorkTiming(
    preparationStartedAt: now.subtract(const Duration(minutes: 60)),
    preparationCompletedAt: now.subtract(
      const Duration(minutes: 23, seconds: 16),
    ),
    scanStartedAt: now.subtract(const Duration(minutes: 20)),
    scanCompletedAt: now.subtract(const Duration(minutes: 9, seconds: 30)),
    syncedScanProducts: 8,
  ),
);

class ReportRepository extends FakeMonitorRepository
    implements
        PickingIssuesReportRepository,
        PickingBatchIssuesReportRepository {
  int batchReads = 0;
  @override
  Future<Map<String, dynamic>> batchIssuesReport(String date) async {
    batchReads++;
    return {'movement_date': date, 'rows': <Map<String, dynamic>>[]};
  }

  int reportReads = 0;
  @override
  Future<Map<String, dynamic>> issuesReport(String date) async {
    reportReads++;
    return {'movement_date': date, 'rows': <Map<String, dynamic>>[]};
  }
}

void main() {
  test(
    'batch issue workbook exports numeric quantities and exact batch/employee strings',
    () {
      final out = Directory('outputs/batch_issues')
        ..createSync(recursive: true);
      File('${out.path}/batch_issues.xlsx').writeAsBytesSync(
        buildPickingBatchIssuesReport(
          orderDate: '2026-12-22',
          rows: [
            {
              'branch': 'Sample',
              'category': 'Medicine',
              'item_code': '0001',
              'description': '=Product',
              'batch_no': '000009',
              'batch_qty': 5,
              'expected_qty': 10,
              'qty': 7,
              'prepared_by': '001025',
            },
          ],
        ),
      );
      File('${out.path}/empty_batch_issues.xlsx').writeAsBytesSync(
        buildPickingBatchIssuesReport(orderDate: '2026-12-22', rows: []),
      );
    },
  );
  test(
    'timing parses UTC offsets, freezes completed work and preserves missing historical starts',
    () {
      final parsed = MonitorSection.fromJson({
        'category': 'Medicine',
        'required': 1,
        'prepared': 1,
        'uploaded': 1,
        'not_found': 0,
        'unreadable': 0,
        'short': 0,
        'revision': 1,
        'started': true,
        'preparers': ['001025'],
        'timing': {
          'preparation_started_at': '2026-11-27T12:00:00+04:00',
          'preparation_completed_at': '2026-11-27T12:36:44+04:00',
          'scan_started_at': null,
          'scan_completed_at': '2026-11-27T13:00:00+04:00',
          'synced_scan_products': 1,
        },
      });
      expect(
        parsed.timing.preparationDuration(now),
        const Duration(minutes: 36, seconds: 44),
      );
      expect(
        parsed.timing.preparationDuration(now.add(const Duration(days: 1))),
        const Duration(minutes: 36, seconds: 44),
      );
      expect(parsed.timing.scanDuration(now), isNull);
      expect(parsed.timing.syncedScanProducts, 1);
      expect(const SectionWorkTiming().preparationDuration(now), isNull);
      expect(
        SectionWorkTiming.elapsed(
          now,
          now.subtract(const Duration(seconds: 1)),
          now,
        ),
        isNull,
      );
      expect(
        SectionWorkTiming.elapsed(
          now.add(const Duration(minutes: 1)),
          null,
          now,
        ),
        isNull,
      );
    },
  );

  test(
    'both workbook builders produce standalone XLSX with literal IDs and issue rows',
    () {
      final out = Directory('outputs/section_durations_20261216')
        ..createSync(recursive: true);
      final bytes = buildPickingTimeReport(
        orderDate: '2026-11-27',
        branches: [
          MonitorBranch('Sample', [
            reportSection,
            const MonitorSection(
              category: 'Medicine',
              required: 5,
              verification: {'phase': 'available', 'verifier': '0077'},
              timing: SectionWorkTiming(syncedScanProducts: 1),
            ),
          ]),
        ],
        asOf: now,
      );
      expect(bytes.take(2), [80, 75]);
      File('${out.path}/sample_time_report.xlsx').writeAsBytesSync(bytes);
      final issues = buildPickingIssuesReport(
        orderDate: '2026-11-27',
        rows: [
          for (final (i, status) in [
            'Not found',
            'Partially prepared',
            'Barcode unreadable',
          ].indexed)
            {
              'branch': 'Sample',
              'category': 'General',
              'item_code': '000$i',
              'description': i == 0 ? '=HYPERLINK("bad")' : 'Product $i',
              'issue': status,
              'expected_qty': 3,
              'qty': i == 1 ? 1 : 0,
              'prepared_by': '001025',
              'source_changed': false,
            },
        ],
      );
      expect(issues.take(2), [80, 75]);
      File('${out.path}/sample_issues_report.xlsx').writeAsBytesSync(issues);
      File('${out.path}/empty_issues_report.xlsx').writeAsBytesSync(
        buildPickingIssuesReport(orderDate: '2026-11-27', rows: []),
      );
    },
  );

  for (final width in [390.0, 1460.0]) {
    testWidgets(
      'times and separate report controls fit at $width without issue prefetch',
      (t) async {
        t.view.physicalSize = Size(width, 1800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final repo = ReportRepository()
          ..branches = [
            MonitorBranch('Report sample', [reportSection]),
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
        expect(find.text('Export time report'), findsOneWidget);
        expect(find.text('Export issues report'), findsOneWidget);
        expect(find.text('Export batch issues report'), findsOneWidget);
        expect(repo.batchReads, 0);
        expect(find.text('Prep: 36.7 min'), findsOneWidget);
        expect(find.text('Scan: 10.5 min'), findsOneWidget);
        expect(repo.reportReads, 0);
        expect(repo.itemLoads, 0);
        expect(repo.corrections, 0);
        expect(t.takeException(), isNull);
        if (width > 1000) {
          await expectLater(
            find.byType(PickingMonitorPage),
            matchesGoldenFile('goldens/monitor_time_reports.png'),
          );
        }
        await t.pumpWidget(const SizedBox());
        await repo.events.close();
      },
    );
  }
}
