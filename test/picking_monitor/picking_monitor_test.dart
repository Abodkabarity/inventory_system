import 'dart:async';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/correction_attempt.dart';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:archive/archive.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_repository.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_branch_dialog.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_transfer_workbook.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_depth_surface.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_work_cycle.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/transfer_export_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final now = DateTime.utc(2026, 11, 27, 10);
MonitorSection section(
  String category, {
  int required = 10,
  int uploaded = 0,
  String connection = 'not_started',
  String picker = '',
  bool started = false,
  bool? workStarted,
  int revision = 1,
}) => MonitorSection(
  category: category,
  verification: uploaded == required && required > 0
      ? const {
          'phase': 'completed',
          'review': 'matched',
          'export_allowed': true,
        }
      : const {},
  required: required,
  uploaded: uploaded,
  prepared: uploaded,
  connection: connection,
  picker: picker,
  started: started,
  workStarted: workStarted,
  revision: revision,
  preparers: picker.isEmpty ? [] : [picker],
  leaseUntil: connection == 'working'
      ? now.add(const Duration(seconds: 120))
      : null,
);
final sampleBranches = [
  MonitorBranch('Damac Hills - DXB', [
    section('Medicine', connection: 'working', picker: 'Ali', started: true),
    section('General'),
  ]),
  MonitorBranch('Ayla Branch', [
    section('Medicine', uploaded: 10, picker: 'Sara', started: true),
    section('General', uploaded: 10, picker: 'Hh', started: true),
  ]),
  MonitorBranch('OASIS Alain', [
    section(
      'Medicine',
      uploaded: 4,
      connection: 'working',
      picker: 'Hh',
      started: true,
    ),
    section('General', uploaded: 10, picker: 'Sara', started: true),
  ]),
  MonitorBranch('Yahar Main', [
    section(
      'Medicine',
      connection: 'disconnected',
      workStarted: true,
      picker: 'Omar',
      started: true,
    ),
    section('General'),
  ]),
  MonitorBranch('AlainMall', [section('Medicine'), section('General')]),
];

class FakeMonitorRepository implements PickingMonitorRepository {
  @override
  Future<void> disconnectDevice(
    String branch,
    String date,
    String category,
    int generation,
    String note,
  ) async {}
  final recovery = <String, CorrectionAttempt>{};
  @override
  Future<CorrectionAttempt?> pendingCorrection(String lineId) async =>
      recovery[lineId];
  @override
  Future<void> rememberCorrection(CorrectionAttempt attempt) async {
    recovery[attempt.item.lineId!] = attempt;
  }

  @override
  Future<void> clearCorrection(String lineId, String requestId) async {
    if (recovery[lineId]?.requestId == requestId) recovery.remove(lineId);
  }

  @override
  Future<Map<String, dynamic>> correctionStatus(
    String lineId,
    String requestId,
  ) async => {'state': 'unconfirmed'};
  @override
  Future<Map<String, dynamic>> correctionHistory(
    String lineId, {
    int? before,
  }) async => {'entries': [], 'next_before': null};
  final events = StreamController<MonitorSignal>.broadcast();
  List<MonitorBranch> branches = sampleBranches;
  List<MonitorItem> products = [
    const MonitorItem(
      code: '001',
      name: 'PANADOL ULTRA SOFTGEL CAPSULES 20 S',
      category: 'Medicine',
      supplier: 'AHMED KHALIL AL BAKER',
      lineId: 'line-1',
      revision: 2,
      expected: 3,
      qty: 0,
      status: 'reconciled',
      uploaded: true,
      unreadable: true,
      editable: true,
      preparedBy: 'Hh',
    ),
  ];
  int loads = 0, itemLoads = 0, corrections = 0;
  final loadedDates = <String>[];
  num? correctedQty;
  bool? returned;
  final pending = <String, Completer<MonitorSnapshot>>{};
  Object? error;
  @override
  Future<MonitorSnapshot> load(String date) async {
    loads++;
    loadedDates.add(date);
    if (error != null) throw error!;
    return pending[date]?.future ?? MonitorSnapshot(now, branches);
  }

  @override
  Stream<MonitorSignal> watch(String date) => events.stream;
  @override
  Future<List<MonitorItem>> items(String branch, String date) async {
    itemLoads++;
    return products;
  }

