import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/core/utils/upp_delivery_export.dart';
import 'package:daily_order/data/datasources/remote/upp_delivery_remote_ds.dart';
import 'package:daily_order/domain/entities/upp_delivery_note.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/upp_delivery_note_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/upp_delivery_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';

Map<String, dynamic> _row(
  int position, {
  String month = '2026-11-01',
  String item = '00123',
  String name = 'Alpha tablets',
  String warehouse = 'STORE',
  String qty = '10.00',
}) => {
  'company_id': 3,
  'customer_id': 1425,
  'source_month': month,
  'source_row': position,
  'dvn_no': position == 3 ? '20002' : '20001',
  'dvn_date': month == '2026-10-01' ? '2026-10-16' : '2026-11-16',
  'warehouse': warehouse,
  'reference': 'UPP-ORDER',
  'customer': 'TAIBAH PHARMACY',
  'customer_ref': 'UPP-ORDER',
  'item_code': item,
  'item_name': name,
  'unit_type': 'Box',
  'batch_no': '000456',
  'expiry_date': '2028-12-01',
  'qty': qty,
};

class _Repository implements UppDeliveryRepository {
  bool fail = false;
  final rows = [
    UppDeliveryNote(_row(1, month: '2026-10-01')),
    UppDeliveryNote(_row(2, warehouse: 'CENTRAL', qty: '2.50')),
    UppDeliveryNote(
      _row(
        3,
        warehouse: 'CENTRAL',
        item: '00456',
        name: 'Beta syrup',
        qty: '-0.50',
      ),
    ),
  ];
  @override
  Future<List<UppDeliveryNote>> fetchAll({
    void Function(int, int)? onProgress,
  }) async {
    if (fail) throw StateError('Could not refresh');
    onProgress?.call(rows.length, rows.length);
    return List.of(rows);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => StoreBranchIdentityRegistry.groups.value = {});
  tearDown(() => StoreBranchIdentityRegistry.groups.value = {});
  test(
    'composite identities and ordering preserve rows across monthly source-row resets',
    () {
      final a = UppDeliveryNote(_row(3, month: '2026-10-01'));
      final b = UppDeliveryNote(_row(1));
      expect(a.identity, isNot(b.identity));
      expect(UppDeliveryNote.compareCursor(a.cursor, b.cursor), lessThan(0));
      final differentCustomer = UppDeliveryNote({
        ..._row(1),
        'customer_id': 9999,
      });
      expect(b.identity, isNot(differentCustomer.identity));
    },
  );
  test(
    'Qty totals retain exact decimals and signs beyond JavaScript integer precision',
    () {
      final rows = [
        for (final value in [
          '9007199254740993.000001',
          '0.1',
          '0.20',
          '-0.000001',
        ])
          UppDeliveryNote(_row(1, qty: value)),
      ];
      expect(sumUppDeliveryQty(rows), '9007199254740993.3');
      expect(
        formatUppDeliveryQty(sumUppDeliveryQty(rows)),
        '9,007,199,254,740,993.3',
      );
      expect(
        sumUppDeliveryQty([
          UppDeliveryNote(_row(1, qty: '-0.01')),
          UppDeliveryNote(_row(2, qty: '0.0100')),
        ]),
        '0',
      );
    },
  );
  test(
    'CSV export decorates group 71 warehouse once and retains codes, dates, Qty and quoted names',
    () async {
      StoreBranchIdentityRegistry.groups.value = {
        'CENTRAL': '71',
        'STORE': 'APG',
      };
      final rows = [
        UppDeliveryNote(
          _row(
            1,
            warehouse: 'CENTRAL',
            name: 'Alpha, "A"\nSecond line',
            qty: '123.4567890123456789',
          ),
        ),
        UppDeliveryNote(_row(2, warehouse: 'STORE')),
      ];
      final text = utf8.decode(await UppDeliveryExport.bytes(rows));
      expect(
        text,
        contains('DVN No,DVN Date,Item Code,Item Name,Qty,Warehouse'),
      );
      expect(text, contains('00123'));
      expect(text, contains('000456'));
      expect(text, contains('123.4567890123456789,71 CENTRAL'));
      expect(text, contains('"Alpha, ""A""\nSecond line"'));
      expect(text, isNot(contains('71 STORE')));
      expect(text, isNot(contains('source_row')));
      expect(rows.first.text('warehouse'), 'CENTRAL');
      expect(
        StoreBranchIdentityRegistry.displayName('71 CENTRAL', {
          '71 CENTRAL': '71',
        }),
        '71 CENTRAL',
      );
    },
  );
  test(
    'remote batches use 4000 rows and reject duplicates, incomplete or changing snapshots',
    () async {
      var mode = 'ok', requests = 0;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/branches')) {
            return http.Response(
              '[]',
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          final p = jsonDecode(request.body) as Map;
          expect(p['p_limit'], 4000);
          requests++;
          final first = p['p_after'] == null;
          final page = first
              ? [_row(3, month: '2026-10-01')]
              : mode == 'missing'
              ? []
              : mode == 'duplicate'
              ? [_row(3, month: '2026-10-01')]
              : [_row(1)];
          if (!first) expect(p['p_after'], [3, 1425, '2026-10-01', 3]);
          return http.Response(
            jsonEncode({
              'snapshot': !first && mode == 'changed' ? 'new' : 'old',
              'total': 2,
              'rows': page,
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final repository = UppDeliveryRemoteDs(client);
      expect((await repository.fetchAll()).length, 2);
      expect(requests, 2);
      for (final value in ['missing', 'duplicate', 'changed']) {
        mode = value;
        await expectLater(repository.fetchAll(), throwsStateError);
      }
      await client.dispose();
    },
  );
  testWidgets(
    'search, native Excel filters and Export operate on the same complete rows',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final repository = _Repository();
      List<UppDeliveryNote>? exported;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UppDeliveryNotePage(
              repository: repository,
              onExport: (rows) async {
                exported = rows;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('UPP Delivery Note'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      expect(
        grid.columns.map((c) => c.columnName),
        uppDeliveryFields.map((f) => f.key),
      );
      await tester.enterText(
        find.byKey(const ValueKey('upp-delivery-search')),
        'Alpha',
      );
      await tester.pumpAndSettle();
      final source = grid.source as UppDeliveryGridSource;
      expect(source.visibleRows.length, 2);
      source.addFilter(
        'qty',
        const FilterCondition(type: FilterType.equals, value: 2.5),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      expect(exported!.length, 1);
      expect(exported!.single.text('qty'), '2.50');
      await tester.tap(find.byTooltip('Clear filters'));
      await tester.pumpAndSettle();
      expect(source.visibleRows.length, 3);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'warehouse labels and search refresh when group 71 metadata arrives',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      List<UppDeliveryNote>? exported;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UppDeliveryNotePage(
              repository: _Repository(),
              onExport: (rows) async {
                exported = rows;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('upp-delivery-search')),
        '71 CENTRAL',
      );
      await tester.pumpAndSettle();
      final source =
          tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source
              as UppDeliveryGridSource;
      expect(source.visibleRows, isEmpty);
      StoreBranchIdentityRegistry.groups.value = {
        'CENTRAL': '71',
        'STORE': 'APG',
      };
      await tester.pumpAndSettle();
      expect(source.visibleRows.length, 2);
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      expect(exported!.length, 2);
      expect(exported!.every((r) => r.text('warehouse') == 'CENTRAL'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'month filter changes totals and a failed refresh keeps the previous complete register',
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
          home: Scaffold(body: UppDeliveryNotePage(repository: repository)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('upp-delivery-Month-')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nov 2026').last);
      await tester.pumpAndSettle();
      final source =
          tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source
              as UppDeliveryGridSource;
      expect(source.visibleRows.length, 2);
      expect(sumUppDeliveryQty(source.visibleRows), '2');
      repository.fail = true;
      await tester.tap(find.text('Reload'));
      await tester.pumpAndSettle();
      expect(find.text('Could not refresh'), findsOneWidget);
      expect(source.visibleRows.length, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('desktop and narrow layouts follow the dashboard theme', (
    tester,
  ) async {
    final preview = Platform.environment['UPP_DELIVERY_PREVIEW_DIR'];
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
        final candidates = [
          File(
            'C:/flutter/bin/cache/artifacts/material_fonts/${font.value.toLowerCase()}',
          ),
          File('validation/stock_current_preview_fonts_20261029/${font.value}'),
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
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              fontFamily: preview == null ? null : 'Roboto',
            ),
            home: Scaffold(
              body: UppDeliveryNotePage(repository: _Repository()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('upp-delivery-export')),
            )
            .style!
            .foregroundColor!
            .resolve({}),
        Colors.white,
      );
      if (preview != null) {
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(preview).create(recursive: true);
          await File(
            '$preview/upp_delivery_${size.width.toInt()}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
