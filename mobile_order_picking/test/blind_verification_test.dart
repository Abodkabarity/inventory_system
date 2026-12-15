import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'package:mobile_order_picking/verification/work_mode_page.dart';

class Gateway implements VerificationGateway {
  @override
  String account = 'account-a';
  bool offline = false, lostReply = false, conflict = false;
  bool lostLeaveReply = false;
  bool preparationComplete = true;
  bool rejectEarlyFinish = false;
  bool rejectCount = false, includeLimits = true;
  num countLimit = 100;
  num? preparedQty;
  String get preparationVersion =>
      'ref:${preparedQty ?? countLimit}:$preparationComplete';
  Map<String, dynamic> get comparison => {
    'preparation_complete': preparationComplete,
    'preparation_version': preparationVersion,
    'prepared_counts': preparationComplete
        ? {for (var i = 1; i <= 5; i++) 'P$i': preparedQty ?? countLimit}
        : null,
  };
  List<Map<String, dynamic>> savedCounts = [];
  List<Map<String, dynamic>> branches = [];
  final calls = <Map<String, dynamic>>[];
  final events = StreamController<void>.broadcast();
  @override
  Stream<void> watch(String date) => events.stream;
  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> params) async {
    calls.add({'name': name, ...params});
    if (offline) throw TimeoutException('offline');
    if (name == 'mobile_verify_directory') {
      return {'movement_date': '2026-12-10', 'branches': branches};
    }
    if (conflict) {
      throw const PostgrestException(
        message: 'Ownership changed.',
        code: 'PT409',
      );
    }
    if (params['p_action'] == 'limits') {
      return {
        'count_limits': {for (var i = 1; i <= 5; i++) 'P$i': countLimit},
        ...comparison,
      };
    }
    if (rejectCount && ['finish', 'leave'].contains(params['p_action'])) {
      throw const PostgrestException(
        message: VerificationCountError.invalidQuantity,
        code: 'PT422',
      );
    }
    if (params['p_action'] == 'finish' && rejectEarlyFinish) {
      throw const PostgrestException(
        message: 'Preparation is still in progress.',
        code: 'PT425',
      );
    }
    if (params['p_action'] == 'claim') {
      return {
        'branch': 'SAMA',
        'movement_date': '2026-12-10',
        'category': 'General',
        'verifier': params['p_verifier'],
        'phase': 'working',
        'claim_id': 'claim-a',
        ...comparison,
        'generation': 1,
        'revision': 1,
        if (includeLimits)
          'count_limits': {for (var i = 1; i <= 5; i++) 'P$i': countLimit},
        'counts': savedCounts
            .map((row) => Map<String, dynamic>.from(row))
            .toList(),
        'catalog': [
          for (var i = 1; i <= 5; i++)
            {
              'item_code': 'P$i',
              'name': 'Product $i',
              'barcodes': ['000$i'],
            },
        ],
      };
    }
    if (params['p_action'] == 'leave') {
      savedCounts = List<Map<String, dynamic>>.from(params['p_counts'] as List);
      if (lostLeaveReply) {
        lostLeaveReply = false;
        throw TimeoutException('lost leave reply');
      }
    }
    if (params['p_action'] == 'finish' && lostReply) {
      lostReply = false;
      throw TimeoutException('lost reply');
    }
    return {
      'received': true,
      ...comparison,
      'phase': params['p_action'] == 'finish' ? 'completed' : 'working',
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'five offline products make no scan RPC, own totals persist, frozen finish survives lost reply/restart',
    () async {
      final g = Gateway();
      var c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', 'Verifier');
      final initial = g.calls.length;
      g.offline = true;
      for (var i = 1; i <= 5; i++) {
        await c.record(c.lookup('000$i').single, '000$i', i);
      }
      expect(g.calls.length, initial);
      expect(c.counts.length, 5);
      await c.record(c.lookup('0001').single, '0001', 2);
      expect(c.quantity('P1'), 3);
      final stored = (await SharedPreferences.getInstance()).getString(
        'blind-verification-v1:account-a',
      )!;
      expect(stored, isNot(contains('expected_qty')));
      expect(stored, isNot(contains('prepared_qty')));
      c.dispose();
      c = VerificationController(g, '2026-12-10');
      await c.start();
      expect(c.quantity('P1'), 3);
      g.offline = false;
      g.lostReply = true;
      await expectLater(c.synchronize(), throwsA(isA<TimeoutException>()));
      expect(c.uncertain, true);
      final frozen = jsonEncode(c.workspace!['pending']);
      await expectLater(
        c.record(c.products.first, '0001', 1),
        throwsStateError,
      );
      await expectLater(c.removeCount('P1'), throwsStateError);
      expect(c.quantity('P1'), 3);
      c.dispose();
      c = VerificationController(g, '2026-12-10');
      await c.start();
      expect(jsonEncode(c.workspace!['pending']), frozen);
      await c.synchronize();
      expect(c.hasWork, false);
      final sent = g.calls.where((r) => r['p_action'] == 'finish').toList();
      expect(sent.length, 2);
      expect(sent.first, sent.last);
      c.dispose();
      await g.events.close();
    },
  );
  test('authoritative handoff prevents further local edits', () async {
    final g = Gateway();
    final c = VerificationController(g, '2026-12-10');
    await c.start();
    await c.acquire('SAMA', 'General', 'Verifier');
    g.conflict = true;
    await c.heartbeat();
    expect(c.fenced, true);
    await expectLater(c.record(c.products.first, '0001', 1), throwsStateError);
    await expectLater(c.removeCount('P1'), throwsStateError);
    expect(c.hasWork, true);
    c.dispose();
    await g.events.close();
  });
  testWidgets(
    'blind camera opens a blank count and unknown scan cannot open Qty',
    (t) async {
      final g = Gateway()..countLimit = 2;
      final c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', 'Verifier');
      c.dispose();
      final screenController = VerificationController(g, '2026-12-10');
      late ValueChanged<List<String>> detect;
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(
            onHome: () {},
            controller: screenController,
            cameraBuilder: (d) {
              detect = d;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('Scan product'));
      await t.pumpAndSettle();
      detect(['WRONG']);
      await t.pumpAndSettle();
      expect(
        find.text(
          "This product is not in this branch's order. Please check the product.",
        ),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      expect(
        t.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      final ok = t.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'OK'),
      );
      expect(ok.style!.foregroundColor!.resolve({}), Colors.white);
      final beforeMismatch = g.calls.length;
      detect(['OTHER']);
      detect(['0001']);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(g.calls.length, beforeMismatch);
      expect(screenController.counts, isEmpty);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(find.byType(BlindScannerPage), findsOneWidget);
      detect(['0001']);
      await t.pumpAndSettle();
      expect(find.byType(BlindScannerPage), findsNothing);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
      expect(find.textContaining('Required'), findsNothing);
      expect(find.textContaining('Prepared:'), findsNothing);
      await t.enterText(find.byType(TextField), '2');
      await t.tap(find.text('Save count'));
      await t.pumpAndSettle();
      expect(screenController.quantity('P1'), 2);
      expect(find.byType(BlindScannerPage), findsNothing);
      await t.tap(find.text('Scan product'));
      await t.pumpAndSettle();
      expect(find.byType(BlindScannerPage), findsOneWidget);
      detect(['0002']);
      await t.pumpAndSettle();
      expect(find.byType(BlindScannerPage), findsNothing);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(screenController.quantity('P2'), 0);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.text('Count saved on this device.'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets('work mode layout fits a small phone', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var mode = '';
    await t.pumpWidget(
      MaterialApp(
        home: WorkModePage(
          onPrepare: () => mode = 'prepare',
          onVerify: () => mode = 'verify',
          onLogout: () {},
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Verification Scanning'));
    expect(mode, 'verify');
    expect(t.takeException(), isNull);
    await expectLater(
      find.byType(WorkModePage),
      matchesGoldenFile('goldens/verification_work_modes.png'),
    );
  });
  testWidgets(
    'verifier must choose or enter their own name before claiming a section',
    (t) async {
      final g = Gateway()
        ..branches = [
          {
            'branch': 'SAMA',
            'sections': [
              {'category': 'General', 'ready': true, 'phase': 'available'},
            ],
          },
        ];
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(
            controller: c,
            onHome: () {},
            verifierNames: const ['Other verifier'],
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('SAMA'), findsNothing);
      expect(find.text('General'), findsNothing);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
            .onPressed,
        isNull,
      );
      await t.tap(find.text('Other verifier'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Other verifier',
      );
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.tap(find.text('New person'));
      await t.pumpAndSettle();
      expect(find.text('SAMA'), findsNothing);
      await t.enterText(find.byType(TextField), 'Independent scanner');
      await t.pumpAndSettle();
      expect(find.text('SAMA'), findsNothing);
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('General'));
      await t.pumpAndSettle();
      expect(c.workspace!['verifier'], 'Independent scanner');
      expect(
        g.calls.singleWhere((p) => p['p_action'] == 'claim')['p_verifier'],
        'Independent scanner',
      );
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets(
    'active verification layout shows only counted totals on a small phone',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = Gateway();
      var c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', 'Verifier');
      await c.record(c.products.first, '0001', 3);
      c.dispose();
      c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('Continue saved counts'));
      await t.pumpAndSettle();
      expect(find.text('Scan product'), findsOneWidget);
      expect(find.textContaining('Required'), findsNothing);
      expect(t.takeException(), isNull);
      await expectLater(
        find.byType(VerificationPage),
        matchesGoldenFile('goldens/verification_counts.png'),
      );
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets(
    'returning verifier confirms the remembered name and can resume counts offline',
    (t) async {
      final g = Gateway();
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', 'First verifier');
      await setup.record(setup.products.first, '0001', 3);
      setup.dispose();
      g.offline = true;
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Who is scanning?'), findsOneWidget);
      expect(find.text('Scan product'), findsNothing);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'First verifier',
      );
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('Continue saved counts'));
      await t.pumpAndSettle();
      expect(find.text('Scan product'), findsOneWidget);
      expect(c.quantity('P1'), 3);
      expect(c.workspace!['verifier'], 'First verifier');
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets(
    'another verifier saves and releases the old claim before selecting and continuing the branch',
    (t) async {
      final g = Gateway()
        ..branches = [
          {
            'branch': 'SAMA',
            'sections': [
              {'category': 'General', 'ready': true, 'phase': 'available'},
            ],
          },
        ];
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', 'First verifier');
      await setup.record(setup.products.first, '0001', 3);
      setup.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.tap(find.text('New person'));
      await t.enterText(find.byType(TextField), 'Second verifier');
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.text('Change verifier?'), findsOneWidget);
      await t.tap(find.text('Save and change verifier'));
      await t.pumpAndSettle();
      final released = g.calls.singleWhere((p) => p['p_action'] == 'leave');
      expect(released['p_verifier'], 'First verifier');
      expect((released['p_counts'] as List).single['qty'], 3);
      expect(c.hasWork, false);
      await t.tap(find.text('General'));
      await t.pumpAndSettle();
      await t.tap(find.text('Continue saved counts'));
      await t.pumpAndSettle();
      expect(c.workspace!['verifier'], 'Second verifier');
      expect(c.quantity('P1'), 3);
      expect(
        g.calls.where((p) => p['p_action'] == 'claim').last['p_verifier'],
        'Second verifier',
      );
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets(
    'start again archives counted evidence before clearing the same owned draft',
    (t) async {
      final g = Gateway();
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', 'First verifier');
      await setup.record(setup.products.first, '0001', 3);
      setup.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('Start again'));
      await t.pumpAndSettle();
      expect(c.counts, isEmpty);
      expect(c.claim, 'claim-a');
      final prefs = await SharedPreferences.getInstance();
      final archives = prefs
          .getKeys()
          .where(
            (key) => key.startsWith('blind-verification-v1:account-a:archive:'),
          )
          .toList();
      expect(archives.length, 1);
      expect(
        jsonDecode(prefs.getString(archives.single)!)['counts'].single['qty'],
        3,
      );
      expect(find.text('Scan product'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets(
    'a lost handoff reply preserves the original verifier and frozen release until exact recovery',
    (t) async {
      final g = Gateway()..lostLeaveReply = true;
      final setup = VerificationController(g, '2026-12-10');
      await setup.start();
      await setup.acquire('SAMA', 'General', 'First verifier');
      await setup.record(setup.products.first, '0001', 3);
      setup.dispose();
      final c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.tap(find.text('New person'));
      await t.enterText(find.byType(TextField), 'Second verifier');
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save and change verifier'));
      await t.pumpAndSettle();
      expect(c.uncertain, true);
      expect(c.workspace!['verifier'], 'First verifier');
      expect(c.quantity('P1'), 3);
      await expectLater(c.restartCounts(), throwsStateError);
      final original = jsonEncode(
        g.calls.singleWhere((p) => p['p_action'] == 'leave'),
      );
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      await t.tap(find.text('Retry saved synchronization'));
      await t.pumpAndSettle();
      expect(
        jsonEncode(g.calls.where((p) => p['p_action'] == 'leave').last),
        original,
      );
      expect(c.hasWork, false);
      expect(find.text('Who is scanning?'), findsOneWidget);
      expect(g.calls.where((p) => p['p_action'] == 'claim').length, 1);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets(
    'recent verifier names are account-scoped and branches stay hidden on every entry',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = Gateway()
        ..branches = [
          {
            'branch': 'SAMA',
            'sections': [
              {'category': 'General', 'ready': true, 'phase': 'available'},
            ],
          },
        ];
      var c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Remembered verifier');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await expectLater(
        find.byType(VerificationPage),
        matchesGoldenFile('goldens/verification_name_first.png'),
      );
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.text('SAMA'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('SAMA'), findsNothing);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Remembered verifier',
      );
      expect(
        find.widgetWithText(ChoiceChip, 'Remembered verifier'),
        findsOneWidget,
      );
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('New person'));
      await t.pumpAndSettle();
      await t.tap(find.text('New person'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
      expect(find.text('SAMA'), findsNothing);
      await t.pumpWidget(const SizedBox());
      g.account = 'different-account';
      c = VerificationController(g, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(controller: c, onHome: () {}),
        ),
      );
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
      expect(
        find.widgetWithText(ChoiceChip, 'Remembered verifier'),
        findsNothing,
      );
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );
  testWidgets('offline name change cannot silently take over the saved claim', (
    t,
  ) async {
    final g = Gateway();
    final setup = VerificationController(g, '2026-12-10');
    await setup.start();
    await setup.acquire('SAMA', 'General', 'First verifier');
    await setup.record(setup.products.first, '0001', 2);
    setup.dispose();
    g.offline = true;
    final c = VerificationController(g, '2026-12-10');
    await t.pumpWidget(
      MaterialApp(
        home: VerificationPage(controller: c, onHome: () {}),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('New person'));
    await t.pumpAndSettle();
    await t.tap(find.text('New person'));
    await t.enterText(find.byType(TextField), 'Second verifier');
    await t.pumpAndSettle();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(
      find.textContaining(
        'Connect to the internet before changing the verifier',
      ),
      findsOneWidget,
    );
    expect(c.workspace!['verifier'], 'First verifier');
    expect(c.quantity('P1'), 2);
    expect(g.calls.where((p) => p['p_action'] == 'leave'), isEmpty);
    expect(find.text('Scan product'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await g.events.close();
  });
}
