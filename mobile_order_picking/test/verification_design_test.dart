import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'package:mobile_order_picking/verification/verification_page.dart';
import 'package:mobile_order_picking/verification/work_mode_page.dart';
import 'blind_verification_test.dart' show Gateway;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'opening the keyboard keeps the name field focused and its text intact',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = Gateway();
      final c = VerificationController(g, '2026-12-10');
      var keyboard = false;
      Widget app() => MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(viewInsets: EdgeInsets.only(bottom: keyboard ? 280 : 0)),
          child: child!,
        ),
        home: VerificationPage(controller: c, onHome: () {}),
      );
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'My name');
      keyboard = true;
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      final field = t.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'My name');
      expect(field.focusNode!.hasFocus, isTrue);
      expect(t.getRect(find.text('Continue')).bottom, lessThan(844 - 280));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );

  testWidgets('reference scanning layout keeps scan and gated finish visible', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final g = Gateway()..preparationComplete = false;
    var c = VerificationController(g, '2026-12-10');
    await c.start();
    await c.acquire('SAMA', 'General', 'Verifier');
    c.dispose();
    c = VerificationController(g, '2026-12-10');
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: VerificationPage(controller: c, onHome: () {}),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(find.text('Ready for your first scan'), findsOneWidget);
    expect(
      t
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('verification-finish')),
          )
          .onPressed,
      isNull,
    );
    expect(t.getRect(find.text('Scan product')).bottom, lessThan(844));
    expect(find.textContaining('Required'), findsNothing);
    expect(t.takeException(), isNull);
    await expectLater(
      find.byType(VerificationPage),
      matchesGoldenFile('goldens/verification_ready_to_scan.png'),
    );
    await t.pumpWidget(const SizedBox());
    await g.events.close();
  });

  testWidgets(
    'small phone with large text and keyboard keeps identity and scan actions reachable',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final g = Gateway();
      var c = VerificationController(g, '2026-12-10');
      await c.start();
      await c.acquire('SAMA', 'General', 'Verifier');
      c.dispose();
      c = VerificationController(g, '2026-12-10');
      var keyboard = true;
      Widget app() => MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.4),
            viewInsets: EdgeInsets.only(bottom: keyboard ? 180 : 0),
          ),
          child: child!,
        ),
        home: VerificationPage(controller: c, onHome: () {}),
      );
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(t.getRect(find.text('Continue')).bottom, lessThan(568 - 180));
      expect(t.takeException(), isNull);
      keyboard = false;
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(t.getRect(find.text('Scan product')).bottom, lessThan(568));
      expect(
        t.getRect(find.text('Save online and release section')).bottom,
        lessThan(568),
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await g.events.close();
    },
  );

  testWidgets(
    'both work choices remain reachable with large text on a short screen',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      var opened = false;
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.4)),
            child: child!,
          ),
          home: WorkModePage(
            onPrepare: () {},
            onVerify: () => opened = true,
            onLogout: () {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Verification Scanning'));
      await t.tap(find.text('Verification Scanning'));
      expect(opened, isTrue);
      expect(t.takeException(), isNull);
    },
  );
}
