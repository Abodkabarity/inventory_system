import 'dart:async';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/correction_attempt.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/correction_recovery_store.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/correction_save_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_branch_dialog.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_correction_history_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository;

class RecoveryRepository extends FakeMonitorRepository {
  final historyCursors = <int?>[];
  @override
  Future<Map<String, dynamic>> correctionHistory(
    String lineId, {
    int? before,
  }) async {
    historyCursors.add(before);
    return {
      'entries': [
        {
          'id': before == null ? 5 : 4,
          'at': '2026-11-27T10:30:00Z',
          'actor': 'Store Reviewer',
          'before_qty': before == null ? 1 : 0,
          'after_qty': before == null ? 2 : 1,
          'before_outcome': 'Prepared',
          'after_outcome': 'Prepared',
          'before_batches': [],
          'after_batches': [
            {'batch_no': '0001', 'qty': before == null ? 2 : 1},
          ],
          'note': 'Store Reviewer: Found on shelf',
        },
      ],
      'next_before': before == null ? 5 : null,
    };
  }

  bool loseReply = false,
      offline = false,
      persistFails = false,
      cleanupFails = false,
      newer = false;
  Object? rejection;
  Object? statusError;
  Map<String, dynamic>? saved;
  final payloads = <List<Object?>>[];
  Completer<void>? waitFor;
  @override
  Future<void> rememberCorrection(CorrectionAttempt attempt) async {
    if (persistFails) throw StateError('Storage unavailable');
    await super.rememberCorrection(attempt);
  }

  @override
  Future<void> clearCorrection(String lineId, String requestId) async {
    if (cleanupFails) throw StateError('Storage unavailable');
    await super.clearCorrection(lineId, requestId);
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
    payloads.add([
      item.lineId,
      item.revision,
      qty,
      outcome,
      returned,
      requestId,
      note,
    ]);
    if (waitFor != null) await waitFor!.future;
    if (rejection != null) throw rejection!;
    saved = await super.correct(item, qty, outcome, returned, requestId, note);
    if (loseReply) throw TimeoutException('Reply lost');
    return saved!;
  }

