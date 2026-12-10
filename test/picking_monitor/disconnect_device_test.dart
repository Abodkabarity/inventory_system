import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/disconnect_device_button.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository;

class DisconnectRepo extends FakeMonitorRepository {
  final gate = Completer<void>();
  final calls = <List<Object>>[];
  @override
  Future<void> disconnectDevice(
    String branch,
    String date,
    String category,
    int generation,
    String note,
  ) async {
    calls.add([branch, date, category, generation, note]);
    await gate.future;
  }
}

void main() {
  testWidgets(
    'offline device handoff requires physical review, a note and its original generation',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = DisconnectRepo();
      final controller = PickingMonitorController(repo)..date = '2026-12-07';
      const section = MonitorSection(
        category: 'Medicine',
        required: 10,
        connection: 'disconnected',
        offlineEnabled: true,
        offlineGeneration: 7,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DisconnectDeviceButton(
              branch: 'RawBranch',
              section: section,
              controller: controller,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Offline · Disconnect'));
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(
        find.byType(TextField),
        '  Checked shelf and prepared pieces  ',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(Dialog),
        matchesGoldenFile('goldens/disconnect_device_mobile.png'),
      );
      await tester.tap(find.text('Disconnect & allow handoff'));
      await tester.pump();
      expect(repo.calls, [
        [
          'RawBranch',
          '2026-12-07',
          'Medicine',
          7,
          'Checked shelf and prepared pieces',
        ],
      ]);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      repo.gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      controller.dispose();
    },
  );
}
