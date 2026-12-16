import 'dart:async';
import 'dart:convert';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/verification_review.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_branch_dialog.dart';
import 'picking_monitor_test.dart' as fixtures;

class ReviewRepository implements VerificationReviewRepository {
  @override
  String get verificationAccount => 'review-account';
  bool loseReply = true;
  bool reject = false;
  num preparedQty = 2;
  num? expectedQty = 4;
  int reads = 0;
  int revision = 3;
  final writes = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> verificationReview(
    Map<String, dynamic> p,
  ) async {
    if (p['p_action'] == 'read') {
      reads++;
      return {
        'phase': 'completed',
        'review': 'pending',
        'revision': revision,
        'hash': 'hash-a',
        'verifier': 'Independent verifier',
        'completed_at': '2026-12-10T07:00:00Z',
        'source_changed': false,
        'items': [
          {
            'item_code': 'P1',
            'description': 'Product one',
            'qty': preparedQty,
            'expected_qty': expectedQty,
            'prepared_by': 'Demo Preparation',
          },
        ],
        'counts': [
          {'item_code': 'P1', 'qty': 1},
        ],
      };
    }
    writes.add(Map<String, dynamic>.from(p));
    if (reject) {
      throw const PostgrestException(
        message: 'Results changed.',
        code: 'PT409',
      );
    }
    if (loseReply) {
      loseReply = false;
      throw TimeoutException('reply lost');
    }
    return {'received': true};
  }
}

class GuidedReviewRepository extends fixtures.FakeMonitorRepository
    implements VerificationReviewRepository {
  final review = ReviewRepository()..loseReply = false;
  GuidedReviewRepository() {
    branches = [
      const MonitorBranch('SPANISH', [
        MonitorSection(
          category: 'General',
          required: 1,
          uploaded: 1,
          verification: {
            'phase': 'completed',
            'review': 'pending',
            'export_allowed': false,
          },
        ),
        MonitorSection(category: 'Medicine', required: 1),
      ]),
    ];
  }
  @override
  String get verificationAccount => review.verificationAccount;
  @override
  Future<Map<String, dynamic>> verificationReview(
    Map<String, dynamic> payload,
  ) async {
    final result = await review.verificationReview(payload);
    if (payload['p_action'] == 'approve') {
      branches = [
        const MonitorBranch('SPANISH', [
          MonitorSection(
            category: 'General',
            required: 1,
            uploaded: 1,
            verification: {
              'phase': 'completed',
              'review': 'approved',
              'export_allowed': true,
            },
          ),
          MonitorSection(category: 'Medicine', required: 1),
        ]),
      ];
    }
    return result;
  }
}