  @override
  Future<Map<String, dynamic>> correct(
    MonitorItem item,
    num qty,
    String outcome,
    bool returned,
    String requestId,
    String note,
  ) async {
    corrections++;
    correctedQty = qty;
    this.returned = returned;
    return {
      'line_id': item.lineId,
      'qty': qty,
      'revision': item.revision + 1,
      'batches': qty > 0
          ? [
              {'batch_no': '0001', 'qty': qty},
            ]
          : [],
    };
  }

  @override
  Future<List<TransferExportRow>> export(
    String branch,
    String date,
    String category,
  ) async => [];
}

void main() {
  test(
    'parallel verification is visible before preparation completion without unlocking export',
    () {
      const section = MonitorSection(
        category: 'General',
        required: 10,
        uploaded: 2,
        verification: {'phase': 'working', 'export_allowed': false},
      );
      expect(section.verificationLabel, 'Verification in progress');
      expect(section.completed, isFalse);
      expect(section.verificationExportAllowed, isFalse);
      expect(section.verificationNeedsReview, isFalse);
    },
  );
  testWidgets(
    '9 PM starts a new cycle after an open branch review closes; midnight does not restart it',
    (tester) async {
      var clock = DateTime.parse('2026-11-27T16:59:59Z');
      final repo = FakeMonitorRepository()..branches = [sampleBranches.first];
      await tester.pumpWidget(
        MaterialApp(
          home: PickingMonitorPage(
            runDate: '2026-11-27',
            repository: repo,
            clock: () => clock,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Review items'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review items'));
      await tester.pumpAndSettle();
      clock = DateTime.parse('2026-11-27T17:00:00Z');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(repo.loadedDates.every((d) => d == '2026-11-27'), true);
      await tester.tap(find.byTooltip('Close branch'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(repo.loadedDates.last, '2026-11-28');
      final count = repo.loads;
      clock = DateTime.parse('2026-11-27T20:00:00Z');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(repo.loadedDates.last, '2026-11-28');
      expect(repo.loads, count + 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'empty uploaded view has a compact summary and one clear action to view the full order',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = FakeMonitorRepository()
        ..products = [
          const MonitorItem(
            code: 'WAIT',
            name: 'PENDING ORDER ITEM',
            category: 'Medicine',
            expected: 5,
          ),
        ];
      final controller = PickingMonitorController(repo);
      await controller.start('2026-11-27');
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
          home: Scaffold(
            body: PickingBranchDialog(
              branchName: sampleBranches.first.branch,
              controller: controller,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Nothing uploaded yet'), findsOneWidget);
      expect(find.text('Order items'), findsOneWidget);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('branch-workspace-content')))
            .height,
        lessThan(700),
      );
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(PickingBranchDialog),
        matchesGoldenFile('goldens/branch_empty_uploaded.png'),
      );
      await tester.tap(find.text('Show all order items'));
      await tester.pumpAndSettle();
      expect(find.text('PENDING ORDER ITEM'), findsOneWidget);
      expect(repo.itemLoads, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );
  test(
    'UAE work cycle changes only at 9 PM and keeps the closing-day order date',
    () {
      expect(
        PickingWorkCycle.at(DateTime.parse('2026-11-27T16:59:59Z')).orderDate,
        '2026-11-27',
      );
      expect(
        PickingWorkCycle.at(DateTime.parse('2026-11-27T17:00:00Z')).orderDate,
        '2026-11-28',
      );
      final night = PickingWorkCycle.at(DateTime.parse('2026-11-27T22:00:00Z'));
      expect(night.orderDate, '2026-11-28');
      expect(night.startUtc, DateTime.parse('2026-11-27T17:00:00Z'));
      expect(night.endUtc, DateTime.parse('2026-11-28T17:00:00Z'));
      expect(
        PickingWorkCycle.at(
          DateTime.parse('2026-12-31T21:00:00+04:00'),
        ).orderDate,
        '2027-01-01',
      );
    },
  );
  testWidgets(
    '3D cards lift in isolation, return smoothly and respect reduced motion',
    (tester) async {
      Widget surface(bool reduced) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: const Scaffold(
            body: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 200,
                    height: 120,
                    child: PickingDepthSurface(
                      identity: 'one',
                      color: Colors.blue,
                      child: Center(child: Text('First')),
                    ),
                  ),
                  SizedBox(width: 20),
                  SizedBox(
                    width: 200,
                    height: 120,
                    child: PickingDepthSurface(
                      identity: 'two',
                      color: Colors.green,
                      child: Center(child: Text('Second')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(surface(false));
      await tester.pumpAndSettle();
      final neighbor = tester.getTopLeft(find.text('Second'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('First')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Transform>(find.byKey(const ValueKey('depth-one')))
            .transform
            .entry(1, 3),
        lessThan(0),
      );
      expect(tester.getTopLeft(find.text('Second')), neighbor);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Transform>(find.byKey(const ValueKey('depth-one')))
            .transform
            .entry(1, 3),
        0,
      );
      await tester.pumpWidget(surface(true));
      await tester.pumpAndSettle();
      await mouse.moveTo(tester.getCenter(find.text('First')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Transform>(find.byKey(const ValueKey('depth-one')))
            .transform
            .entry(1, 3),
        0,
      );
      await mouse.removePointer();
    },
  );
  test(
    'distinct status colors and section completeness including single-section branches',
    () {
      expect(sampleBranches.map((b) => b.status), [
        PreparationStatus.working,
        PreparationStatus.completed,
        PreparationStatus.partiallyCompleted,
        PreparationStatus.paused,
        PreparationStatus.notStarted,
      ]);
      expect(sampleBranches[3].disconnected, true);
      expect(sampleBranches[2].canExport('General'), true);
      expect(sampleBranches[2].canExport('Both'), false);
      expect(
        MonitorBranch('Single', [
          section('Medicine', uploaded: 10),
          section('General', required: 0),
        ]).canExport('Both'),
        true,
      );
      expect(
        MonitorBranch('Empty', [section('Medicine', required: 0)]).status,
        PreparationStatus.notStarted,
      );
      StoreBranchIdentityRegistry.groups.value = {'AYLA BRANCH': '71'};
      expect(sampleBranches[1].displayName, '71 Ayla Branch');
      expect(sampleBranches[0].displayName, 'Damac Hills - DXB');
      StoreBranchIdentityRegistry.groups.value = {};
    },
  );
  test(
    'web writer preserves the same ERP parts and combines both sections without adding columns',
    () {
      final original = File(
        'assets/templates/TransferItemsPage.xlsx',
      ).readAsBytesSync();
      final bytes = PickingTransferWorkbook.encodeTemplate(original, [
        const TransferExportRow(
          itemCode: '0001',
          quantity: 2,
          description: 'Medicine',
          batchNo: '001',
          expiryDate: null,
          batchQty: 2,
        ),
        const TransferExportRow(
          itemCode: '0002',
          quantity: 3,
          description: 'General',
          batchNo: '',
          expiryDate: null,
          batchQty: 3,
        ),
      ]);
      final z = ZipDecoder().decodeBytes(bytes),
          source = ZipDecoder().decodeBytes(original);
      for (final f in source.files.where(
        (f) => f.name != 'xl/worksheets/sheet1.xml',
      )) {
        expect(z.findFile(f.name)!.content, f.content);
      }
      expect(
        original,
        File(
          'mobile_order_picking/assets/TransferItemsPage.xlsx',
        ).readAsBytesSync(),
      );
    },
  );
  test(
    'late old-date reads cannot replace a newer date; authorization denial hides cached summaries',
    () async {
      final repo = FakeMonitorRepository()..pending['old'] = Completer();
      final c = PickingMonitorController(repo);
      unawaited(c.start('old'));
      await Future<void>.delayed(Duration.zero);
      await c.start('new');
      repo.pending['old']!.complete(MonitorSnapshot(now, []));
      await Future<void>.delayed(Duration.zero);
      expect(c.branches.length, 5);
      expect(c.date, 'new');
      repo.error = const PostgrestException(message: 'Inactive', code: '42501');
      await c.refresh();
      expect(c.branches, isEmpty);
      c.dispose();
    },
  );
  testWidgets(
    'live event bursts coalesce and products are never polled; hidden monitoring stops expiry work',
    (tester) async {
      final repo = FakeMonitorRepository(),
          c = PickingMonitorController(FakeMonitorRepository());
      c.dispose();
      final controller = PickingMonitorController(repo);
      await controller.start('2026-11-27');
      for (var i = 0; i < 20; i++) {
        repo.events.add(const MonitorSignal(refresh: true));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(repo.loads, 2);
      expect(repo.itemLoads, 0);
      controller.foreground(false);
      repo.events.add(const MonitorSignal(refresh: true));
      await tester.pump();
      await tester.pump(const Duration(minutes: 3));
      expect(repo.loads, 2);
      controller.dispose();
    },
  );
  testWidgets(
    'desktop monitor shows all statuses, searches displayed 71 names and opens uploaded review',
    (tester) async {
      tester.view.physicalSize = const Size(1460, 1220);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = FakeMonitorRepository();
      StoreBranchIdentityRegistry.groups.value = {'AYLA BRANCH': '71'};
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
          home: PickingMonitorPage(
            runDate: '2026-11-27',
            repository: repo,
            clock: () => now,
          ),
        ),
      );
      await tester.pumpAndSettle();
      repo.events.add(const MonitorSignal(connected: true));
      await tester.pumpAndSettle();
      expect(find.text('71 Ayla Branch'), findsOneWidget);
      expect(find.text('Connection lost'), findsOneWidget);
      expect(find.text('Partial Medicine'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('picking-metric-paused-scale')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('picking-metric-openedOnly-scale')),
        findsNothing,
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('picking-header-metadata')))
            .bottom,
        lessThan(tester.getRect(find.text('All Branches')).top),
      );
      final fullyScanned = tester.getRect(
        find.byKey(const ValueKey('Ayla Branch')),
      );
      final partlyScanned = tester.getRect(
        find.byKey(const ValueKey('OASIS Alain')),
      );
      final notScanned = tester.getRect(
        find.byKey(const ValueKey('Damac Hills - DXB')),
      );
      expect(fullyScanned.left, lessThan(partlyScanned.left));
      expect(partlyScanned.left, lessThan(notScanned.left));
      expect(fullyScanned.top, partlyScanned.top);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(PickingMonitorPage),
        matchesGoldenFile('goldens/monitor_desktop.png'),
      );
      await tester.enterText(find.byType(TextField).first, '71 Ayla');
      await tester.pumpAndSettle();
      expect(find.text('Damac Hills - DXB'), findsNothing);
      await tester.tap(find.text('All Branches'));
      await tester.pumpAndSettle();
      expect(find.text('Damac Hills - DXB'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '',
      );
      await tester.enterText(find.byType(TextField).first, '71 Ayla');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review items').first);
      await tester.pumpAndSettle();
      expect(find.text('PANADOL ULTRA SOFTGEL CAPSULES 20 S'), findsOneWidget);
      expect(repo.itemLoads, 1);
      expect(find.text('Barcode unreadable'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(PickingBranchDialog),
        matchesGoldenFile('goldens/branch_review_desktop.png'),
      );
      await tester.tap(find.byKey(const ValueKey('review-001')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('store-correct-qty')))
            .controller!
            .text,
        '',
      );
      await tester.enterText(
        find.byKey(const ValueKey('store-correct-qty')),
        '2',
      );
      await tester.tap(find.byKey(const ValueKey('store-save-qty')));
      await tester.pumpAndSettle();
      expect(repo.corrections, 1);
      expect(repo.correctedQty, 2);
      expect(find.text('Additional units to take'), findsOneWidget);
      expect(find.text('0001'), findsWidgets);
      await expectLater(
        find.byType(Dialog).last,
        matchesGoldenFile('goldens/manual_qty_saved.png'),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      StoreBranchIdentityRegistry.groups.value = {};
    },
  );
  testWidgets(
    'narrow layout fits and Store can lower Qty without claiming physical return',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = FakeMonitorRepository()
        ..branches = [sampleBranches[0]]
        ..products = [
          const MonitorItem(
            code: '001',
            name: 'EXAMPLE PREPARED ITEM',
            category: 'Medicine',
            lineId: 'line-1',
            revision: 3,
            expected: 5,
            qty: 4,
            status: 'submitted',
            uploaded: true,
            editable: true,
            preparedBy: 'Hh',
            batches: [
              {'batch_no': '0001', 'qty': 4},
            ],
          ),
        ];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
          home: PickingMonitorPage(
            runDate: '2026-11-27',
            repository: repo,
            clock: () => now,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Review items'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review items'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(PickingBranchDialog),
        matchesGoldenFile('goldens/branch_review_mobile.png'),
      );
      await tester.tap(find.byKey(const ValueKey('review-001')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('store-correct-qty')),
        '2',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('store-save-qty')));
      await tester.tap(find.byKey(const ValueKey('store-save-qty')));
      await tester.pumpAndSettle();
      expect(repo.corrections, 1);
      expect(
        find.text('I returned the removed units to the shelf.'),
        findsNothing,
      );
      expect(repo.returned, false);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
