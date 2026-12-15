import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/store_verification_page.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';

class DesktopVerificationGateway implements VerificationGateway {
  @override
  String get account => 'desktop-verifier';
  final calls = <Map<String, dynamic>>[];
  bool offline = false;
  bool preparationComplete = true;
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
  @override
  Stream<void> watch(String date) => const Stream.empty();
  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> p) async {
    calls.add({'name': name, ...p});
    if (offline) throw TimeoutException('Offline');
    if (name == 'mobile_verify_directory') {
      return {
        'movement_date': '2026-12-10',
        'branches': [
          {
            'branch': 'HRT Center',
            'sections': [
              {
                'category': 'General',
                'ready': true,
                'preparation_complete': preparationComplete,
                'preparation_version': preparationVersion,
                'phase': 'available',
                'verifier': '',
              },
              {
                'category': 'Medicine',
                'ready': false,
                'phase': 'available',
                'verifier': '',
              },
            ],
          },
          {
            'branch': 'Completed branch',
            'sections': [
              {
                'category': 'General',
                'ready': true,
                'phase': 'completed',
                'verifier': 'Scanner A',
              },
            ],
          },
          {
            'branch': 'Working branch',
            'sections': [
              {
                'category': 'General',
                'ready': true,
                'phase': 'working',
                'verifier': 'Scanner B',
              },
            ],
          },
        ],
      };
    }
    if (p['p_action'] == 'limits') {
      return {
        'count_limits': {'P1': countLimit},
        ...comparison,
      };
    }
    if (p['p_action'] == 'claim') {
      return {
        'branch': 'HRT Center',
        'movement_date': '2026-12-10',
        'category': 'General',
        'verifier': p['p_verifier'],
        'claim_id': 'test-claim',
        ...comparison,
        'generation': 1,
        'revision': 1,
        'phase': 'working',
        'counts': <dynamic>[],
        'count_limits': {'P1': countLimit},
        'catalog': [
          {
            'item_code': 'P1',
            'name': 'Product one',
            'barcodes': ['0001'],
          },
        ],
      };
    }
    return {'received': true, 'phase': 'completed', ...comparison};
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'branch search is local, uses authoritative 71 labels and sends raw claim names',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      StoreBranchIdentityRegistry.groups.value = {
        'HRT CENTER': '71',
        'WORKING BRANCH': 'APG',
        'COMPLETED BRANCH': '71',
      };
      addTearDown(() => StoreBranchIdentityRegistry.groups.value = {});
      final gateway = DesktopVerificationGateway();
      final controller = VerificationController(gateway, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: controller)),
      );
      await t.pumpAndSettle();
      final search = find.byKey(const ValueKey('verification-branch-search'));
      expect(search, findsNothing);
      await t.enterText(find.byType(TextField), '1200');
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.text('71 HRT Center'), findsOneWidget);
      expect(find.text('Working branch'), findsOneWidget);
      expect(find.text('71 Completed branch'), findsOneWidget);
      final calls = gateway.calls.length;
      await t.enterText(search, '71');
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('verification-branch:Working branch')),
        findsNothing,
      );
      expect(find.text('2 of 3 branches'), findsOneWidget);
      expect(
        t
            .getTopLeft(
              find.byKey(const ValueKey('verification-branch:HRT Center')),
            )
            .dy,
        lessThanOrEqualTo(
          t
              .getTopLeft(
                find.byKey(
                  const ValueKey('verification-branch:Completed branch'),
                ),
              )
              .dy,
        ),
      );
      StoreBranchIdentityRegistry.groups.value = {
        'HRT CENTER': 'APG',
        'COMPLETED BRANCH': '71',
      };
      await t.pumpAndSettle();
      expect(find.text('1 of 3 branches'), findsOneWidget);
      StoreBranchIdentityRegistry.groups.value = {
        'HRT CENTER': '71',
        'COMPLETED BRANCH': '71',
      };
      await t.pumpAndSettle();
      await t.enterText(search, 'not-a-branch');
      await t.pumpAndSettle();
      expect(find.text('No branches match your search.'), findsOneWidget);
      await t.tap(find.text('Clear search'));
      await t.pumpAndSettle();
      expect(find.text('Working branch'), findsOneWidget);
      await t.enterText(search, '  hRt  ');
      await t.pumpAndSettle();
      expect(find.text('1 of 3 branches'), findsOneWidget);
      expect(gateway.calls.length, calls);
      await expectLater(
        find.byType(StoreVerificationPage),
        matchesGoldenFile('goldens/store_verification_branch_search.png'),
      );
      await t.tap(find.text('Start scanning'));
      await t.pumpAndSettle();
      expect(
        gateway.calls.lastWhere(
          (call) => call['p_action'] == 'claim',
        )['p_branch'],
        'HRT Center',
      );
      expect(find.text('71 HRT Center / General'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'redesigned name and branch views fit desktop zoom and narrow browsers',
    (t) async {
      t.view.physicalSize = const Size(1360, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final gateway = DesktopVerificationGateway();
      final controller = VerificationController(gateway, '2026-12-10');
      var scale = 1.25;
      Widget app() => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: StoreVerificationPage(controller: controller),
      );
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(find.text('HRT Center'), findsNothing);
      await t.enterText(find.byType(TextField), '1200');
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Continue'));
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final reads = gateway.calls.length;
      for (final width in [760.0, 390.0]) {
        scale = 1;
        t.view.physicalSize = Size(width, 850);
        await t.pumpWidget(app());
        await t.pumpAndSettle();
        expect(find.text('Choose your branch'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
      expect(gateway.calls.length, reads);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'desktop can scan early, finish waits for authoritative full upload and unlocks live',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final gateway = DesktopVerificationGateway()..preparationComplete = false;
      final setup = VerificationController(gateway, '2026-12-10');
      await setup.start();
      await setup.acquire('HRT Center', 'General', 'Verifier');
      setup.dispose();
      final controller = VerificationController(gateway, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: controller)),
      );
      await t.pumpAndSettle();
      final finish = find.byKey(const ValueKey('verification-finish'));
      expect(t.widget<FilledButton>(finish).onPressed, isNull);
      expect(
        find.text(VerificationController.waitingForPreparation),
        findsOneWidget,
      );
      expect(
        t.widget<TextField>(find.widgetWithText(TextField, 'Barcode')).enabled,
        isTrue,
      );
      final before = gateway.calls.length;
      await controller.record(controller.products.single, '0001', 2);
      await t.pumpAndSettle();
      expect(controller.quantity('P1'), 2);
      expect(gateway.calls.length, before);
      gateway.preparationComplete = true;
      await controller.heartbeat();
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(finish).onPressed, isNotNull);
      expect(controller.quantity('P1'), 2);
      expect(
        find.text(VerificationController.waitingForPreparation),
        findsNothing,
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Edit opens the existing saved quantity and replaces it durably offline',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final gateway = DesktopVerificationGateway()..preparationComplete = false;
      final saved = VerificationController(gateway, '2026-12-10');
      await saved.start();
      await saved.acquire('HRT Center', 'General', '1200');
      await saved.record(saved.products.single, '0001', 2);
      saved.dispose();
      final controller = VerificationController(gateway, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: StoreVerificationPage(controller: controller)),
        ),
      );
      await t.pumpAndSettle();
      final before = gateway.calls.length;
      gateway.offline = true;
      final edit = find.byKey(const ValueKey('edit-scan:P1'));
      expect(find.text('Delete'), findsNothing);
      await t.tap(edit);
      await t.pumpAndSettle();
      final qty = find.widgetWithText(TextField, 'Your total counted Qty');
      expect(t.widget<TextField>(qty).controller!.text, '2');
      expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'Barcode'))
            .controller!
            .text,
        '0001',
      );
      expect(t.widget<TextField>(qty).focusNode!.hasFocus, true);
      expect(controller.quantity('P1'), 2);
      await t.tap(find.text('Cancel').last);
      await t.pumpAndSettle();
      expect(controller.quantity('P1'), 2);
      await t.tap(edit);
      await t.pumpAndSettle();
      await t.enterText(qty, '1');
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(controller.quantity('P1'), 1);
      expect(controller.counts, hasLength(1));
      expect(edit, findsOneWidget);
      expect(
        t.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
        const Color(0xff15803d),
      );
      expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'Barcode'))
            .focusNode!
            .hasFocus,
        true,
      );
      expect(gateway.calls.length, before);
      await t.pumpWidget(const SizedBox());
      final restored = VerificationController(gateway, '2026-12-10');
      await restored.start();
      expect(restored.counts, hasLength(1));
      expect(restored.quantity('P1'), 1);
      restored.dispose();
    },
  );
  testWidgets(
    'desktop requires verifier, matches full barcode without Enter and counts BOX locally',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final gateway = DesktopVerificationGateway()..countLimit = 3;
      final c = VerificationController(gateway, '2026-12-10');
      var cameraCalls = 0;
      await t.pumpWidget(
        MaterialApp(
          home: StoreVerificationPage(
            controller: c,
            camera: (_) async {
              cameraCalls++;
              return '0001';
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('HRT Center'), findsNothing);
      expect(find.text('Who is scanning?'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
            .onPressed,
        isNull,
      );
      await t.enterText(find.byType(TextField), '1200');
      await t.pumpAndSettle();
      expect(find.text('HRT Center'), findsNothing);
      await expectLater(
        find.byType(StoreVerificationPage),
        matchesGoldenFile('goldens/store_verification_name.png'),
      );
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      for (final entry in {
        'Reserving batches': const Color(0xffb3261e),
        'Scanning completed': const Color(0xff166534),
        'Reserved - Scanner B': const Color(0xffb45309),
      }.entries) {
        final button = t.widget<OutlinedButton>(
          find.ancestor(
            of: find.text(entry.key),
            matching: find.byWidgetPredicate((w) => w is OutlinedButton),
          ),
        );
        expect(
          button.style!.foregroundColor!.resolve({WidgetState.disabled}),
          entry.value,
        );
      }
      await expectLater(
        find.byType(StoreVerificationPage),
        matchesGoldenFile('goldens/store_verification_statuses.png'),
      );
      final branchBox = t.getRect(
        find.byKey(const ValueKey('verification-branch:HRT Center')),
      );
      expect(branchBox.left, 24);
      expect(branchBox.width, 605);
      final secondBox = t.getRect(
        find.byKey(const ValueKey('verification-branch:Working branch')),
      );
      expect(secondBox.top, branchBox.top);
      expect(secondBox.left, greaterThan(branchBox.right));
      final completedBox = t.getRect(
        find.byKey(const ValueKey('verification-branch:Completed branch')),
      );
      expect(completedBox.top, greaterThan(branchBox.top));
      final topBar = t.getRect(
        find.byKey(const ValueKey('verification-compact-header')),
      );
      expect(topBar.height, lessThan(145));
      expect(
        t.getRect(find.text('Current work cycle')).bottom,
        lessThan(topBar.bottom),
      );
      expect(t.getRect(find.text('Reserving')).bottom, lessThan(topBar.bottom));
      expect(
        t
            .getSize(
              find.ancestor(
                of: find.text('Ready to scan'),
                matching: find.byWidgetPredicate((w) => w is OutlinedButton),
              ),
            )
            .height,
        t
            .getSize(
              find.ancestor(
                of: find.text('Reserving batches'),
                matching: find.byWidgetPredicate((w) => w is OutlinedButton),
              ),
            )
            .height,
      );
      await t.tap(find.text('Start scanning'));
      await t.pumpAndSettle();
      expect(c.workspace!['verifier'], '1200');
      final before = gateway.calls.length;
      final scan = find.widgetWithText(TextField, 'Barcode');
      await t.enterText(scan, 'WRONG');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('Wrong product'), findsOneWidget);
      expect(
        find.text(
          "This product is not in this branch's order. Please check the product.",
        ),
        findsOneWidget,
      );
      expect(
        t.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      expect(c.counts, isEmpty);
      expect(gateway.calls.length, before);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(scan).focusNode!.hasFocus, true);
      await t.enterText(scan, 'Product one');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextField>(
              find.widgetWithText(TextField, 'Counted Qty to add'),
            )
            .enabled,
        false,
      );
      await t.enterText(scan, '000');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextField>(
              find.widgetWithText(TextField, 'Counted Qty to add'),
            )
            .enabled,
        false,
      );
      await t.tap(find.byTooltip('Clear scanned product'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(scan).controller!.text, '');
      expect(t.widget<TextField>(scan).focusNode!.hasFocus, true);
      await t.enterText(scan, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      final qty = find.widgetWithText(TextField, 'Counted Qty to add');
      expect(t.widget<TextField>(qty).controller!.text, '');
      expect(t.widget<TextField>(qty).focusNode!.hasFocus, true);
      final success = t.widget<SnackBar>(find.byType(SnackBar));
      expect(success.backgroundColor, const Color(0xff15803d));
      expect(success.duration, const Duration(seconds: 5));
      expect(find.text('Barcode scanned successfully.'), findsOneWidget);
      expect(find.text('BOX'), findsOneWidget);
      expect(find.textContaining('Required'), findsNothing);
      await t.enterText(qty, '9');
      await t.tap(find.byTooltip('Clear scanned product'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(scan).controller!.text, '');
      expect(t.widget<TextField>(qty).controller!.text, '');
      expect(c.counts, isEmpty);
      expect(t.widget<TextField>(scan).focusNode!.hasFocus, true);
      await t.enterText(scan, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      await t.enterText(qty, '9');
      await t.tap(scan);
      t.widget<TextField>(scan).controller!.selection =
          const TextSelection.collapsed(offset: 4);
      await t.sendKeyEvent(LogicalKeyboardKey.backspace);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(scan).controller!.text, '000');
      expect(t.widget<TextField>(qty).controller!.text, '');
      expect(t.widget<TextField>(qty).enabled, false);
      expect(c.counts, isEmpty);
      await t.enterText(scan, '0001');
      await t.pump(const Duration(milliseconds: 250));
      await t.pumpAndSettle();
      await expectLater(
        find.byType(StoreVerificationPage),
        matchesGoldenFile('goldens/store_verification_form.png'),
      );
      await t.enterText(qty, '3');
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 3);
      expect(t.widget<TextField>(scan).focusNode!.hasFocus, true);
      expect(t.widget<TextField>(scan).controller!.text, '');
      expect(gateway.calls.length, before);
      expect(
        t
            .widget<TextField>(
              find.widgetWithText(TextField, 'Counted Qty to add'),
            )
            .enabled,
        false,
      );
      await t.tap(find.byTooltip('Scan with camera'));
      await t.pumpAndSettle();
      expect(cameraCalls, 1);
      expect(find.text('Already scanned'), findsOneWidget);
      expect(find.text('Previously scanned: 3 BOX'), findsOneWidget);
      expect(
        t
            .widget<TextField>(
              find.byKey(const ValueKey('verification-duplicate-qty')),
            )
            .controller!
            .text,
        '3',
      );
      await t.tap(find.text('Update'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 3);
      expect(t.widget<TextField>(scan).focusNode!.hasFocus, true);
      expect(find.text('3 BOX'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.text('Count updated on this device.'), findsNothing);
      expect(t.takeException(), isNull);
      await expectLater(
        find.byType(StoreVerificationPage),
        matchesGoldenFile('goldens/store_verification.png'),
      );
      await t.tap(find.text('Scanning is done'));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm'));
      await t.pumpAndSettle();
      expect(gateway.calls.where((p) => p['p_action'] == 'finish').length, 1);
      expect(c.hasWork, false);
      await t.pumpWidget(const SizedBox());
      final next = VerificationController(gateway, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: next)),
      );
      await t.pumpAndSettle();
      expect(find.text('HRT Center'), findsNothing);
      await t.tap(find.text('1200'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '1200',
      );
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.text('HRT Center'), findsOneWidget);
      await t.tap(find.text('Change ID'));
      await t.pumpAndSettle();
      expect(find.text('HRT Center'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'scanner adapts to the Store sidebar width and smaller screens with reduced motion',
    (t) async {
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final gateway = DesktopVerificationGateway();
      final saved = VerificationController(gateway, '2026-12-10');
      await saved.start();
      await saved.acquire('HRT Center', 'General', '1200');
      saved.dispose();
      final c = VerificationController(gateway, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: StoreVerificationPage(
            controller: c,
            camera: (_) async => '0001',
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final width in [1010.0, 760.0, 390.0]) {
        t.view.physicalSize = Size(width, 850);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Scanned products'), findsOneWidget);
      }
      t.view.physicalSize = const Size(760, 850);
      await t.pumpAndSettle();
      await expectLater(
        find.byType(StoreVerificationPage),
        matchesGoldenFile('goldens/store_verification_compact.png'),
      );
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'returning to branches confirms saving counted products and cancel keeps the section open',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final gateway = DesktopVerificationGateway();
      final saved = VerificationController(gateway, '2026-12-10');
      await saved.start();
      await saved.acquire('HRT Center', 'General', '1200');
      await saved.record(saved.products.single, '0001', 2);
      saved.dispose();
      final controller = VerificationController(gateway, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: controller)),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Back to branches'));
      await t.pumpAndSettle();
      expect(find.text('Return to branches?'), findsOneWidget);
      await t.tap(find.text('Cancel').last);
      await t.pumpAndSettle();
      expect(controller.hasWork, true);
      expect(controller.quantity('P1'), 2);
      await t.tap(find.text('Back to branches'));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm'));
      await t.pumpAndSettle();
      expect(controller.hasWork, false);
      expect(
        gateway.calls.singleWhere((p) => p['p_action'] == 'leave')['p_counts'],
        [
          {'item_code': 'P1', 'qty': 2, 'barcode': '0001'},
        ],
      );
      expect(find.text('HRT Center'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