  @override
  Future<Map<String, dynamic>> correctionStatus(
    String lineId,
    String requestId,
  ) async {
    if (statusError != null) throw statusError!;
    if (offline) throw TimeoutException('Offline');
    return saved == null
        ? {'state': 'unconfirmed'}
        : {'state': 'saved', 'response': saved, 'superseded': newer};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'uncertain dialog freezes inputs and restores the same save on reopen',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = RecoveryRepository()
        ..loseReply = true
        ..offline = true;
      final monitor = PickingMonitorController(r);
      await monitor.start('2026-11-27');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickingBranchDialog(
              branchName: r.branches.first.branch,
              controller: monitor,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('review-001')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('store-correct-qty')),
        '2',
      );
      await tester.tap(find.byKey(const ValueKey('store-save-qty')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('store-correct-qty')))
            .enabled,
        false,
      );
      expect(find.text('Retry same save'), findsOneWidget);
      expect(r.payloads.length, 1);
      await expectLater(
        find.byType(Dialog).last,
        matchesGoldenFile('goldens/save_uncertain.png'),
      );
      await tester.tap(find.byIcon(Icons.close).last);
      await tester.pumpAndSettle();
      r.offline = false;
      r.newer = true;
      await tester.tap(find.byKey(const ValueKey('review-001')));
      await tester.pumpAndSettle();
      expect(find.text('Saved · Prepared Qty 2'), findsOneWidget);
      expect(find.text('Additional units to take'), findsNothing);
      expect(find.textContaining('A newer update exists'), findsOneWidget);
      expect(r.payloads.length, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      monitor.dispose();
    },
  );
  testWidgets(
    'history is read only, paged on demand and fits a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = RecoveryRepository();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: Scaffold(
            body: PickingCorrectionHistoryDialog(
              item: r.products.first,
              branch: 'Damac Hills - DXB',
              repository: r,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(r.historyCursors, [null]);
      expect(find.text('Store Reviewer'), findsOneWidget);
      expect(find.text('27 Nov 2026 · 2:30 PM UAE'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('Earlier corrections'));
      await tester.pumpAndSettle();
      expect(r.historyCursors, [null, 5]);
      expect(find.text('Store Reviewer'), findsNWidgets(2));
      expect(r.payloads, isEmpty);
      expect(find.text('Earlier corrections'), findsNothing);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(Dialog),
        matchesGoldenFile('goldens/correction_history_mobile.png'),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
  test(
    'lost response is recovered by a read with no second allocation',
    () async {
      final r = RecoveryRepository()..loseReply = true;
      final c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      await c.save(2, 'prepared', false, 'Found on shelf');
      expect(c.receipt?['qty'], 2);
      expect(c.uncertain, false);
      expect(r.payloads.length, 1);
      expect(r.recovery, isEmpty);
      c.dispose();
    },
  );
  test(
    'uncertain save remains frozen and exact retry checks for newer changes',
    () async {
      final r = RecoveryRepository()
        ..loseReply = true
        ..offline = true;
      final c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      await c.save(2, 'prepared', false, 'Original note');
      expect(c.uncertain, true);
      expect(c.locked, true);
      await c.save(3, 'prepared', false, 'Changed note');
      expect(r.payloads.length, 1);
      r.offline = false;
      r.loseReply = false;
      r.newer = true;
      await c.retry();
      expect(r.payloads.length, 2);
      expect(r.payloads[1], r.payloads[0]);
      expect(c.superseded, true);
      expect(c.receipt?['qty'], 2);
      c.dispose();
    },
  );
  test(
    'reopening restores a pending save and checks it without writing',
    () async {
      final r = RecoveryRepository()
        ..loseReply = true
        ..offline = true;
      var c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      await c.save(2, 'prepared', false, 'Resume me');
      c.dispose();
      r.offline = false;
      r.newer = true;
      c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      expect(c.attempt?.note, 'Resume me');
      expect(c.superseded, true);
      expect(c.receipt?['qty'], 2);
      expect(r.payloads.length, 1);
      c.dispose();
    },
  );
  test(
    'access revoked before retry cannot erase an earlier uncertain receipt',
    () async {
      final r = RecoveryRepository()
        ..loseReply = true
        ..offline = true;
      final c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      await c.save(2, 'prepared', false, '');
      r.offline = false;
      r.rejection = const PostgrestException(
        message: 'Access revoked',
        code: '42501',
      );
      r.statusError = r.rejection;
      await c.retry();
      expect(c.uncertain, true);
      expect(r.recovery, isNotEmpty);
      expect(c.receipt, isNull);
      r.rejection = null;
      r.statusError = null;
      await c.check();
      expect(c.receipt?['qty'], 2);
      expect(r.recovery, isEmpty);
      c.dispose();
    },
  );
  test(
    'failed persistence prevents the write; cleanup failure cannot hide a committed receipt',
    () async {
      final r = RecoveryRepository()..persistFails = true;
      var c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      await c.save(2, 'prepared', false, '');
      expect(r.payloads, isEmpty);
      expect(c.receipt, isNull);
      expect(c.locked, false);
      c.dispose();
      r.persistFails = false;
      r.cleanupFails = true;
      c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      await c.save(2, 'prepared', false, '');
      expect(c.receipt?['qty'], 2);
      expect(r.recovery, isNotEmpty);
      c.dispose();
    },
  );
  test(
    'concurrent clicks do not duplicate writes and server conflicts require refresh',
    () async {
      final r = RecoveryRepository()..waitFor = Completer<void>();
      final c = CorrectionSaveController(r, r.products.first);
      await c.initialize();
      final first = c.save(2, 'prepared', false, '');
      await Future<void>.delayed(Duration.zero);
      await c.save(2, 'prepared', false, '');
      expect(r.payloads.length, 1);
      r.waitFor!.complete();
      await first;
      c.dispose();
      final denied = RecoveryRepository()
        ..rejection = const PostgrestException(
          message: 'Changed',
          code: 'PT409',
        );
      final d = CorrectionSaveController(denied, denied.products.first);
      await d.initialize();
      await d.save(2, 'prepared', false, '');
      expect(d.conflict, true);
      expect(d.receipt, isNull);
      expect(d.uncertain, false);
      expect(denied.recovery, isEmpty);
      await d.retry();
      expect(denied.payloads.length, 1);
      d.dispose();
    },
  );
  test(
    'durable attempts are isolated by account and request; blank batches survive serialization',
    () async {
      SharedPreferences.setMockInitialValues({});
      var uid = 'account-a';
      final store = CorrectionRecoveryStore(() => uid);
      const item = MonitorItem(
        code: '01',
        name: 'Item',
        category: 'Medicine',
        lineId: 'line',
        revision: 2,
        expected: 5,
        qty: 1,
        batches: [
          {'batch_no': '', 'qty': 1},
        ],
      );
      final one = CorrectionAttempt(
        requestId: 'request-1',
        item: item,
        qty: 2,
        outcome: 'prepared',
        returned: false,
        note: 'First',
        createdAt: DateTime.utc(2026, 11, 27, 10),
      );
      final two = CorrectionAttempt(
        requestId: 'request-2',
        item: item,
        qty: 3,
        outcome: 'prepared',
        returned: false,
        note: 'Second',
        createdAt: DateTime.utc(2026, 11, 27, 11),
      );
      await store.remember(one);
      await store.remember(two);
      expect((await store.pending('line'))?.requestId, 'request-1');
      uid = 'account-b';
      expect(await store.pending('line'), isNull);
      uid = 'account-a';
      await store.clear('line', 'request-1');
      final remaining = await store.pending('line');
      expect(remaining?.requestId, 'request-2');
      expect(remaining?.item.batches.single['batch_no'], '');
      expect(remaining?.item.revision, 2);
    },
  );
  test(
    'opened only is distinct from paused; uploaded work remains partial',
    () {
      const opened = MonitorSection(
        category: 'Medicine',
        required: 10,
        started: true,
      );
      const paused = MonitorSection(
        category: 'Medicine',
        required: 10,
        started: true,
        workStarted: true,
      );
      expect(opened.label, 'Opened only');
      expect(MonitorBranch('A', [opened]).status, PreparationStatus.openedOnly);
      expect(paused.label, 'Paused');
      expect(MonitorBranch('A', [paused]).status, PreparationStatus.paused);
      expect(
        const MonitorSection(
          category: 'Medicine',
          required: 10,
          uploaded: 1,
        ).label,
        'Partial Medicine',
      );
    },
  );
}
