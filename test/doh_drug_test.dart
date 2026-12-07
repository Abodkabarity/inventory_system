import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:daily_order/core/utils/doh_drug_workbook.dart';
import 'package:daily_order/core/config/data_batch_config.dart';
import 'package:daily_order/core/config/stock_management_load_config.dart';
import 'package:daily_order/core/utils/doh_drug_export.dart';
import 'package:daily_order/data/datasources/remote/doh_drug_remote_ds.dart';
import 'package:daily_order/domain/entities/doh_drug.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/doh_drug_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/doh_drug_import_dialog.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/doh_drug_report.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';

Map<String, dynamic> _row(
  String code, {
  String name = 'Alpha tablets',
  String status = 'Active',
}) => {
  for (final field in dohDrugFields) field.key: null,
  'source_row': 1,
  'drug_code': code,
  'package_name': name,
  'status': status,
  'strength': '780,132,25',
  'package_size': '001 x 20',
  'package_price_to_public': '123.4567890123456789',
  'unit_markup': '0.00000000000001',
  'upp_effective_date': '2026-11-02',
  'last_change_date': '2026-10-29',
  'upp_scope': 'Yes',
};

Future<Uint8List> _file(List<Map<String, dynamic>> rows) =>
    DohDrugWorkbook.build(
      rows: rows.map(DohDrug.new).toList(),
      releaseDate: '2026-10-29',
      effectiveDate: '2026-11-02',
    );

Uint8List _alter(Uint8List bytes, String before, String after) {
  final output = Archive();
  for (final part in ZipDecoder().decodeBytes(bytes).files) {
    if (part.name == 'xl/worksheets/sheet2.xml') {
      final data = utf8.encode(
        utf8.decode(part.content).replaceFirst(before, after),
      );
      output.addFile(ArchiveFile(part.name, data.length, data));
    } else {
      output.addFile(part);
    }
  }
  return Uint8List.fromList(ZipEncoder().encode(output));
}

class _Repository implements DohDrugRepository {
  int reads = 0, applies = 0;
  final ready = Completer<void>();
  final staged = <Map<String, dynamic>>[];
  final batches = <int>[];
  final change = DohDrugChange({
    'id': 1,
    'drug_code': '0001',
    'kind': 'updated',
    'fields': ['package_price_to_public'],
    'before_row': {
      'package_name': 'Alpha tablets',
      'package_price_to_public': '10.12',
    },
    'after_row': {
      'package_name': 'Alpha tablets',
      'package_price_to_public': '11.12',
    },
  });
  DohDrugImport job(String status) => DohDrugImport({
    'id': 'test',
    'file_name': 'Drugs.xlsx',
    'status': status,
    'release_date': '2026-10-29',
    'effective_date': '2026-11-02',
    'summary': {
      'updated': 1,
      'added': 0,
      'unchanged': 0,
      'not_in_file': 0,
      'report_rows': 1,
      'before_total': 2,
      'after_total': 2,
      'before_release_date': '2026-09-01',
      'after_release_date': '2026-10-29',
      'before_effective_date': '2026-09-02',
      'after_effective_date': '2026-11-02',
    },
  });
  @override
  Future<DohDrugRegister> fetchAll({
    void Function(int, int)? onProgress,
  }) async {
    reads++;
    onProgress?.call(2, 2);
    return DohDrugRegister(
      [
        DohDrug(_row('0001')),
        DohDrug({
          ..._row('0002', name: 'Beta syrup', status: 'Deleted'),
          'source_row': 2,
        }),
      ],
      {
        'total': 2,
        'active': 1,
        'grace': 0,
        'deleted': 1,
        'statuses': ['Active', 'Deleted'],
        'release_date': '2026-10-29',
        'effective_date': '2026-11-02',
      },
    );
  }

