import 'dart:async';
import 'package:daily_order/data/repositories/additional_date_closure_repository.dart';
import 'package:daily_order/domain/entities/additional_date_closure.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:daily_order/data/repositories/additional_routing_repository.dart';
import 'package:daily_order/domain/entities/additional_routing_settings.dart';
import 'package:daily_order/domain/entities/inventory_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/additional_setting_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/inventory_overview_stack.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'additional_routing_settings_test.dart' show routingFixture;

class _NoClosures implements AdditionalDateClosureRepository {
  @override
  Future<AdditionalDateClosures> load() async =>
      AdditionalDateClosures(DateTime.utc(2026, 12, 25), const []);
  @override
  Future<AdditionalDateClosures> create({
    required DateTime firstDay,
    required DateTime lastDay,
    required String message,
  }) => throw UnsupportedError('No changes expected');
  @override
  Future<AdditionalDateClosures> cancel(String id) =>
      throw UnsupportedError('No changes expected');
}

class _Repository implements AdditionalRoutingRepository {
  AdditionalRoutingSettings current = AdditionalRoutingSettings.fromJson(
    routingFixture(),
  );
  int reads = 0, writes = 0;
  Object? failure;
  bool loadFailure = false;
  Completer<void>? pending;
  @override
  Future<AdditionalRoutingSettings> load() async {
    reads++;
    if (loadFailure) throw StateError('offline');
    return current;
  }

  @override
  Future<AdditionalRoutingSettings> save(
    AdditionalRoutingSettings settings,
  ) async {
    writes++;
    await pending?.future;
    if (failure != null) throw failure!;
    current = AdditionalRoutingSettings(
      revision: current.revision + 1,
      days: settings.days,
    );
    return current;
  }
}

