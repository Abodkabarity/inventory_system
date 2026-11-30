@TestOn('browser')
library;

// Browser test diagnostics and optional PNG capture are consumed by the runner.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'dart:ui_web' as ui_web;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/domain/entities/branch_setting.dart';
import 'package:daily_order/domain/entities/inventory_page.dart';
import 'package:daily_order/domain/repositories/inventory_repository.dart';
import 'package:daily_order/presentation/inventory_dashboard/bloc/inventory_bloc.dart';
import 'package:daily_order/presentation/inventory_dashboard/bloc/inventory_event.dart';
import 'package:daily_order/presentation/inventory_dashboard/bloc/inventory_state.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/branch_setting_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/inventory_overview_stack.dart';
import 'package:daily_order/presentation/widgets/inventory_dropdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

BranchSetting branch(int i) => BranchSetting.empty().copyWith(
  branchName: 'Branch ${i.toString().padLeft(3, '0')}',
  email: 'branch$i@example.test',
  zone: i.isEven ? 'East' : 'West',
  zoneManager: 'Manager ${i % 3}',
  zoneManagerEmail: 'manager${i % 3}@example.test',
  area: i.isEven ? 'Dubai' : 'Al Ain',
  branchType: i.isEven ? 'Online' : 'Retail',
  isActive: i.isEven,
  orderDays: i.isEven ? ['Mon', 'Wednesday'] : ['Friday'],
);

class _Repo implements InventoryRepository {
  final pending = <Completer<List<BranchSetting>>>[];
  int saves = 0;
  @override
  Future<List<BranchSetting>> fetchBranchSettings() {
    final c = Completer<List<BranchSetting>>();
    pending.add(c);
    return c.future;
  }

