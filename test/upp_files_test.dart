import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:daily_order/core/theme/app_button_colors.dart';
import 'package:daily_order/core/utils/upp_file_csv.dart';
import 'package:daily_order/data/datasources/remote/upp_files_remote_ds.dart';
import 'package:daily_order/domain/entities/upp_file.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/upp_files_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/upp_file_import_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _row(int i) => {
  'source_row': i,
  'facility_identifier': '001',
  'product_identifier': 'D$i',
  'total_quantity': '123.4567890123456789',
};

class _Repository implements UppFilesRepository {
  int applies = 0, reads = 0, validations = 0;
  int expected = 0;
  final batches = <int>[];
  final ready = Completer<void>();
  bool failValidation = false;
  UppFileImport job(String status) => UppFileImport({
    'id': 'test',
    'status': status,
    'file_name': 'test.csv',
    'expected_rows': expected,
    'review_after': 0,
    'summary': {'mode': 'replace', 'records': expected},
  });
  @override
  Future<List<UppFileOverview>> overview() async {
    reads++;
    return [
      for (final f in uppFileDefinitions)
        UppFileOverview(
          f,
          [38047, 73300, 1543][uppFileDefinitions.indexOf(f)],
          null,
        ),
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> exportRows(
    UppFileDefinition file, {
    void Function(int, int)? onProgress,
  }) async {
    onProgress?.call(1, 1);
    return [_row(1)];
  }

  @override
  Future<UppFileImport> beginImport(
    UppFileDefinition file,
    String name,
    String hash,
    int rows,
  ) async {
    expected = rows;
    return job('uploading');
  }

  @override
  Future<void> stage(
    UppFileDefinition file,
    String id,
    List<Map<String, dynamic>> rows,
  ) async {
    batches.add(rows.length);
  }

  @override
  Future<UppFileImport> validate(UppFileDefinition file, String id) async {
    validations++;
    if (failValidation) {
      failValidation = false;
      throw const PostgrestException(message: 'timeout', code: '57014');
    }
    if (!ready.isCompleted) ready.complete();
    return job('reviewed');
  }

  @override
  Future<UppFileImport> apply(UppFileDefinition file, String id) async {
    applies++;
    return job('applied');
  }

  @override
  Future<List<UppFileChange>> changes(
    UppFileDefinition file,
    UppFileImport job,
  ) async => [
    UppFileChange({
      'id': 1,
      'row_key': '["001", "D1"]',
      'kind': 'updated',
      'fields': ['total_quantity'],
      'before_row': {'total_quantity': '1.0000'},
      'after_row': {'total_quantity': '2.0000'},
    }),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final folder = Directory(
    'C:/Users/abdulrahim/OneDrive - Al Ain Pharmacy/INVENTORY INDEX BACKUP/Copy Files - To Delete/UPP Data',
  );
  test(
    'all three original CSV files round trip with exact headers and values',
    () async {
      final names = [
        'all_disbursements_2026-11-18_08-33-06.csv',
        'fulfillments_2026-11-18_08-36-48.csv',
        'pending_replenishments.csv',
      ];
      final counts = [38047, 73300, 1543];
      for (var i = 0; i < names.length; i++) {
        final file = uppFileDefinitions[i];
        final parsed = await UppFileCsv.parse(
          file,
          await File('${folder.path}/${names[i]}').readAsBytes(),
        );
        expect(parsed.rows.length, counts[i]);
        final output = await UppFileCsv.encode(file, parsed.rows);
        expect(
          utf8.decode(output).split('\r\n').first,
          file.fields.map((f) => f.label).join(','),
        );
        expect((await UppFileCsv.parse(file, output)).rows, parsed.rows);
        expect(file.exportName, '${file.table}.csv');
      }
    },
    skip: ![
      'all_disbursements_2026-11-18_08-33-06.csv',
      'fulfillments_2026-11-18_08-36-48.csv',
      'pending_replenishments.csv',
    ].every((name) => File('${folder.path}/$name').existsSync()),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'quoted commas, quotes, Unicode, newlines, codes and exact decimal precision survive',
    () async {
      final f = uppFileDefinitions.first;
      final rows = [
        {..._row(1), 'facility_identifier': '00,1"A\nالعين'},
      ];
      final output = await UppFileCsv.encode(f, rows);
      final parsed = await UppFileCsv.parse(
        f,
        Uint8List.fromList([239, 187, 191, ...output]),
      );
      expect(parsed.rows, rows);
      expect(parsed.rows.single['total_quantity'], '123.4567890123456789');
    },
  );
  test(
    'wrong templates, malformed quoting, duplicate identities and invalid dates are rejected',
    () async {
      final f = uppFileDefinitions.first;
      Future<void> invalid(UppFileDefinition f, String text) async =>
          expectLater(
            UppFileCsv.parse(f, Uint8List.fromList(utf8.encode(text))),
            throwsFormatException,
          );
      await invalid(
        f,
        'Product Identifier,Facility Identifier,Total Quantity\r\nD1,001,1',
      );
      await invalid(
        f,
        'Facility Identifier,Product Identifier,Total Quantity\r\n001,"D1,1',
      );
      await invalid(
        f,
        'Facility Identifier,Product Identifier,Total Quantity\r\n001,D1,1\r\n001,D1,2',
      );
      await invalid(
        f,
        'Facility Identifier,Product Identifier,Total Quantity\r\n001,D1,NaN',
      );
      await invalid(
        f,
        'Facility Identifier,Product Identifier,Total Quantity\r\n',
      );
      final r = uppFileDefinitions.last;
      await invalid(
        r,
        'Provider,Drug Code,Drug Generic Name,To be Replenished,Exported On\r\nP,D,Test,1,2026-02-30 12:00:00',
      );
    },
  );
  test('change report contains old and new values', () async {
    final r = _Repository()..expected = 1;
    final bytes = await UppFileCsv.report(
      uppFileDefinitions.first,
      r.job('reviewed'),
      await r.changes(uppFileDefinitions.first, r.job('reviewed')),
    );
    final text = utf8.decode(bytes);
    expect(
      text,
      allOf(
        contains('Before,After'),
        contains('1.0000,2.0000'),
        contains('Total Quantity'),
      ),
    );
  });
  test('button contrast follows the actual background', () {
    expect(AppButtonColors.foreground(const Color(0xFF392447)), Colors.white);
    expect(AppButtonColors.foreground(Colors.white), Colors.black);
    expect(AppButtonColors.foreground(Colors.transparent), Colors.black);
    expect(AppButtonColors.foreground(null), Colors.black);
  });
  test(
    'export uses 4000-row cursors and rejects incomplete or changed snapshots',
    () async {
      var mode = 'ok';
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test',
        httpClient: MockClient((request) async {
          final p = (jsonDecode(request.body) as Map)['p_payload'] as Map;
          expect(p['limit'], 4000);
          final after = p['after'] as int;
          final rows = after == 0
              ? [_row(1)]
              : mode == 'missing'
              ? []
              : [_row(2)];
          return http.Response(
            jsonEncode({
              'snapshot': after > 0 && mode == 'changed' ? 'new' : 'old',
              'total': 2,
              'rows': rows,
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final repository = UppFilesRemoteDs(client);
      expect((await repository.exportRows(uppFileDefinitions.first)).length, 2);
      mode = 'missing';
      await expectLater(
        repository.exportRows(uppFileDefinitions.first),
        throwsStateError,
      );
      mode = 'changed';
      await expectLater(
        repository.exportRows(uppFileDefinitions.first),
        throwsStateError,
      );
      await client.dispose();
    },
  );
  testWidgets(
    '4000-row file upload validates once then replaces without comparison or report',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final f = uppFileDefinitions.first, r = _Repository();
      final bytes = await tester.runAsync(
        () => UppFileCsv.encode(f, [for (var i = 1; i <= 4001; i++) _row(i)]),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UppFileImportDialog(
              file: f,
              repository: r,
              fileName: 'test.csv',
              bytes: bytes!,
            ),
          ),
        ),
      );
      for (var i = 0; i < 80 && !r.ready.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      expect(r.batches, [4000, 1]);
      expect(r.validations, 1);
      expect(r.applies, 0);
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('upp-file-apply')),
      );
      expect(button.style!.foregroundColor!.resolve({}), Colors.white);
      expect(find.text('Export report'), findsNothing);
      expect(find.text('Not in file'), findsNothing);
      expect(find.text('Records before:'), findsNothing);
      expect(
        find.textContaining('Records absent from this file will be removed'),
        findsOneWidget,
      );
      await tester.tap(find.text('Import & replace'));
      await tester.pumpAndSettle();
      expect(r.applies, 1);
      expect(find.text('Import completed'), findsOneWidget);
      expect(
        find.textContaining('Only records from this file'),
        findsOneWidget,
      );
      expect(find.byType(DataTable), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('retry after validation timeout resumes without reuploading', (
    tester,
  ) async {
    final f = uppFileDefinitions.first,
        r = _Repository()..failValidation = true;
    final bytes = await tester.runAsync(() => UppFileCsv.encode(f, [_row(1)]));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UppFileImportDialog(
            file: f,
            repository: r,
            fileName: 'test.csv',
            bytes: bytes!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(r.batches, [1]);
    expect(r.applies, 0);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(r.batches, [1]);
    expect(find.text('Import & replace'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'desktop and phone render three cards, exactly Import/Export actions and no table',
    (tester) async {
      final preview = Platform.environment['UPP_FILES_PREVIEW_DIR'];
      if (preview != null) {
        for (final font in {
          'Roboto': 'Roboto-Regular.ttf',
          'MaterialIcons': 'MaterialIcons-Regular.otf',
        }.entries) {
          final files = [
            File(
              'C:/flutter/bin/cache/artifacts/material_fonts/${font.value.toLowerCase()}',
            ),
            File(
              'validation/stock_current_preview_fonts_20261029/${font.value}',
            ),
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
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                useMaterial3: true,
                fontFamily: preview == null ? null : 'Roboto',
              ),
              home: Scaffold(body: UppFilesPage(repository: _Repository())),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Import'), findsNWidgets(3));
        expect(find.text('Export'), findsNWidgets(3));
        expect(find.byType(DataTable), findsNothing);
        expect(tester.takeException(), isNull);
        final import = tester.widget<FilledButton>(
          find.byKey(const ValueKey('upp-import-disbursements')),
        );
        final export = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('upp-export-disbursements')),
        );
        expect(import.style!.foregroundColor!.resolve({}), Colors.white);
        expect(export.style!.foregroundColor!.resolve({}), Colors.black);
        if (preview != null) {
          await tester.runAsync(() async {
            final image =
                await (key.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(preview).create(recursive: true);
            await File(
              '$preview/upp_files_${size.width.toInt()}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        final dialogKey = GlobalKey();
        final file = uppFileDefinitions.first;
        final bytes = await tester.runAsync(
          () => UppFileCsv.encode(file, [_row(1)]),
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: dialogKey,
            child: MaterialApp(
              theme: ThemeData(fontFamily: preview == null ? null : 'Roboto'),
              home: Scaffold(
                body: UppFileImportDialog(
                  file: file,
                  repository: _Repository(),
                  fileName: 'latest.csv',
                  bytes: bytes!,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Import & replace'), findsOneWidget);
        expect(find.text('Export report'), findsNothing);
        expect(tester.takeException(), isNull);
        if (preview != null) {
          await tester.runAsync(() async {
            final image =
                await (dialogKey.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File(
              '$preview/upp_replace_dialog_${size.width.toInt()}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );
}