class PreparationIssueReviewRepository extends ReviewRepository {
  bool found = false;
  @override
  Future<Map<String, dynamic>> verificationReview(
    Map<String, dynamic> p,
  ) async {
    final result = await super.verificationReview(p);
    if (p['p_action'] != 'read') return result;
    return {
      ...result,
      // A legacy automatic match must not hide zero/zero preparation issues.
      'review': 'matched',
      'items': [
        {
          'item_code': 'OK',
          'description': 'Matched product',
          'qty': 1,
          'expected_qty': 1,
        },
        {
          'item_code': 'UNREAD',
          'description': 'Unreadable product',
          'expected_qty': 3,
          'qty': 0,
          'barcode_unreadable': true,
          'prepared_by': 'Demo Preparation',
        },
        {
          'item_code': 'MISSING',
          'description': 'Missing product',
          'expected_qty': 2,
          'qty': found ? 2 : 0,
          'not_found': !found,
          'prepared_by': 'Demo Preparation',
        },
      ],
      'counts': [
        {'item_code': 'OK', 'qty': 1},
      ],
    };
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StoreBranchIdentityRegistry.groups.value = const {};
  });
  tearDown(() => StoreBranchIdentityRegistry.groups.value = const {});
  testWidgets(
    'order reference preserves zero, fractions and unavailable values without extra requests',
    (t) async {
      for (final entry in <num?, String>{
        null: 'Not available',
        0: '0',
        2.5: '2.5',
      }.entries) {
        final repo = ReviewRepository()..expectedQty = entry.key;
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VerificationReviewDialog(
                repository: repo,
                branch: 'SAMA',
                date: '2026-12-14',
                category: 'Medicine',
                onCorrect: (_) async {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('review-order-P1')),
            matching: find.text(entry.value),
          ),
          findsOneWidget,
        );
        expect(repo.reads, 1);
        expect(repo.writes, isEmpty);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      }
    },
  );
  testWidgets(
    'zero/zero missing and unreadable results stay visible and need explicit review',
    (t) async {
      t.view.physicalSize = const Size(1200, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = PreparationIssueReviewRepository()..loseReply = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VerificationReviewDialog(
              repository: repo,
              branch: 'SAMA',
              date: '2026-12-14',
              category: 'Medicine',
              onCorrect: (_) async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Excel locked: Store review required'), findsOneWidget);
      expect(find.text('Not found by preparer'), findsOneWidget);
      expect(find.text('Barcode unreadable by preparer'), findsOneWidget);
      expect(find.text('Matched product'), findsNothing);
      for (final code in ['UNREAD', 'MISSING']) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('review-prepared-$code')),
            matching: find.text('0'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(ValueKey('review-scanned-$code')),
            matching: find.text('0'),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('review-order-MISSING')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('review-order-UNREAD')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      expect(
        t.getTopLeft(find.text('Missing product')).dy,
        lessThan(t.getTopLeft(find.text('Unreadable product')).dy),
      );
      expect(repo.writes, isEmpty);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/preparation_issues_review.png'),
      );
      final approve = find.widgetWithText(
        FilledButton,
        'Approve & unlock Medicine Excel',
      );
      expect(t.widget<FilledButton>(approve).onPressed, isNull);
      await t.enterText(
        find.byType(TextField),
        'Checked shelf: both products unavailable.',
      );
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await t.ensureVisible(approve);
      await t.tap(approve);
      await t.pumpAndSettle();
      expect(repo.writes.single['p_action'], 'approve');
      expect(t.takeException(), isNull);
    },
  );
  test(
    'missing preparation result has explicit monitor status after scanning',
    () {
      const section = MonitorSection(
        category: 'General',
        required: 1,
        uploaded: 1,
        missing: 1,
        verification: {
          'phase': 'completed',
          'review': 'pending',
          'export_allowed': false,
        },
      );
      expect(section.verificationNeedsReview, true);
      expect(section.verificationLabel, '1 Not found · Review');
      expect(MonitorBranch('SAMA', [section]).canExport('General'), false);
    },
  );
  testWidgets(
    'empty section keeps its action visible below verification controls at short desktop heights',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1223, 900);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = GuidedReviewRepository()
        ..products = [
          const MonitorItem(
            code: 'WAIT',
            name: 'UNUPLOADED MEDICINE',
            category: 'Medicine',
            expected: 1,
          ),
        ];
      final controller = PickingMonitorController(repo);
      await controller.start('2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickingBranchDialog(
              branchName: 'SPANISH',
              controller: controller,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Medicine'));
      await t.pumpAndSettle();
      for (final height in [900.0, 720.0, 637.0, 540.0, 480.0]) {
        t.view.physicalSize = Size(1223, height);
        await t.pumpAndSettle();
        await t.ensureVisible(find.text('Show all order items'));
        await t.pumpAndSettle();
        final action = t.getRect(find.text('Show all order items'));
        expect(action.top, greaterThanOrEqualTo(0));
        expect(action.bottom, lessThan(height));
        expect(t.takeException(), isNull);
      }
      await t.tap(find.text('Show all order items'));
      await t.pumpAndSettle();
      expect(find.text('UNUPLOADED MEDICINE'), findsOneWidget);
      expect(repo.itemLoads, 1);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      controller.dispose();
      await repo.events.close();
    },
  );
  test('upload completion alone cannot enable any export', () {
    const unverified = MonitorSection(
      category: 'Medicine',
      required: 2,
      uploaded: 2,
    );
    const verified = MonitorSection(
      category: 'General',
      required: 2,
      uploaded: 2,
      verification: {'phase': 'completed', 'export_allowed': true},
    );
    final branch = MonitorBranch('SAMA', [unverified, verified]);
    expect(branch.canExport('Medicine'), false);
    expect(branch.canExport('General'), true);
    expect(branch.canExport('Both'), false);
    expect(branch.scanningCompleted, false);
  });
  testWidgets(
    'Store compares differences, requires note and confirmation, recovers exact approval after restart',
    (t) async {
      final repo = ReviewRepository();
      Widget page() => MaterialApp(
        home: Scaffold(
          body: VerificationReviewDialog(
            repository: repo,
            branch: 'SAMA',
            date: '2026-12-10',
            category: 'Medicine',
            onCorrect: (_) async {},
          ),
        ),
      );
      await t.pumpWidget(page());
      await t.pumpAndSettle();
      for (final entry in {
        'order': '4',
        'prepared': '2',
        'scanned': '1',
      }.entries) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('review-${entry.key}-P1')),
            matching: find.text(entry.value),
          ),
          findsOneWidget,
        );
      }
      expect(find.text('Prepared by'), findsOneWidget);
      expect(find.text('Demo Preparation'), findsOneWidget);
      expect(find.text('Scanned by'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                'Approve & unlock Medicine Excel',
              ),
            )
            .onPressed,
        isNull,
      );
      await t.enterText(
        find.byType(TextField),
        'Physical stock reviewed. Keeping prepared total.',
      );
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Approve & unlock Medicine Excel'));
      await t.tap(find.text('Approve & unlock Medicine Excel'));
      await t.pumpAndSettle();
      expect(repo.writes.length, 1);
      expect(find.text('Retry saved request'), findsOneWidget);
      final original = jsonEncode(repo.writes.single);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(page());
      await t.pumpAndSettle();
      expect(find.text('Retry saved request'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await t.tap(find.text('Retry saved request'));
      await t.pumpAndSettle();
      expect(repo.writes.length, 2);
      expect(jsonEncode(repo.writes.last), original);
      expect(
        (await SharedPreferences.getInstance()).getKeys().where(
          (k) => k.startsWith('verification-review:'),
        ),
        isEmpty,
      );
    },
  );
  testWidgets(
    'an authoritative stale rejection can refresh without silently making another approval',
    (t) async {
      final repo = ReviewRepository()..reject = true;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VerificationReviewDialog(
              repository: repo,
              branch: 'SAMA',
              date: '2026-12-10',
              category: 'Medicine',
              onCorrect: (_) async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Reviewed physical stock.');
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Approve & unlock Medicine Excel'));
      await t.tap(find.text('Approve & unlock Medicine Excel'));
      await t.pumpAndSettle();
      expect(find.text('Refresh rejected review'), findsOneWidget);
      expect(repo.writes.length, 1);
      await t.tap(find.text('Refresh rejected review'));
      await t.pumpAndSettle();
      for (final entry in {
        'order': '4',
        'prepared': '2',
        'scanned': '1',
      }.entries) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('review-${entry.key}-P1')),
            matching: find.text(entry.value),
          ),
          findsOneWidget,
        );
      }
      expect(repo.writes.length, 1);
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        false,
      );
    },
  );
  testWidgets(
    'Store warning opens the correct scan review and approval unlocks only its section',
    (t) async {
      t.view.physicalSize = const Size(1280, 960);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = GuidedReviewRepository();
      await t.pumpWidget(
        MaterialApp(
          home: PickingMonitorPage(
            runDate: '2026-11-27',
            repository: repo,
            clock: () => fixtures.now,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('1 section(s) need scan review'), findsOneWidget);
      expect(repo.itemLoads, 0);
      expect(repo.branches.single.canExport('General'), false);
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, -350));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Review scan differences'));
      await t.tap(find.text('Review scan differences'));
      await t.pumpAndSettle();
      expect(find.text('General scan review'), findsOneWidget);
      expect(find.text('Excel locked: Store review required'), findsOneWidget);
      expect(find.text('Difference: -1 BOX'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/store_scan_review.png'),
      );
      expect(repo.review.writes, isEmpty);
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.enterText(
        find.widgetWithText(TextField, 'Review and approval note'),
        'Physical stock checked. Prepared Qty is correct.',
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Approve & unlock General Excel'));
      await t.tap(find.text('Approve & unlock General Excel'));
      await t.pumpAndSettle();
      expect(repo.review.writes.single['p_category'], 'General');
      expect(repo.branches.single.canExport('General'), true);
      expect(repo.branches.single.canExport('Medicine'), false);
      expect(repo.branches.single.canExport('Both'), false);
      expect(
        find.text('General approved. Excel is ready for this section.'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await repo.events.close();
    },
  );
  testWidgets(
    'a correction requires fresh confirmation and review remains usable on a narrow screen',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = ReviewRepository()..loseReply = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VerificationReviewDialog(
              repository: repo,
              branch: 'SPANISH',
              date: '2026-12-10',
              category: 'General',
              onCorrect: (_) async {
                repo.preparedQty = 1;
                repo.revision++;
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      StoreBranchIdentityRegistry.groups.value = const {'SPANISH': '71'};
      await t.pumpAndSettle();
      expect(find.text('71 SPANISH'), findsOneWidget);
      expect(repo.reads, 1);
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        true,
      );
      await t.ensureVisible(find.text('Review Qty'));
      await t.tap(find.text('Review Qty'));
      await t.pumpAndSettle();
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        false,
      );
      expect(repo.writes, isEmpty);
      expect(
        find.text('No differences or preparation issues.'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );
}
