import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:daily_order/core/utils/upp_tibah_refill_export.dart';
import 'package:daily_order/data/datasources/remote/upp_tibah_refill_remote_ds.dart';
import 'package:daily_order/domain/entities/upp_tibah_refill.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/upp_tibah_refill_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/upp_tibah_refill_grid.dart';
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
  String pending = '10',
  String supplier = 'Supplier A',
}) => {
  'item_code': code,
  'item_name': name,
  'tibah_sales': '100',
  'disbursements': '80',
  'tibah_mrn': '5',
  'dvn_from_apg': '30',
  'unit_cost': '12.500001',
  'total_value': '437.500035',
  'supply_from_apg_pct': '0.375',
  'total_pending_supply': '50',
  'tibah_sales_vs_apg': '0.08',
  'actual_pending_qty': pending,
  'total_pending_supply_2': '70',
  'actual_pending_qty_2': '20',
  'rafed_last_week': '2',
  'shortage_qty': '500',
  'total_sales_qty': '1000',
  'total_mrn_qty': '500',
  'fulfillment_pct': '0.5',
  'upp_scope': 'Yes',
  'included_thiqa': 'Yes',
  'included_basic': 'No',
  'category': 'Medicine',
  'sub_category': 'Tablets',
  'supplier': supplier,
  'barcode': '000123',
  'store_classification': 'Normal',
  'current_drug_code': 'D-001',
  'index_drug_codes': ['D-001', 'OLD-001'],
  'has_activity': true,
  'has_index': true,
  'missing_doh': false,
  'missing_cost': false,
};
Map<String, dynamic> _generation() => {
  'id': 'generation-1',
  'as_of': '2026-11-25',
  'built_at': '2026-11-25T12:00:00+00:00',
  'summary': {'total': 2},
  'sources': {
    'unmapped_sales_rows': 2,
    'unmapped_mrn_rows': 1,
    'unmapped_disbursement_rows': 0,
    'sales_rows': 1000,
    'sales_from': '2025-06-01',
    'sales_through': '2026-11-16',
    'mrn_rows': 200,
    'mrn_from': '2025-06-01',
    'mrn_through': '2026-11-19',
    'tibah_mrn_rows': 175,
    'pending_mrn_rows': 40,
    'dvn_rows': 50,
    'dvn_from': '2025-07-04',
    'dvn_through': '2026-11-16',
    'doh_release_date': '2026-10-29',
    'doh_effective_date': '2026-11-02',
  },
};

