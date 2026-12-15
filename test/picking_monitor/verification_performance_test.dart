import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:picking_verification/picking_verification.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/store_verification_page.dart';
import 'store_verification_page_test.dart' show DesktopVerificationGateway;
import 'picking_monitor_test.dart' as monitor;

class LargeCatalogGateway extends DesktopVerificationGateway {
  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> params) async {
    final result = await super.rpc(name, params);
    if (params['p_action'] == 'claim') {
      (result as Map)['catalog'] = [
        for (var i = 1; i <= 4000; i++)
          {
            'item_code': 'P$i',
            'name': 'Product $i',
            'barcodes': ['880${i.toString().padLeft(9, '0')}'],
          },
      ];
      result['count_limits'] = {for (var i = 1; i <= 4000; i++) 'P$i': i};
      result['prepared_counts'] = {for (var i = 1; i <= 4000; i++) 'P$i': i};
    }
    return result;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    '4000-product scanner keeps five offline counts local and returns input focus without hanging',
    (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final gateway = LargeCatalogGateway();
      final setup = VerificationController(gateway, '2026-12-10');
      await setup.start();
      await setup.acquire('HRT Center', 'General', 'Verifier');
      setup.dispose();
      gateway.offline = true;
      final controller = VerificationController(gateway, '2026-12-10');
      await t.pumpWidget(
        MaterialApp(home: StoreVerificationPage(controller: controller)),
      );
      await t.pumpAndSettle();
      final before = gateway.calls.length;
      final lookup = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        expect(
          controller
              .lookup('880${(i % 4000 + 1).toString().padLeft(9, '0')}')
              .length,
          1,
        );
      }
      lookup.stop();
      expect(lookup.elapsed, lessThan(const Duration(seconds: 2)));
      final scans = <double>[], saves = <double>[];
      for (var i = 1; i <= 5; i++) {
        final watch = Stopwatch()..start();
        await t.enterText(
          find.widgetWithText(TextField, 'Barcode'),
          '880${i.toString().padLeft(9, '0')}',
        );
        await t.pump(const Duration(milliseconds: 181));
        await t.pumpAndSettle();
        watch.stop();
        scans.add(watch.elapsedMicroseconds / 1000);
        final qty = find.widgetWithText(TextField, 'Counted Qty to add');
        expect(t.widget<TextField>(qty).controller!.text, '');
        expect(t.widget<TextField>(qty).focusNode!.hasFocus, true);
        await t.enterText(qty, '$i');
        watch.reset();
        watch.start();
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        watch.stop();
        saves.add(watch.elapsedMicroseconds / 1000);
        expect(controller.quantity('P$i'), i);
        expect(
          t
              .widget<TextField>(find.widgetWithText(TextField, 'Barcode'))
              .focusNode!
              .hasFocus,
          true,
        );
        expect(t.takeException(), isNull);
      }
      expect(
        gateway.calls.length,
        before,
        reason: 'No server request per scan/save',
      );
      expect(controller.counts.length, 5);
      final scanRequests = gateway.calls.length - before;
      await t.pumpWidget(const SizedBox());
      final restored = VerificationController(gateway, '2026-12-10');
      await restored.start();
      expect(restored.counts.length, 5);
      restored.dispose();
      final out = Directory('outputs/verification_full_flow_20261210')
        ..createSync(recursive: true);
      File('${out.path}/scanner_performance.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'engine':
              'Flutter widget test on this computer; SharedPreferences mocked; not physical-device FPS',
          'catalog_products': 4000,
          'lookups': 10000,
          'lookup_total_ms': lookup.elapsedMicroseconds / 1000,
          'scan_interaction_wall_ms': scans,
          'save_interaction_wall_ms': saves,
          'scan_server_requests': scanRequests,
          'counts_survived_restart': 5,
        }),
      );
    },
  );
  testWidgets(
    '30 branch monitor navigation and search do not prefetch items or create idle polling',
    (t) async {
      t.view.physicalSize = const Size(1460, 1220);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final repo = monitor.FakeMonitorRepository();
      repo.branches = [
        for (var i = 0; i < 30; i++)
          MonitorBranch('Test Branch ${i.toString().padLeft(2, '0')}', [
            monitor.section('Medicine', uploaded: i % 2 == 0 ? 10 : 0),
            monitor.section('General'),
          ]),
      ];
      await t.pumpWidget(
        MaterialApp(
          home: PickingMonitorPage(
            runDate: '2026-11-27',
            repository: repo,
            clock: () => monitor.now,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(repo.itemLoads, 0);
      final before = repo.loads;
      final search = Stopwatch()..start();
      for (var i = 0; i < 30; i++) {
        await t.enterText(
          find.byType(TextField).first,
          'Test Branch ${i.toString().padLeft(2, '0')}',
        );
        await t.pumpAndSettle();
        expect(
          find.byKey(ValueKey('Test Branch ${i.toString().padLeft(2, '0')}')),
          findsOneWidget,
        );
      }
      search.stop();
      expect(repo.itemLoads, 0);
      final navigation = <double>[];
      for (var i = 0; i < 5; i++) {
        final clock = Stopwatch()..start();
        await t.tap(find.text('Review items'));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('Close branch'));
        await t.pumpAndSettle();
        clock.stop();
        navigation.add(clock.elapsedMicroseconds / 1000);
        expect(t.takeException(), isNull);
      }
      expect(repo.itemLoads, 5);
      expect(
        repo.loads,
        before,
        reason: 'Local search/navigation adds no summary refresh loop',
      );
      await t.pump(const Duration(seconds: 30));
      expect(repo.loads, before, reason: 'No idle polling');
      for (var i = 0; i < 100; i++) {
        repo.events.add(const MonitorSignal(refresh: true));
      }
      await t.pump();
      await t.pump(const Duration(milliseconds: 451));
      await t.pumpAndSettle();
      expect(repo.loads, before + 1, reason: 'Realtime burst is coalesced');
      final out = Directory('outputs/verification_full_flow_20261210')
        ..createSync(recursive: true);
      File('${out.path}/monitor_performance.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'engine':
              'Flutter widget test; local fake repository; not physical-device FPS',
          'branches': 30,
          'searches': 30,
          'search_total_wall_ms': search.elapsedMicroseconds / 1000,
          'open_close_wall_ms': navigation,
          'item_reads': repo.itemLoads,
          'idle_poll_requests': 0,
          '100_events_refresh_requests': 1,
        }),
      );
      await t.pumpWidget(const SizedBox());
      await repo.events.close();
    },
  );
}
