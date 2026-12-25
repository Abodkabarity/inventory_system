import 'dart:io';
import 'dart:ui' as ui;

import 'package:daily_order/data/repositories/additional_date_closure_repository.dart';
import 'package:daily_order/domain/entities/additional_date_closure.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/additional_date_closures_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Closures implements AdditionalDateClosureRepository {
  AdditionalDateClosures snapshot = AdditionalDateClosures(
    DateTime.utc(2026, 12, 25),
    const [],
  );
  int creates = 0;
  int cancels = 0;
  bool overlap = false;

  @override
  Future<AdditionalDateClosures> load() async => snapshot;

  @override
  Future<AdditionalDateClosures> create({
    required DateTime firstDay,
    required DateTime lastDay,
    required String message,
  }) async {
    creates++;
    if (overlap) {
      throw const PostgrestException(
        code: 'PT409',
        message: 'A temporary closure already covers part of these dates',
      );
    }
    return snapshot = AdditionalDateClosures(snapshot.currentOrderDay, [
      AdditionalDateClosure(
        id: 'closure-1',
        firstDay: firstDay,
        lastDay: lastDay,
        message: message,
      ),
    ]);
  }

  @override
  Future<AdditionalDateClosures> cancel(String id) async {
    expect(id, 'closure-1');
    cancels++;
    return snapshot = AdditionalDateClosures(
      snapshot.currentOrderDay,
      const [],
    );
  }
}

Future<void> _open(
  WidgetTester tester,
  _Closures repository, {
  bool small = false,
}) async {
  tester.view.physicalSize = small
      ? const Size(390, 844)
      : const Size(1120, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('preview'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: 'Roboto'),
        home: MediaQuery(
          data: MediaQueryData.fromView(
            tester.view,
          ).copyWith(textScaler: TextScaler.linear(small ? 1.3 : 1)),
          child: Scaffold(
            backgroundColor: const Color(0xFFF3F6FB),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [AdditionalDateClosuresPanel(repository: repository)],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Close dates'));
  await tester.pumpAndSettle();
}

Future<void> _pick(WidgetTester tester, String label, String day) async {
  final field = find.text(label);
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  final dialog = find.byType(DatePickerDialog);
  await tester.tap(find.descendant(of: dialog, matching: find.text(day)));
  await tester.tap(find.descendant(of: dialog, matching: find.text('OK')));
  await tester.pumpAndSettle();
}

Future<void> _message(WidgetTester tester) async {
  final field = find.byKey(const ValueKey('date-closure-message'));
  await tester.ensureVisible(field);
  await tester.enterText(field, 'Store Closed Today');
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester) async {
  if (!const bool.fromEnvironment('CAPTURE_HOLIDAY_PREVIEW')) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('preview')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final output = File('outputs/additional_date_closures/holiday-preview.png');
    await output.parent.create(recursive: true);
    await output.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    final fonts =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    for (final (family, name) in [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final font = File('$fonts/$name');
      if (await font.exists()) {
        await (FontLoader(family)..addFont(
              Future.value(ByteData.sublistView(await font.readAsBytes())),
            ))
            .load();
      }
    }
  });

  testWidgets(
    'one date previews the full order day and saves only on confirmation',
    (tester) async {
      final repo = _Closures();
      await _open(tester, repo);
      await _pick(tester, 'Choose order date', '27');
      await _message(tester);
      expect(
        find.textContaining('Sat, 26 Dec 2026 at 9:00 PM'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Sun, 27 Dec 2026 at 9:00 PM'),
        findsOneWidget,
      );
      expect(repo.creates, 0);
      await _capture(tester);
      await tester.tap(find.text('Save temporary closure'));
      await tester.pumpAndSettle();
      final saved = repo.snapshot.closures.single;
      expect(orderDayKey(saved.firstDay), '2026-12-27');
      expect(saved.lastDay, saved.firstDay);
      expect(saved.message, 'Store Closed Today');
      expect(find.text('Scheduled'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep closure'));
      await tester.pumpAndSettle();
      expect(repo.cancels, 0);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove closure'));
      await tester.pumpAndSettle();
      expect(repo.cancels, 1);
      expect(find.text('No temporary closures scheduled.'), findsOneWidget);
    },
  );

  testWidgets(
    'a date range on a narrow screen retains the form after overlap',
    (tester) async {
      final repo = _Closures()..overlap = true;
      await _open(tester, repo, small: true);
      await tester.tap(find.text('Close several consecutive dates'));
      await tester.pumpAndSettle();
      await _pick(tester, 'Choose first order date', '27');
      await _pick(tester, 'Choose last order date', '29');
      await _message(tester);
      final save = find.text('Save temporary closure');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(
        find.text('A temporary closure already covers part of these dates'),
        findsOneWidget,
      );
      expect(find.text('Store Closed Today'), findsWidgets);
      expect(repo.snapshot.closures, isEmpty);
      repo.overlap = false;
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(orderDayKey(repo.snapshot.closures.single.firstDay), '2026-12-27');
      expect(orderDayKey(repo.snapshot.closures.single.lastDay), '2026-12-29');
      expect(tester.takeException(), isNull);
    },
  );
}
