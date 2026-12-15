import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_branch_dialog.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository, section, now;

Future<void> shortcut(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(key);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pumpAndSettle();
}

void main() {
  String copied = '';
  setUp(() {
    copied = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
            return null;
          }
          if (call.method == 'Clipboard.getData') {
            return {'text': copied};
          }
          if (call.method == 'Clipboard.hasStrings') {
            return {'value': copied.isNotEmpty};
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });
  final branch = MonitorBranch('COPY BRANCH', [
    section('Medicine', required: 1, uploaded: 1, picker: '1056'),
  ]);
  for (final width in [1440.0, 390.0]) {
    testWidgets(
      'branch $width: copy data and quantities without button labels; edit still works',
      (t) async {
        t.view.physicalSize = Size(width, 950);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final repo = FakeMonitorRepository()
          ..branches = [branch]
          ..products = [
            const MonitorItem(
              code: '16-01-00710',
              name: 'COPY PRODUCT',
              category: 'Medicine',
              supplier: 'SUPPLIER',
              expected: 3,
              qty: 2,
              status: 'submitted',
              uploaded: true,
              editable: true,
              lineId: 'copy-line',
              revision: 1,
              preparedBy: '1056',
            ),
          ];
        final controller = PickingMonitorController(repo);
        await controller.start('2026-11-27');
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: TargetPlatform.windows),
            home: Scaffold(
              body: PickingBranchDialog(
                branchName: branch.branch,
                controller: controller,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(repo.itemLoads, 1);
        final product = find.text('COPY PRODUCT');
        final bounds = t.getRect(product);
        final gesture = await t.startGesture(
          bounds.centerLeft + const Offset(1, 0),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveTo(bounds.centerRight - const Offset(1, 0));
        await gesture.up();
        await t.pumpAndSettle();
        await shortcut(t, LogicalKeyboardKey.keyC);
        expect(copied, contains('COPY PRODUCT'));
        expect(repo.corrections, 0);
        await t.tap(product, kind: PointerDeviceKind.mouse);
        await shortcut(t, LogicalKeyboardKey.keyA);
        await shortcut(t, LogicalKeyboardKey.keyC);
        expect(copied, contains('COPY BRANCH'));
        expect(copied, contains('COPY PRODUCT'));
        expect(copied, contains('16-01-00710'));
        expect(copied, contains('1056'));
        expect(copied, contains('3'));
        expect(copied, contains('2'));
        expect(copied, isNot(contains('Edit Qty')));
        expect(RegExp(r'\bAll\b').hasMatch(copied), false);
        expect(repo.corrections, 0);
        expect(repo.itemLoads, 1);
        await t.ensureVisible(find.text('Edit Qty'));
        await t.pumpAndSettle();
        await t.tap(find.text('Edit Qty'));
        await t.pumpAndSettle();
        expect(find.text('Prepared Qty (total)'), findsOneWidget);
        expect(repo.corrections, 0);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(find.text('COPY PRODUCT'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        controller.dispose();
        await repo.events.close();
      },
    );
  }
  testWidgets(
    'monitor selection copies branch data, excludes actions and makes no extra reads',
    (t) async {
      t.view.physicalSize = const Size(1440, 1100);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = FakeMonitorRepository()..branches = [branch];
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
      final loads = repo.loads;
      await t.tap(
        find.text('Preparation monitor'),
        kind: PointerDeviceKind.mouse,
      );
      await shortcut(t, LogicalKeyboardKey.keyA);
      await shortcut(t, LogicalKeyboardKey.keyC);
      expect(copied, contains('COPY BRANCH'));
      expect(copied, contains('1056'));
      expect(copied, isNot(contains('Review items')));
      expect(repo.loads, loads);
      expect(repo.itemLoads, 0);
      expect(repo.corrections, 0);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await repo.events.close();
    },
  );
}