class _Repository implements TibahRefillRepository {
  bool fail = false;
  final forces = <bool>[];
  @override
  Future<TibahRefillRegister> fetchAll({
    bool force = false,
    void Function(int, int)? onProgress,
  }) async {
    forces.add(force);
    if (fail) throw StateError('Refresh failed');
    onProgress?.call(2, 2);
    return TibahRefillRegister([
      TibahRefillRow(_row('00123')),
      TibahRefillRow(
        _row(
          '00456',
          name: 'Beta syrup',
          pending: '-2',
          supplier: 'Supplier B',
        ),
      ),
    ], _generation());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    '24 visible columns omit the removed pending variants and preserve exact values',
    () {
      expect(tibahRefillFields.length, 24);
      expect(
        tibahRefillFields.map((f) => f.key),
        isNot(contains('total_pending_supply_2')),
      );
      expect(
        tibahRefillFields.map((f) => f.key),
        isNot(contains('actual_pending_qty_2')),
      );
      expect(tibahRefillFields.first.label, 'Item Code');
      expect(tibahRefillFields.last.label, 'Store Classification');
      expect(
        tibahRefillHeaderColor('total_pending_supply'),
        tibahRefillHeaderColor('actual_pending_qty'),
      );
      expect(
        tibahRefillHeaderColor('category'),
        tibahRefillHeaderColor('supplier'),
      );
      expect(
        tibahRefillHeaderColor('category'),
        isNot(tibahRefillHeaderColor('actual_pending_qty')),
      );
      for (final field in tibahRefillFields) {
        expect(
          1.05 / (tibahRefillHeaderColor(field.key).computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
      }
      final rows = [
        TibahRefillRow(_row('1', pending: '9007199254740993.0001')),
        TibahRefillRow(_row('2', pending: '-0.0001')),
      ];
      expect(sumTibahRefill(rows, 'actual_pending_qty'), '9007199254740993');
      final row = TibahRefillRow({
        ..._row('1'),
        'supply_from_apg_pct': null,
        'fulfillment_pct': null,
      });
      expect(displayTibahRefillValue(row, tibahRefillFields[7]), '—');
      expect(row.problem('supply_from_apg_pct'), contains('zero'));
      expect(
        displayTibahRefillValue(
          TibahRefillRow(_row('1')),
          tibahRefillFields[7],
        ),
        '37.50%',
      );
      expect(row.positive('fulfillment_pct'), isFalse);
    },
  );
  test(
    'CSV preserves identifiers, exact values, negative Qty, all columns and Excel errors',
    () async {
      final row = TibahRefillRow({
        ..._row('00123', name: 'Alpha, "A"', pending: '-2.0000'),
        'fulfillment_pct': null,
      });
      final text = utf8.decode(await TibahRefillExport.bytes([row]));
      expect(text, isNot(contains('Total Pending Supply 2')));
      expect(text, isNot(contains('Actual Pending Qty 2')));
      expect(
        text.split('\r\n').first,
        tibahRefillFields.map((f) => f.label).join(','),
      );
      expect(
        text,
        allOf(
          contains('00123'),
          contains('000123'),
          contains('437.500035'),
          contains('-2.0000'),
          contains('#DIV/0!'),
          contains('"Alpha, ""A"""'),
        ),
      );
    },
  );
  test(
    'prepared generation is pinned across shared 4000-row reads; duplicates and incomplete data fail',
    () async {
      var mode = 'ok';
      bool? forced;
      var reads = 0;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test',
        httpClient: MockClient((request) async {
          final params = jsonDecode(request.body) as Map;
          Object result;
          if (request.url.path.endsWith('prepare_upp_tibah_refill')) {
            forced = params['p_force'] as bool;
            result = _generation();
          } else {
            final payload = params['p_payload'] as Map;
            expect(payload['limit'], 4000);
            expect(payload['generation'], 'generation-1');
            reads++;
            final first = payload['after'] == '';
            result = {
              'generation': !first && mode == 'changed'
                  ? 'generation-2'
                  : 'generation-1',
              'total': 2,
              'rows': first
                  ? [_row('00123')]
                  : mode == 'missing'
                  ? []
                  : mode == 'duplicate'
                  ? [_row('00123')]
                  : [_row('00456')],
            };
          }
          return http.Response(
            jsonEncode(result),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final repository = TibahRefillRemoteDs(client);
      expect((await repository.fetchAll(force: true)).rows.length, 2);
      expect(forced, isTrue);
      expect(reads, 2);
      for (final value in ['missing', 'duplicate', 'changed']) {
        mode = value;
        await expectLater(repository.fetchAll(), throwsStateError);
      }
      await client.dispose();
    },
  );
  testWidgets('search, native filters, totals and export use the same rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    List<TibahRefillRow>? exported;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UppTibahRefillPage(
            repository: _Repository(),
            onExport: (rows) async {
              exported = rows;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('UPP Tibah Refill'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
    expect(
      grid.columns.map((c) => c.columnName),
      tibahRefillFields.map((f) => f.key),
    );
    await tester.enterText(
      find.byKey(const ValueKey('tibah-refill-search')),
      'Alpha',
    );
    await tester.pumpAndSettle();
    final source = grid.source as TibahRefillGridSource;
    expect(source.visibleRows.length, 1);
    source.addFilter(
      'actual_pending_qty',
      const FilterCondition(type: FilterType.equals, value: 10),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(exported!.single.code, '00123');
    await tester.tap(find.byTooltip('Clear filters'));
    await tester.pumpAndSettle();
    expect(source.visibleRows.length, 2);
    await tester.enterText(
      find.byKey(const ValueKey('tibah-refill-search')),
      'OLD-001',
    );
    await tester.pumpAndSettle();
    expect(source.visibleRows.length, 2);
    expect(tester.takeException(), isNull);
    expect(find.text('Actual Pending Qty 2'), findsNothing);
  });
  testWidgets(
    'product details explain all formulas and source notes without replacing unknown ratios with zero',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: UppTibahRefillPage(repository: _Repository())),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('View calculation').first);
      await tester.pumpAndSettle();
      expect(find.text('Calculations'), findsOneWidget);
      expect(find.text('Product & Drug Codes'), findsOneWidget);
      expect(find.text('Calculated as of 2026-11-25'), findsOneWidget);
      await tester.tap(find.text('Product & Drug Codes'));
      await tester.pumpAndSettle();
      expect(find.text('D-001'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sources & calculation rules'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('10-day TODAY rule'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.textContaining('10-day TODAY rule'), findsOneWidget);
      expect(find.textContaining('Total Value uses Unit Cost'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'positive pending view and failed reload preserve existing complete results',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final repository = _Repository();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: UppTibahRefillPage(repository: repository)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tibah-refill-activity-')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Actual Pending Qty > 0').last);
      await tester.pumpAndSettle();
      final source =
          tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source
              as TibahRefillGridSource;
      expect(source.visibleRows.single.code, '00123');
      repository.fail = true;
      await tester.tap(find.text('Reload'));
      await tester.pumpAndSettle();
      expect(repository.forces, [false, true]);
      expect(find.text('Refresh failed'), findsOneWidget);
      expect(source.visibleRows.length, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'desktop and phone layouts, dialogs and button contrast remain usable',
    (tester) async {
      final preview = Platform.environment['TIBAH_REFILL_PREVIEW_DIR'];
      {
        for (final name in ['UnsortIcon', 'FilterIcon']) {
          await (FontLoader(
                'packages/syncfusion_flutter_datagrid/$name',
              )..addFont(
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
          final candidates = [
            File(
              'C:/flutter/bin/cache/artifacts/material_fonts/${font.value.toLowerCase()}',
            ),
            File(
              'validation/stock_current_preview_fonts_20261029/${font.value}',
            ),
          ];
          final file = candidates.where((f) => f.existsSync()).firstOrNull;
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
        Future<void> capture(String name) async {
          if (preview == null) return;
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
              theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
              home: Scaffold(
                body: UppTibahRefillPage(repository: _Repository()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('tibah-refill-export')),
              )
              .style!
              .foregroundColor!
              .resolve({}),
          Colors.white,
        );
        await capture('tibah_refill');
        final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
        final scroll = grid.horizontalScrollController!;
        scroll.jumpTo(
          1000.clamp(0, scroll.position.maxScrollExtent).toDouble(),
        );
        await tester.pumpAndSettle();
        await capture('tibah_refill_pending_headers');
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        await capture('tibah_refill_catalog_headers');
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('View calculation').first);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture('tibah_refill_details');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );
}