  @override
  Future<DohDrugImport> beginImport({
    required String fileName,
    required String fileHash,
    required String releaseDate,
    required String effectiveDate,
    required int rowCount,
  }) async => job('uploading');
  @override
  Future<void> stageRows(String id, List<Map<String, dynamic>> rows) async {
    batches.add(rows.length);
    staged.addAll(rows);
  }

  @override
  Future<DohDrugImport> review(
    String id, {
    void Function(int, int)? onProgress,
  }) async {
    if (!ready.isCompleted) ready.complete();
    return job('reviewed');
  }

  @override
  Future<DohDrugImport> apply(String id) async {
    applies++;
    return job('applied');
  }

  @override
  Future<List<DohDrugImport>> imports() async => [job('applied')];
  @override
  Future<List<DohDrugChange>> changes(DohDrugImport job) async => [change];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final codeChange = DohDrugChange({
    'id': 2,
    'drug_code': 'NEW-002',
    'kind': 'code_changed',
    'before_row': {..._row('OLD-001'), 'package_price_to_public': '10.12'},
    'after_row': {..._row('NEW-002'), 'package_price_to_public': '11.12'},
    'fields': ['drug_code', 'package_price_to_public'],
  });
  final removed = DohDrugChange({
    'id': 3,
    'drug_code': 'REMOVED-003',
    'kind': 'removed',
    'before_row': _row('REMOVED-003', name: 'Removed syrup'),
    'after_row': null,
    'fields': [for (final field in dohDrugFields) field.key],
  });
  final snapshotJob = DohDrugImport({
    ..._Repository().job('reviewed').values,
    'summary': {
      'mode': 'snapshot',
      'added': 0,
      'updated': 0,
      'unchanged': 0,
      'removed': 1,
      'code_changed': 1,
      'before_total': 2,
      'after_total': 1,
      'report_rows': 2,
    },
  });

  test('snapshot report exports removed values and both Drug Codes', () async {
    final bytes = await DohDrugExport.reportBytes(snapshotJob, [
      codeChange,
      removed,
    ]);
    final archive = ZipDecoder().decodeBytes(bytes);
    final strings = utf8.decode(
      archive.findFile('xl/sharedStrings.xml')!.content,
    );
    expect(
      strings,
      allOf([
        contains('Removed drugs'),
        contains('Drug Code changes'),
        contains('OLD-001'),
        contains('NEW-002'),
        contains('REMOVED-003'),
        contains('Removed syrup'),
        contains('10.12'),
        contains('11.12'),
      ]),
    );
    expect(strings, isNot(contains('Absent from file (retained)')));
  });

