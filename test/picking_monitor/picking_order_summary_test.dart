import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_order_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'picking_monitor_test.dart'
    show FakeMonitorRepository, now, sampleBranches;

void main() {
  for (final width in [320.0, 760.0, 1200.0, 1600.0]) {
    testWidgets('Summary with both alerts fits at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: pickingPalette.surface,
            body: MediaQuery(
              data: MediaQueryData(
                textScaler: TextScaler.linear(width == 320 ? 1.5 : 1),
              ),
              child: SingleChildScrollView(
                child: RepaintBoundary(
                  key: const ValueKey('alerts'),
                  child: ColoredBox(
                    color: pickingPalette.surface,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: PickingOrderSummary(
                        reviewCount: 18,
                        visibleCount: 5,
                        totalCount: 30,
                        disconnected: const ['Yahar Main · Medicine'],
                        cycle: '16 Dec 9 PM – 17 Dec 9 PM · UAE',
                        filterLabel: 'Completed',
                        filterColor: preparationColor(
                          PreparationStatus.completed,
                        ),
                        selected: null,
                        onSelect: (_) {},
                        onClear: () {},
                        onCurrentCycle: null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('18 sections need scan review'), findsOneWidget);
      final first = tester.getCenter(find.text('Show scan reviews'));
      final second = tester.getCenter(find.text('Show branch'));
      if (width >= 1200) {
        expect(first.dy, closeTo(second.dy, 1));
      } else {
        expect(second.dy, greaterThan(first.dy));
      }
      if (width == 1600) {
        await expectLater(
          find.byKey(const ValueKey('alerts')),
          matchesGoldenFile('goldens/order_summary.png'),
        );
      }
    });
  }
  testWidgets(
    'Alert buttons filter branch cards locally and never open a session',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1480, 1300);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = FakeMonitorRepository()
        ..branches = [
          ...sampleBranches,
          const MonitorBranch('Review branch', [
            MonitorSection(
              category: 'Medicine',
              required: 1,
              uploaded: 1,
              verification: {
                'phase': 'completed',
                'review': 'pending',
                'export_allowed': false,
              },
            ),
          ]),
        ];
      await tester.pumpWidget(
        MaterialApp(
          home: PickingMonitorPage(
            repository: repo,
            runDate: '2026-11-27',
            clock: () => now,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await press('Show branch');
      expect(find.byKey(const ValueKey('Yahar Main')), findsOneWidget);
      expect(find.byKey(const ValueKey('Review branch')), findsNothing);
      await press('Show scan reviews');
      expect(find.byKey(const ValueKey('Yahar Main')), findsNothing);
      expect(find.byKey(const ValueKey('Review branch')), findsOneWidget);
      await press('Show all branches');
      expect(find.byKey(const ValueKey('Yahar Main')), findsOneWidget);
      expect(find.byKey(const ValueKey('Review branch')), findsOneWidget);
    },
  );
}