Future<void> _open(
  WidgetTester tester,
  _Repository repo, {
  Size size = const Size(1500, 1100),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: 'Roboto'),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: AdditionalSettingPage(
              repository: repo,
              dateClosuresRepository: _NoClosures(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _editSunday(WidgetTester tester, String mode) async {
  await tester.ensureVisible(find.byKey(const ValueKey('edit-7')));
  await tester.tap(find.byKey(const ValueKey('edit-7')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('mode-$mode')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('apply-day')));
  await tester.tap(find.byKey(const ValueKey('apply-day')));
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String filename) async {
  if (!const bool.fromEnvironment('CAPTURE_ADDITIONAL_PREVIEW')) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('outputs/additional_setting/$filename.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    final fonts =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final font = File('$fonts/${entry.value}');
      if (await font.exists()) {
        final loader = FontLoader(entry.key)
          ..addFont(
            Future.value(ByteData.sublistView(await font.readAsBytes())),
          );
        await loader.load();
      }
    }
  });
  testWidgets(
    'shows saved schedule, real routing preview and responsive desktop',
    (tester) async {
      final repo = _Repository();
      await _open(tester, repo);
      expect(find.text('Additional Order Settings'), findsOneWidget);
      await _capture(tester, 'desktop');
      final preview = find.text('Test a day and time');
      await tester.ensureVisible(preview);
      await tester.tap(preview);
      await tester.pumpAndSettle();
      expect(find.text('Sent To Store'), findsOneWidget);
      await tester.ensureVisible(find.byType(SwitchListTile));
      expect(repo.reads, 1);
      expect(repo.writes, 0);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(find.text('Pending For Inventory Approval'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'weekday preset shows two periods across midnight and saves 21:00 end',
    (tester) async {
      final repo = _Repository();
      await _open(tester, repo);
      await tester.tap(find.text('Set weekday Store hours'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply to weekdays'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expand-1')));
      await tester.pumpAndSettle();
      final monday = find.byKey(const ValueKey('cycle-1'));
      Finder mondayText(String value) =>
          find.descendant(of: monday, matching: find.text(value));
      expect(mondayText('Inventory approval'), findsOneWidget);
      expect(mondayText('Direct to Store'), findsOneWidget);
      expect(mondayText('Sunday 21:00 to Monday 17:00'), findsOneWidget);
      expect(mondayText('Monday 17:00 to Monday 21:00'), findsOneWidget);
      expect(repo.writes, 0);
      await _capture(tester, 'weekday-cycle');
      await tester.tap(find.byKey(const ValueKey('save-schedule')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save schedule'));
      await tester.pumpAndSettle();
      expect(repo.current.days.first.directAt(1439), isTrue);
      expect(repo.current.days.first.directAt(1440), isFalse);
      expect(repo.current.days[5].mode, AdditionalRoutingMode.windows);
      expect(repo.current.days[6].mode, AdditionalRoutingMode.approval);
    },
  );

  testWidgets(
    'weekend summary connects Friday and Saturday and shows the full Sunday closure',
    (tester) async {
      final repo = _Repository();
      repo.current = repo.current
          .withDay(
            AdditionalDayRule(5, AdditionalRoutingMode.windows, const [
              AdditionalTimeWindow(1200, 1440),
            ]),
          )
          .withDay(AdditionalDayRule(6, AdditionalRoutingMode.direct))
          .withDay(
            AdditionalDayRule(
              7,
              AdditionalRoutingMode.closed,
              const [],
              const [],
              'Store Closed Today',
            ),
          );
      await _open(tester, repo, size: const Size(1460, 930));
      final summary = find.byKey(const ValueKey('weekend-summary'));
      Finder within(String value) =>
          find.descendant(of: summary, matching: find.text(value));
      expect(within('Direct to Store'), findsOneWidget);
      expect(within('Friday 17:00 to Saturday 21:00'), findsOneWidget);
      expect(within('Closed'), findsOneWidget);
      expect(within('Saturday 21:00 to Sunday 21:00'), findsOneWidget);
      expect(within('Store Closed Today'), findsOneWidget);
      await _capture(tester, 'weekend-summary');
    },
  );

  testWidgets('header edit schedule opens the chosen day editor', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo);
    await tester.tap(find.text('Edit schedule'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SimpleDialogOption, 'Wednesday'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Wednesday'), findsOneWidget);
    expect(find.text('Direct-to-Store hours'), findsOneWidget);
    expect(find.text('Closing hours'), findsOneWidget);
    await _capture(tester, 'day-editor-design');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.writes, 0);
  });

  testWidgets('edits only a draft, cancels confirmation, then saves once', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo);
    await _editSunday(tester, 'direct');
    expect(find.text('1 day changed · Not saved'), findsOneWidget);
    expect(repo.writes, 0);
    await tester.tap(find.byKey(const ValueKey('save-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.writes, 0);
    await tester.tap(find.byKey(const ValueKey('save-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    expect(repo.writes, 1);
    expect(repo.current.days[6].mode, AdditionalRoutingMode.direct);
    expect(find.text('Saved schedule'), findsOneWidget);
  });
  testWidgets('conflict retains draft and reload requires explicit discard', (
    tester,
  ) async {
    final repo = _Repository()
      ..failure = const PostgrestException(message: 'stale', code: 'PT409');
    await _open(tester, repo);
    await _editSunday(tester, 'direct');
    await tester.tap(find.byKey(const ValueKey('save-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Another user updated'), findsOneWidget);
    expect(find.text('1 day changed · Not saved'), findsOneWidget);
    await tester.tap(find.byTooltip('Reload saved settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.reads, 1);
    await tester.tap(find.byTooltip('Reload saved settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reload'));
    await tester.pumpAndSettle();
    expect(repo.reads, 2);
    expect(find.text('Saved schedule'), findsOneWidget);
  });
  testWidgets('failed load never displays guessed defaults or a save button', (
    tester,
  ) async {
    final repo = _Repository()..loadFailure = true;
    await _open(tester, repo);
    expect(find.text('Weekly routing schedule'), findsNothing);
    expect(find.byKey(const ValueKey('save-schedule')), findsNothing);
    repo.loadFailure = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly routing schedule'), findsOneWidget);
    expect(repo.writes, 0);
  });
  testWidgets('copy targets only selected days and discard restores schedule', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo);
    await tester.ensureVisible(find.byKey(const ValueKey('copy-6')));
    await tester.tap(find.byKey(const ValueKey('copy-6')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Sunday'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy to selected'));
    await tester.pumpAndSettle();
    expect(find.text('1 day changed · Not saved'), findsOneWidget);
    await tester.tap(find.text('Discard changes'));
    await tester.pumpAndSettle();
    expect(find.text('Saved schedule'), findsOneWidget);
    expect(repo.writes, 0);
  });
  testWidgets('inline hours validate typed time and save the order-day end', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo);
    await tester.tap(find.byKey(const ValueKey('edit-1')));
    await tester.pumpAndSettle();

    final start = find.byKey(const ValueKey('store-start-0'));
    final end = find.byKey(const ValueKey('store-end-0'));
    final apply = find.byKey(const ValueKey('apply-day'));
    expect(find.text('3h'), findsOneWidget);
    await tester.enterText(end, '24:15');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    expect(find.textContaining('Enter a valid start and end'), findsOneWidget);

    await tester.enterText(start, '1730');
    await tester.enterText(end, '21:00');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('3h 30m'), findsOneWidget);
    await _capture(tester, 'inline-hours-editor');

    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(repo.writes, 0);
    await tester.tap(find.byKey(const ValueKey('save-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    final period = repo.current.days.first.windows.single;
    expect(period.start, 1230);
    expect(period.end, 1440);
  });

  testWidgets('overlapping window cannot be applied', (tester) async {
    final repo = _Repository();
    await _open(tester, repo);
    await tester.tap(find.byKey(const ValueKey('edit-1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add time window'));
    await tester.tap(find.text('Add time window'));
    await tester.pumpAndSettle();
    await _capture(tester, 'editor');
    await tester.ensureVisible(find.text('Add time window'));
    await tester.tap(find.text('Add time window'));
    await tester.pumpAndSettle();
    expect(find.text('Time windows must not overlap.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('apply-day')))
          .onPressed,
      isNull,
    );
  });
  testWidgets('closes an entire day with the exact custom branch message', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo);
    final edit = find.byKey(const ValueKey('edit-7'));
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.text('Saturday 21:00 to Sunday 21:00 · UAE'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mode-closed')));
    await tester.pumpAndSettle();
    final apply = find.byKey(const ValueKey('apply-day'));
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    final message = find.byKey(const ValueKey('branch-closure-message'));
    await tester.ensureVisible(message);
    await tester.enterText(message, 'Store Closed Today');
    await tester.pumpAndSettle();
    await _capture(tester, 'closed-day-editor');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('cycle-7')),
        matching: find.text('Store Closed Today'),
      ),
      findsOneWidget,
    );
    expect(repo.writes, 0);
    await tester.tap(find.byKey(const ValueKey('save-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    expect(
      repo.current.cyclePeriods(7).single.outcome,
      AdditionalCycleOutcome.closed,
    );
    expect(repo.current.cyclePeriods(1).any((p) => p.message != null), isFalse);
    await _capture(tester, 'sunday-closed-cycle');
    expect(repo.current.days[6].closureAt(0), 'Store Closed Today');
    expect(repo.current.days[6].closureAt(1439), 'Store Closed Today');
  });

  testWidgets(
    'stop Sunday from Saturday 21:00 through Sunday 20:59, save and reopen',
    (tester) async {
      final repo = _Repository();
      repo.current = repo.current
          .withDay(AdditionalDayRule(6, AdditionalRoutingMode.direct))
          .withDay(
            AdditionalDayRule(7, AdditionalRoutingMode.windows, const [
              AdditionalTimeWindow(1200, 1440),
            ]),
          );
      final original = repo.current;
      await _open(tester, repo, size: const Size(1460, 930));
      final stop = find.byKey(const ValueKey('stop-7'));
      await tester.ensureVisible(stop);
      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(find.text('Saturday 21:00 to Sunday 21:00'), findsOneWidget);
      final message = find.byKey(const ValueKey('stop-message'));
      await tester.enterText(message, '   ');
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('confirm-stop'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(message, 'Store Closed Today');
      await tester.pumpAndSettle();
      await _capture(tester, 'stop-sunday');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(repo.writes, 0);
      expect(find.text('Reopen'), findsOneWidget);
      expect(find.text('1 day changed · Not saved'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('save-schedule')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Saturday 21:00 to Sunday 21:00'),
        findsWidgets,
      );
      await tester.tap(find.text('Save schedule'));
      await tester.pumpAndSettle();
      expect(repo.writes, 1);
      expect(
        repo.current.days.take(6).map((d) => d.toJson()),
        original.days.take(6).map((d) => d.toJson()),
      );
      final saturday = DateTime.utc(2026, 12, 26, 17);
      expect(
        repo.current.directAt(saturday.subtract(const Duration(minutes: 1))),
        isTrue,
      );
      for (var i = -1; i <= 1440; i++) {
        final instant = saturday
            .add(Duration(minutes: i))
            .add(const Duration(hours: 7));
        final day = repo.current.days[instant.weekday - 1];
        expect(
          day.closureAt(instant.hour * 60 + instant.minute),
          i >= 0 && i < 1440 ? 'Store Closed Today' : null,
        );
      }
      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(find.text('Reopen Sunday'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('apply-day')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save-schedule')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save schedule'));
      await tester.pumpAndSettle();
      expect(repo.current.sameSchedule(original), isTrue);
    },
  );

  testWidgets(
    'Monday starts on Sunday and cancelling a mobile stop writes nothing',
    (tester) async {
      final repo = _Repository();
      await _open(tester, repo, size: const Size(390, 844), textScale: 1.4);
      await tester.tap(find.byKey(const ValueKey('stop-1')));
      await tester.pumpAndSettle();
      expect(find.text('Sunday 21:00 to Monday 21:00'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.writes, 0);
      expect(find.text('Saved schedule'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'small-screen preset is reachable from Edit schedule and leaves closed days intact',
    (tester) async {
      final repo = _Repository();
      repo.current = repo.current.withDay(
        AdditionalDayRule(
          2,
          AdditionalRoutingMode.closed,
          const [],
          const [],
          'Holiday',
        ),
      );
      await _open(tester, repo, size: const Size(390, 844));
      await tester.tap(find.text('Edit schedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set weekday Store hours'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply to weekdays'));
      await tester.pumpAndSettle();
      expect(find.text('4 days changed · Not saved'), findsOneWidget);
      expect(find.text('Holiday'), findsOneWidget);
      expect(repo.writes, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('closing hours split an open day and override direct routing', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo);
    final edit = find.byKey(const ValueKey('edit-6'));
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add closing hours'));
    await tester.tap(find.text('Add closing hours'));
    await tester.pumpAndSettle();
    final message = find.byKey(const ValueKey('branch-closure-message'));
    await tester.ensureVisible(message);
    await tester.enterText(message, 'Store closed for lunch');
    await tester.pumpAndSettle();
    final apply = find.byKey(const ValueKey('apply-day'));
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expand-6')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('cycle-6')),
        matching: find.text('Saturday 12:00 to Saturday 13:00'),
      ),
      findsOneWidget,
    );
    expect(find.text('Branch message: Store closed for lunch'), findsOneWidget);
    await _capture(tester, 'closing-hours');
    await tester.tap(find.byKey(const ValueKey('save-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    final saturday = repo.current.days[5];
    expect(saturday.directAt(899), isTrue);
    expect(saturday.closureAt(900), 'Store closed for lunch');
    expect(saturday.directAt(900), isFalse);
    expect(saturday.directAt(960), isTrue);
  });

  testWidgets('narrow page and editor remain usable at increased text size', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo, size: const Size(390, 844), textScale: 1.4);
    await _capture(tester, 'mobile');
    expect(tester.takeException(), isNull);
    await _editSunday(tester, 'windows');
    expect(tester.takeException(), isNull);
    expect(find.text('1 day changed · Not saved'), findsOneWidget);
  });
  testWidgets(
    'configuration navigation retains unsaved schedule without another read',
    (tester) async {
      final repo = _Repository();
      var selected = InventoryPageType.additionalSetting;
      late StateSetter change;
      tester.view.physicalSize = const Size(1500, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, set) {
                change = set;
                return InventoryOverviewStack(
                  selectedPage: selected,
                  pageBuilder: (_, page) =>
                      selected == InventoryPageType.additionalSetting
                      ? AdditionalSettingPage(repository: repo)
                      : const Text('Other configuration'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _editSunday(tester, 'direct');
      change(() => selected = InventoryPageType.branchSetting);
      await tester.pumpAndSettle();
      change(() => selected = InventoryPageType.additionalSetting);
      await tester.pumpAndSettle();
      expect(find.text('1 day changed · Not saved'), findsOneWidget);
      expect(repo.reads, 1);
    },
  );
}