  test(
    'remote review uses shared batches, follows progress and rejects stalled replies',
    () async {
      var calls = 0;
      var stalled = false;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          expect(body['p_action'], 'review');
          expect(body['p_payload']['limit'], DataBatchConfig.batchSize);
          calls++;
          final done = stalled ? 0 : (calls - 1) * DataBatchConfig.batchSize;
          return http.Response(
            jsonEncode({
              ..._Repository()
                  .job(calls == 3 && !stalled ? 'reviewed' : 'reviewing')
                  .values,
              'summary': {
                'review_phase': 'new',
                'review_cursor': done,
                'reviewed_rows': done,
                'review_total': DataBatchConfig.batchSize * 2,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      final progress = <int>[];
      final repository = DohDrugRemoteDs(client);
      expect(
        (await repository.review(
          'test',
          onProgress: (done, _) => progress.add(done),
        )).status,
        'reviewed',
      );
      expect(calls, 3);
      expect(progress, [
        0,
        DataBatchConfig.batchSize,
        DataBatchConfig.batchSize * 2,
      ]);
      calls = 0;
      stalled = true;
      await expectLater(repository.review('test'), throwsStateError);
      expect(calls, 2);
      await client.dispose();
    },
  );

  testWidgets(
    'snapshot report finds previous code and shows removed records on phone and desktop',
    (tester) async {
      final preview = Platform.environment['DOH_PREVIEW_DIR'];
      if (preview != null) {
        for (final font in {
          'Roboto': 'Roboto-Regular.ttf',
          'MaterialIcons': 'MaterialIcons-Regular.otf',
        }.entries) {
          final file = File(
            'validation/stock_current_preview_fonts_20261029/${font.value}',
          );
          if (file.existsSync()) {
            await (FontLoader(font.key)..addFont(
                  Future.value(ByteData.sublistView(file.readAsBytesSync())),
                ))
                .load();
          }
        }
      }
      for (final size in [const Size(1440, 950), const Size(430, 950)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        final previewKey = GlobalKey();
        Future<void> capture(String name) async {
          if (preview == null) return;
          await tester.runAsync(() async {
            final image =
                await (previewKey.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(preview).create(recursive: true);
            await File(
              '$preview/${name}_${size.width.toInt()}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        await tester.pumpWidget(
          RepaintBoundary(
            key: previewKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                useMaterial3: true,
                fontFamily: preview == null ? null : 'Roboto',
              ),
              home: Scaffold(
                body: DohDrugReport(
                  job: snapshotJob,
                  changes: [codeChange, removed],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await capture('doh_snapshot_report');
        expect(
          find.textContaining('This file replaces the complete catalog'),
          findsOneWidget,
        );
        await tester.enterText(find.byType(TextField), 'OLD-001');
        await tester.pumpAndSettle();
        expect(find.text('Alpha tablets'), findsOneWidget);
        expect(find.text('Removed syrup'), findsNothing);
        await tester.tap(find.text('Alpha tablets'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(Table),
            matching: find.text('OLD-001'),
          ),
          findsOneWidget,
        );
        expect(find.text('NEW-002'), findsOneWidget);
        expect(find.text('10.12'), findsOneWidget);
        expect(find.text('11.12'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture('doh_code_change');
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '');
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Removed').last);
        await tester.pumpAndSettle();
        expect(find.text('Removed syrup'), findsOneWidget);
        expect(find.text('Alpha tablets'), findsNothing);
        await tester.tap(find.text('Removed syrup'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Applying this import will remove'),
          findsOneWidget,
        );
        expect(find.text('REMOVED-003'), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );

  testWidgets('legacy history keeps its original retained semantics', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DohDrugReport(
            job: _Repository().job('applied'),
            changes: [
              DohDrugChange({
                'id': 1,
                'drug_code': 'LEGACY',
                'kind': 'not_in_file',
                'fields': <String>[],
                'before_row': {'package_name': 'Legacy medicine'},
                'after_row': {'package_name': 'Legacy medicine'},
              }),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Historical import:'), findsOneWidget);
    expect(find.text('Retained'), findsOneWidget);
    await tester.tap(find.text('Legacy medicine'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('historical import retained this drug'),
      findsOneWidget,
    );
  });

  test('XML Windows newlines do not create false drug changes', () async {
    final bytes = await _file([_row('0001', name: 'Alpha\nBeta')]);
    final parsed = await DohDrugWorkbook.parse(
      _alter(bytes, 'Alpha\nBeta', 'Alpha\r\nBeta'),
    );
    expect(parsed.rows.single['package_name'], 'Alpha\nBeta');
  });

  test(
    'exact template round trip preserves codes, compound strength, precision and dates',
    () async {
      final bytes = await _file([_row('0001')]);
      final parsed = await DohDrugWorkbook.parse(bytes);
      expect(parsed.rows.single, _row('0001'));
      expect(parsed.releaseDate, '2026-10-29');
      expect(parsed.effectiveDate, '2026-11-02');
      final parts = ZipDecoder().decodeBytes(bytes);
      expect(
        utf8.decode(parts.findFile('xl/workbook.xml')!.content),
        allOf(contains('Version'), contains('Drugs')),
      );
      expect(dohDrugFields.length, 32);
      final sheet = utf8.decode(
        parts.findFile('xl/worksheets/sheet2.xml')!.content,
      );
      expect(sheet, contains('<v>123.4567890123456789</v>'));
      expect(sheet, contains('s="'));
    },
  );

  test(
    'wrong headers, duplicate drug codes and formula cells are rejected',
    () async {
      final bytes = await _file([_row('0001')]);
      await expectLater(
        DohDrugWorkbook.parse(_alter(bytes, '>Drug Code<', '>Item Code<')),
        throwsFormatException,
      );
      await expectLater(
        DohDrugWorkbook.parse(await _file([_row('0001'), _row('0001')])),
        throwsFormatException,
      );
      await expectLater(
        DohDrugWorkbook.parse(
          _alter(bytes, '<v>123.4567890123456789</v>', '<f>1+1</f><v>2</v>'),
        ),
        throwsFormatException,
      );
    },
  );

  final original = File('C:/Users/abdulrahim/Downloads/Drugs (1).xlsx');
  test(
    'actual attached workbook parses every drug without losing compound strength',
    () async {
      final parsed = await DohDrugWorkbook.parse(await original.readAsBytes());
      expect(parsed.rows.length, 23592);
      expect(parsed.rows.map((r) => r['drug_code']).toSet().length, 23592);
      expect(parsed.rows.any((r) => r['strength'] == '780,132,25'), isTrue);
      expect(parsed.rows.any((r) => r['strength'] == '1,0.365'), isTrue);
      expect(parsed.releaseDate, '2026-10-29');
      expect(parsed.effectiveDate, '2026-11-02');
      final output = await _file(parsed.rows);
      final again = await DohDrugWorkbook.parse(output);
      expect(again.rows, parsed.rows);
    },
    skip: !original.existsSync(),
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('report exports field-level before and after values', () async {
    final repository = _Repository();
    final bytes = await DohDrugExport.reportBytes(repository.job('reviewed'), [
      repository.change,
    ]);
    final parts = ZipDecoder().decodeBytes(bytes);
    final strings = utf8.decode(
      parts.findFile('xl/sharedStrings.xml')!.content,
    );
    expect(
      strings,
      allOf(
        contains('Before'),
        contains('After'),
        contains('10.12'),
        contains('11.12'),
        contains('Package Price to Public'),
      ),
    );
  });

  test(
    'remote reads use the shared 4000-row batches and reject incomplete or changed snapshots',
    () async {
      var calls = 0, mode = 'complete';
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          final p = body['p_payload'] as Map;
          expect(p['limit'], DataBatchConfig.batchSize);
          calls++;
          final after = p['after'] as int;
          final rows = after == 0
              ? [_row('0001')]
              : mode == 'incomplete'
              ? []
              : [
                  {..._row('0002'), 'source_row': 2},
                ];
          return http.Response(
            jsonEncode({
              'snapshot': after > 0 && mode == 'changed' ? 'new' : 'stable',
              'summary': {'total': 2},
              'rows': rows,
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      final repository = DohDrugRemoteDs(client);
      expect((await repository.fetchAll()).rows.length, 2);
      expect(calls, 2);
      mode = 'incomplete';
      await expectLater(repository.fetchAll(), throwsStateError);
      mode = 'changed';
      await expectLater(repository.fetchAll(), throwsStateError);
      await client.dispose();
    },
  );

  testWidgets(
    'page filters, exports displayed rows, and has the exact 32 columns',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      List<DohDrug>? exported;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DohDrugPage(
              repository: _Repository(),
              onExport: (rows, _) async {
                exported = rows;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      final importStyle = tester
          .widget<FilledButton>(find.byKey(const ValueKey('doh-import')))
          .style!;
      for (final states in [
        <WidgetState>{},
        {WidgetState.disabled},
      ]) {
        expect(importStyle.foregroundColor!.resolve(states), Colors.white);
        expect(importStyle.iconColor!.resolve(states), Colors.white);
      }
      expect(
        grid.columns.map((c) => c.columnName),
        dohDrugFields.map((f) => f.key),
      );
      await tester.enterText(find.byKey(const ValueKey('doh-search')), 'Beta');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      expect(exported!.single.code, '0002');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'import previews before applying and exposes old/new field values',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final bytes = await tester.runAsync(() => _file([_row('0001')]));
      final repository = _Repository();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DohDrugImportDialog(
              repository: repository,
              fileName: 'Drugs.xlsx',
              bytes: bytes!,
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pumpAndSettle();
      expect(repository.applies, 0);
      expect(repository.staged.length, 1);
      expect(find.text('Export report'), findsOneWidget);
      final applyButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('doh-apply-import')),
      );
      expect(applyButton.style!.foregroundColor!.resolve({}), Colors.white);
      await tester.tap(find.text('Alpha tablets'));
      await tester.pumpAndSettle();
      expect(find.text('Before'), findsOneWidget);
      expect(find.text('After'), findsOneWidget);
      expect(find.text('10.12'), findsOneWidget);
      expect(find.text('11.12'), findsOneWidget);
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('doh-apply-import')));
      await tester.pumpAndSettle();
      expect(repository.applies, 1);
      expect(find.text('Import completed'), findsOneWidget);
      expect(find.text('Apply updates'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('import stages 4000 rows plus the remainder without loss', (
    tester,
  ) async {
    expect(DataBatchConfig.batchSize, 4000);
    expect(StockManagementLoadConfig.batchSize, DataBatchConfig.batchSize);
    tester.view.physicalSize = const Size(1440, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final bytes = await tester.runAsync(
      () => _file([for (var i = 0; i < 4001; i++) _row('D$i')]),
    );
    final repository = _Repository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DohDrugImportDialog(
            repository: repository,
            fileName: 'Drugs.xlsx',
            bytes: bytes!,
          ),
        ),
      ),
    );
    for (var i = 0; i < 80 && !repository.ready.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(repository.ready.isCompleted, isTrue);
    await tester.pumpAndSettle();
    expect(repository.batches, [4000, 1]);
    expect(repository.staged.map((r) => r['drug_code']).toSet().length, 4001);
    expect(repository.applies, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop and phone layouts with saved report remain usable', (
    tester,
  ) async {
    final preview = Platform.environment['DOH_PREVIEW_DIR'];
    if (preview != null) {
      for (final name in ['UnsortIcon', 'FilterIcon']) {
        await (FontLoader('packages/syncfusion_flutter_datagrid/$name')
              ..addFont(
                rootBundle.load(
                  'packages/syncfusion_flutter_datagrid/assets/font/$name.ttf',
                ),
              ))
            .load();
      }
      for (final font in {
        'Roboto': 'Roboto-Regular.ttf',
        'MaterialIcons': 'MaterialIcons-Regular.otf',
      }.entries) {
        final files = [
          File(
            'C:/flutter/bin/cache/artifacts/material_fonts/${font.value.toLowerCase()}',
          ),
          File('validation/stock_current_preview_fonts_20261029/${font.value}'),
        ];
        final file = files.where((f) => f.existsSync()).firstOrNull;
        if (file != null) {
          await (FontLoader(font.key)..addFont(
                Future.value(ByteData.sublistView(file.readAsBytesSync())),
              ))
              .load();
        }
      }
    }
    for (final size in [const Size(1440, 950), const Size(430, 950)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final key = GlobalKey();
      final repository = _Repository();
      Future<void> capture(String name) async {
        if (preview == null) return;
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(preview).create(recursive: true);
          await File(
            '$preview/${name}_${size.width.toInt()}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              fontFamily: preview == null ? null : 'Roboto',
            ),
            home: Scaffold(body: DohDrugPage(repository: repository)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture('doh_drug');
      await tester.tap(find.byTooltip('Import history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Drugs.xlsx'));
      await tester.pumpAndSettle();
      expect(find.byType(DohDrugReport), findsOneWidget);
      expect(find.text('Export report'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture('doh_report');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