  @override
  Future<void> saveBranchSetting({
    required BranchSetting branch,
    String? originalBranchName,
  }) async {
    saves++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PageBloc extends Cubit<InventoryState> implements InventoryBloc {
  _PageBloc(List<BranchSetting> rows)
    : super(InventoryState.initial().copyWith(branchSettings: rows));
  int loads = 0;
  SaveBranchSetting? saved;
  @override
  void add(InventoryEvent e) {
    if (e is LoadBranchSettings) loads++;
    if (e is SaveBranchSetting) saved = e;
  }

  void update({
    List<BranchSetting>? rows,
    bool loading = false,
    String error = '',
  }) => emit(
    state.copyWith(
      branchSettings: rows,
      isBranchSettingsLoading: loading,
      branchSettingsError: error,
    ),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GlobalKey _previewKey = GlobalKey();

Finder get search => find.byWidgetPredicate(
  (w) =>
      w is TextField &&
      w.decoration?.hintText?.startsWith('Search branch,') == true,
);
Finder get rowList => find.byKey(const PageStorageKey('branch-settings-rows'));
String resultCount(WidgetTester t) =>
    t.widget<Text>(find.byKey(const ValueKey('branch-results-count'))).data!;
Future<void> select(WidgetTester t, String label, String value) async {
  final menu = t
      .widgetList<InventoryDropdown<String>>(
        find.byType(InventoryDropdown<String>),
      )
      .singleWhere((w) => w.label == label);
  menu.onChanged!(value);
  await t.pumpAndSettle();
}

Future<_PageBloc> _open(
  WidgetTester t, {
  int count = 500,
  Size size = const Size(1450, 900),
  Future<void> Function(List<BranchSetting>)? exporter,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final originalError = FlutterError.onError;
  FlutterError.onError = (details) {
    print('UI_FAILURE: ${details.exceptionAsString()}');
    originalError?.call(details);
  };
  addTearDown(() => FlutterError.onError = originalError);
  final bloc = _PageBloc(List.generate(count, branch));
  addTearDown(bloc.close);
  StoreBranchIdentityRegistry.groups.value = const {};
  addTearDown(() => StoreBranchIdentityRegistry.groups.value = const {});
  _previewKey = GlobalKey();
  await t.pumpWidget(
    MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: Scaffold(
        body: BlocProvider<InventoryBloc>.value(
          value: bloc,
          child: RepaintBoundary(
            key: _previewKey,
            child: exporter == null
                ? const BranchSettingPage()
                : BranchSettingPage(exporter: exporter),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return bloc;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      anonKey: 'test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient(
        (request) async => http.Response(
          '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    final font = await http.get(Uri.base.resolve('/canvaskit/roboto.ttf'));
    expect(font.statusCode, 200);
    ui_web.TestEnvironment.setUp(
      const ui_web.TestEnvironment(
        ignorePlatformMessages: true,
        forceTestFonts: false,
        disableFontFallbacks: true,
        keepSemanticsDisabledOnUpdate: true,
        defaultToTestUrlStrategy: true,
      ),
    );
    await (FontLoader(
      'Roboto',
    )..addFont(Future.value(ByteData.sublistView(font.bodyBytes)))).load();
    final icons = await http.get(
      Uri.base.resolve('/canvaskit/material-icons.otf'),
    );
    expect(icons.statusCode, 200);
    await (FontLoader(
      'MaterialIcons',
    )..addFont(Future.value(ByteData.sublistView(icons.bodyBytes)))).load();
  });
  tearDownAll(() => Supabase.instance.dispose());
  testWidgets(
    'Export includes all matched rows beyond viewport and freezes the selected scope',
    (t) async {
      final captured = <List<BranchSetting>>[];
      final done = Completer<void>();
      final bloc = await _open(
        t,
        count: 64,
        exporter: (rows) async {
          captured.add(rows);
          await done.future;
        },
      );
      await select(t, 'Status', 'Active');
      await t.tap(find.text('Export'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(captured.single.length, 32);
      expect(captured.single.every((b) => b.isActive), isTrue);
      expect(captured.single.last.branchName, 'Branch 062');
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Export'))
            .onPressed,
        isNull,
      );
      await t.enterText(search, 'Branch 000');
      await t.pump();
      expect(captured.single.length, 32);
      done.complete();
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Export'))
            .onPressed,
        isNotNull,
      );
      await t.enterText(search, 'missing');
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Export'))
            .onPressed,
        isNull,
      );
      expect(bloc.loads, 1);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    '500 branches mount only viewport rows; search and all filters stay local',
    (t) async {
      final bloc = await _open(t);
      expect(resultCount(t), '500 / 500');
      final mounted = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('branch-row-'),
      );
      expect(mounted.evaluate().length, lessThan(15));
      print('Mounted ${mounted.evaluate().length} rows of 500');
      expect(find.byKey(const ValueKey('branch-row-Branch 499')), findsNothing);
      final scroll = t.widget<ListView>(rowList).controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('branch-row-Branch 499')),
        findsOneWidget,
      );
      await t.enterText(search, 'Branch 498');
      await t.pumpAndSettle();
      expect(resultCount(t), '1 / 500');
      expect(scroll.offset, 0);
      expect(bloc.loads, 1);
      await t.enterText(search, '');
      await t.pumpAndSettle();
      await select(t, 'Status', 'Active');
      expect(resultCount(t), '250 / 500');
      await select(t, 'Order Day', 'Monday');
      expect(resultCount(t), '250 / 500');
      await select(t, 'Zone', 'East');
      await select(t, 'Zone Manager', 'Manager 0');
      await select(t, 'Area', 'Dubai');
      await select(t, 'Branch Type', 'Online');
      expect(resultCount(t), '84 / 500');
      expect(bloc.loads, 1);
      await t.tap(find.byTooltip('Clear filters'));
      await t.pumpAndSettle();
      expect(resultCount(t), '500 / 500');
      StoreBranchIdentityRegistry.groups.value = const {'BRANCH 498': '71'};
      await t.pumpAndSettle();
      await t.enterText(search, '71 Branch 498');
      await t.pumpAndSettle();
      expect(resultCount(t), '1 / 500');
      expect(
        find.byWidgetPredicate(
          (w) => w is SelectableText && w.data == '71 Branch 498',
        ),
        findsOneWidget,
      );
      // A background refresh keeps the existing searchable table usable.
      bloc.update(loading: true);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(rowList, findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      bloc.update(error: 'Refresh unavailable');
      await t.pumpAndSettle();
      expect(resultCount(t), '1 / 500');
      expect(rowList, findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'retains filters and both scroll positions on return, refreshes and isolates accounts',
    (t) async {
      t.view.physicalSize = const Size(1450, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final bloc = _PageBloc(List.generate(64, branch));
      addTearDown(bloc.close);
      var selected = InventoryPageType.branchSetting;
      var account = 'one';
      late StateSetter rebuild;
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: BlocProvider<InventoryBloc>.value(
            value: bloc,
            child: StatefulBuilder(
              builder: (_, set) {
                rebuild = set;
                return Scaffold(
                  body: InventoryOverviewStack(
                    key: ValueKey(account),
                    selectedPage: selected,
                    pageBuilder: (_, page) =>
                        selected == InventoryPageType.branchSetting
                        ? const BranchSettingPage()
                        : const Text('Other page'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(search, 'Branch');
      await select(t, 'Status', 'Active');
      final vertical = t.widget<ListView>(rowList).controller!;
      vertical.jumpTo(500);
      final horizontal = t
          .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .singleWhere(
            (w) => w.scrollDirection == Axis.horizontal && w.controller != null,
          )
          .controller!;
      horizontal.jumpTo(300);
      await t.pumpAndSettle();
      final originalState = t.state(find.byType(BranchSettingPage));
      rebuild(() => selected = InventoryPageType.dashboard);
      await t.pumpAndSettle();
      expect(find.byType(BranchSettingPage), findsNothing);
      rebuild(() => selected = InventoryPageType.branchSetting);
      await t.pumpAndSettle();
      expect(t.state(find.byType(BranchSettingPage)), same(originalState));
      expect(vertical.offset, 500);
      expect(horizontal.offset, 300);
      expect(resultCount(t), '32 / 64');
      expect(bloc.loads, 2);
      bloc.update(rows: List.generate(64, branch));
      await t.pumpAndSettle();
      expect(vertical.offset, 500);
      expect(horizontal.offset, 300);
      rebuild(() => account = 'two');
      await t.pumpAndSettle();
      expect(
        t.state(find.byType(BranchSettingPage)),
        isNot(same(originalState)),
      );
      expect(t.widget<TextField>(search).controller!.text, '');
      expect(resultCount(t), '64 / 64');
      expect(t.takeException(), isNull);
    },
  );

  for (final size in [
    const Size(1450, 900),
    const Size(700, 650),
    const Size(390, 700),
  ]) {
    testWidgets('bounded layout and usable results at $size', (t) async {
      await _open(t, count: 64, size: size);
      expect(resultCount(t), '64 / 64');
      expect(rowList, findsOneWidget);
      if (const bool.fromEnvironment('CAPTURE_BRANCH_PREVIEW')) {
        await t.runAsync(() async {
          final boundary =
              _previewKey.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          print(
            'BRANCH_PREVIEW_${size.width.toInt()}:${base64Encode(bytes!.buffer.asUint8List())}',
          );
          image.dispose();
        });
      }
      expect(t.getSize(rowList).height, greaterThan(120));
      final controls = t
          .widgetList<InventoryDropdown<String>>(
            find.byType(InventoryDropdown<String>),
          )
          .toList();
      final filterTops = [
        for (final control in controls) t.getTopLeft(find.byWidget(control)).dy,
      ];
      expect(filterTops.length, 6);
      expect(
        filterTops.every((top) => (top - filterTops.first).abs() < 1),
        isTrue,
      );
      expect(
        t.getTopLeft(search).dy,
        greaterThan(
          t
              .getBottomLeft(
                find.byKey(const ValueKey('branch-settings-filters')),
              )
              .dy,
        ),
      );
      final headings = find.byKey(
        const ValueKey('branch-settings-column-headings'),
      );
      expect(
        t.getTopLeft(headings).dy - t.getBottomLeft(search).dy,
        inInclusiveRange(0, 18),
      );
      for (final label in ['total', 'active', 'inactive']) {
        expect(
          t.getSize(find.byKey(ValueKey('branch-header-$label'))).height,
          76,
        );
      }
      expect(find.text('Total Branches'), findsNothing);
      expect(find.text('Active Branches'), findsNothing);
      if (size.width < 900) {
        expect(
          find.byKey(const ValueKey('branch-settings-filter-scroll')),
          findsOneWidget,
        );
        await select(t, 'Status', 'Active');
        expect(resultCount(t), '32 / 64');
      }
      await t.enterText(search, 'missing product');
      await t.pumpAndSettle();
      expect(find.text('No branches found.'), findsOneWidget);
      await t.enterText(search, 'Branch 002');
      await t.pumpAndSettle();
      expect(resultCount(t), '1 / 64');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('Edit preserves raw branch identity and existing limits', (
    t,
  ) async {
    final bloc = await _open(t, count: 4);
    StoreBranchIdentityRegistry.groups.value = const {'BRANCH 000': '71'};
    await t.pumpAndSettle();
    final horizontal = t
        .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .singleWhere(
          (w) => w.scrollDirection == Axis.horizontal && w.controller != null,
        )
        .controller!;
    horizontal.jumpTo(horizontal.position.maxScrollExtent);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Edit 71 Branch 000'));
    await t.pumpAndSettle();
    expect(find.text('Edit Branch Setting'), findsOneWidget);
    await t.tap(find.text('Save Branch'));
    await t.pumpAndSettle();
    expect(bloc.saved!.originalBranchName, 'Branch 000');
    expect(bloc.saved!.branch.branchName, 'Branch 000');
    expect(bloc.saved!.branch.maxAdjLimit, branch(0).maxAdjLimit);
    expect(bloc.saved!.branch.orderDays, branch(0).orderDays);
    expect(t.takeException(), isNull);
  });

  test(
    'Bloc deduplicates pending reads and fences reads older than a save',
    () async {
      final repo = _Repo();
      final bloc = InventoryBloc(repo);
      addTearDown(bloc.close);
      bloc.add(LoadBranchSettings());
      await Future<void>.delayed(Duration.zero);
      bloc.add(LoadBranchSettings());
      await Future<void>.delayed(Duration.zero);
      expect(repo.pending.length, 1);
      bloc.add(
        SaveBranchSetting(
          branch: branch(1),
          originalBranchName: branch(1).branchName,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(repo.pending.length, 2);
      final saved = bloc.stream.firstWhere((s) => !s.isBranchSettingsSaving);
      repo.pending[1].complete([branch(1)]);
      await saved;
      repo.pending[0].complete([branch(0)]);
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.branchSettings.single.branchName, branch(1).branchName);
      expect(bloc.state.isBranchSettingsLoading, false);
      expect(repo.saves, 1);

      // An old failed read must not report a failure after a newer save.
      bloc.add(LoadBranchSettings());
      await Future<void>.delayed(Duration.zero);
      bloc.add(
        SaveBranchSetting(
          branch: branch(2),
          originalBranchName: branch(2).branchName,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final newerSave = bloc.stream.firstWhere(
        (s) => !s.isBranchSettingsSaving,
      );
      repo.pending[3].complete([branch(2)]);
      await newerSave;
      repo.pending[2].completeError(StateError('Old read failed'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state.branchSettings.single.branchName, branch(2).branchName);
      expect(bloc.state.branchSettingsError, isEmpty);

      // A current refresh failure is recoverable and retains the last rows.
      bloc.add(LoadBranchSettings());
      await Future<void>.delayed(Duration.zero);
      final failedRead = bloc.stream.firstWhere(
        (s) => s.branchSettingsError.isNotEmpty,
      );
      repo.pending[4].completeError(StateError('Offline'));
      await failedRead;
      expect(bloc.state.isBranchSettingsLoading, false);
      expect(bloc.state.branchSettings.single.branchName, branch(2).branchName);
    },
  );
}
