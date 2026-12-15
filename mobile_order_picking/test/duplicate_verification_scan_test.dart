import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:picking_verification/workspace_visuals.dart';
import 'blind_verification_test.dart' show Gateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'repeat camera scan shows own count; Cancel preserves it and Update replaces offline',
    (t) async {
      final g = Gateway()
        ..preparationComplete = false
        ..countLimit = 3;
      final seed = VerificationController(g, '2026-12-10');
      await seed.start();
      await seed.acquire('SAMA', 'General', '1200');
      await seed.record(seed.products.first, '0001', 2);
      seed.dispose();
      final c = VerificationController(g, '2026-12-10');
      late ValueChanged<List<String>> detect;
      await t.pumpWidget(
        MaterialApp(
          home: VerificationPage(
            controller: c,
            onHome: () {},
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
      await t.tap(find.text('Continue saved counts'));
      await t.pumpAndSettle();
      final calls = g.calls.length;
      g.offline = true;
      Future<void> scan() async {
        await t.tap(find.text('Scan product'));
        await t.pumpAndSettle();
        detect(['0001']);
        await t.pumpAndSettle();
      }

      await scan();
      expect(find.byType(BlindScannerPage), findsNothing);
      expect(find.text('Already scanned'), findsOneWidget);
      expect(find.text('Previously scanned: 2 BOX'), findsOneWidget);
      final field = find.byKey(const ValueKey('verification-duplicate-qty'));
      expect(t.widget<TextField>(field).controller!.text, '2');
      await t.enterText(field, '1');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 2);
      await scan();
      expect(t.widget<TextField>(field).controller!.text, '2');
      await t.enterText(field, '3');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(c.quantity('P1'), 3);
      expect(c.counts, hasLength(1));
      expect(find.text('Already scanned'), findsNothing);
      expect(g.calls.length, calls);
      await t.pumpWidget(const SizedBox());
      final restored = VerificationController(g, '2026-12-10');
      await restored.start();
      expect(restored.quantity('P1'), 3);
      restored.dispose();
      await g.events.close();
    },
  );

  testWidgets(
    'duplicate dialog scrolls on narrow screen and guards repeated Update while saving',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final pending = Completer<bool>();
      var saves = 0;
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<num>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => SavedVerificationCountDialog(
                    productName:
                        'Long product name for a previously scanned product',
                    itemCode: 'P1',
                    previous: 2,
                    onSave: (qty) {
                      saves++;
                      return pending.future;
                    },
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(find.text('Update'));
      await t.pump();
      await t.tap(find.text('Update'));
      await t.pump();
      expect(saves, 1);
      expect(
        t
            .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
            .onPressed,
        isNull,
      );
      pending.complete(false);
      await t.pumpAndSettle();
      expect(find.text('Already scanned'), findsOneWidget);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '2');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
