import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository, now;

void main() {
  for (final width in [390.0, 1024.0, 1460.0]) {
    for (final scale in [1.0, 1.4]) {
      testWidgets(
        'offline handoff and both times remain visible at $width / $scale',
        (t) async {
          t.view.physicalSize = Size(width, 1800);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final repo = FakeMonitorRepository()
            ..branches = [
              MonitorBranch('Offline sample', [
                MonitorSection(
                  category: 'General',
                  required: 113,
                  started: true,
                  picker: '55',
                  offlineEnabled: true,
                  offlineGeneration: 2,
                  connection: 'disconnected',
                  verification: const {'phase': 'working', 'verifier': '1261'},
                  timing: SectionWorkTiming(
                    preparationStartedAt: now.subtract(
                      const Duration(minutes: 54),
                    ),
                  ),
                ),
                const MonitorSection(category: 'Medicine', required: 45),
              ]),
            ];
          await t.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: PickingMonitorPage(
                runDate: '2026-11-27',
                repository: repo,
                clock: () => now,
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          final button = find.text('Disconnect device');
          await t.ensureVisible(button);
          await t.pumpAndSettle();
          expect(find.text('Prep: 54.0 min · Ongoing'), findsOneWidget);
          expect(find.text('Scan: Not recorded'), findsOneWidget);
          expect(
            t.getTopLeft(find.text('Verification in progress')).dy -
                t.getBottomLeft(find.text('Scan: Not recorded')).dy,
            lessThanOrEqualTo(18),
          );
          if (width == 1460 && scale == 1) {
            await expectLater(
              find.byType(PickingMonitorPage),
              matchesGoldenFile('goldens/monitor_offline_timing.png'),
            );
          }
          await t.tap(button);
          await t.pumpAndSettle();
          expect(find.text('Disconnect offline device'), findsOneWidget);
          expect(
            t
                .widget<FilledButton>(
                  find.widgetWithText(
                    FilledButton,
                    'Disconnect & allow handoff',
                  ),
                )
                .onPressed,
            isNull,
          );
          await t.tap(find.text('Cancel'));
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await repo.events.close();
        },
      );
    }
  }
}
