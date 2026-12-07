import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:daily_order/core/utils/upp_index_export.dart';
import 'package:daily_order/core/config/data_batch_config.dart';
import 'package:daily_order/data/datasources/remote/upp_index_remote_ds.dart';
import 'package:daily_order/domain/entities/upp_index.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/upp_index_page.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/upp_index_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';

const _initial = [
  UppIndexEntry(
    sourceRow: 1,
    itemCode: '00123',
    itemName: 'Alpha tablets 20 mg',
    drugCode: 'D001',
    linkedCodes: 2,
  ),
  UppIndexEntry(
    sourceRow: 2,
    itemCode: '00123',
    itemName: 'Alpha tablets 20 mg',
    drugCode: 'D002',
    linkedCodes: 2,
  ),
  UppIndexEntry(
    sourceRow: 3,
    itemCode: '00456',
    itemName: 'Beta oral solution',
    drugCode: 'D003',
    linkedCodes: 1,
  ),
];

class _Repository implements UppIndexRepository {
  final entries = List<UppIndexEntry>.of(_initial);
  Future<UppIndexProduct> Function(String)? lookup;
  List<UppIndexProduct>? catalog;
  String? lastCatalogKey;
  int saves = 0;

  @override
  Future<UppIndexRegister> fetchAll() async {
    final counts = <String, int>{};
    for (final row in entries) {
      counts.update(row.itemCode, (value) => value + 1, ifAbsent: () => 1);
    }
    return UppIndexRegister(
      rows: [
        for (final row in entries)
          UppIndexEntry(
            sourceRow: row.sourceRow,
            itemCode: row.itemCode,
            itemName: row.itemName,
            drugCode: row.drugCode,
            linkedCodes: counts[row.itemCode]!,
          ),
      ],
      products: counts.length,
      multipleProducts: counts.values.where((count) => count > 1).length,
    );
  }

  @override
  Future<UppIndexProduct> lookupProduct(String code) async {
    if (lookup != null) return lookup!(code);
    final row = entries.firstWhere((row) => row.itemCode == code);
    return UppIndexProduct(
      itemCode: row.itemCode,
      itemName: row.itemName,
      drugCodes: entries
          .where((entry) => entry.itemCode == code)
          .map((entry) => entry.drugCode)
          .toList(),
    );
  }

  @override
  Future<List<UppIndexProduct>> searchProducts(String query) async {
    if (lookup != null) return [await lookup!(query)];
    final products =
        catalog ??
        [
          for (final code in entries.map((row) => row.itemCode).toSet())
            await lookupProduct(code),
        ];
    return products
        .where(
          (product) =>
              product.itemCode.toLowerCase().contains(query.toLowerCase()) ||
              product.itemName.toLowerCase().contains(query.toLowerCase()),
        )
        .toList();
  }

  @override
  Future<bool> addLink(
    String itemCode,
    String drugCode, {
    String? catalogKey,
  }) async {
    saves++;
    lastCatalogKey = catalogKey;
    if (entries.any(
      (row) => row.itemCode == itemCode && row.drugCode == drugCode,
    )) {
      return false;
    }
    entries.add(
      UppIndexEntry(
        sourceRow: entries.length + 1,
        itemCode: itemCode,
        itemName:
            catalog
                ?.where((product) => product.catalogKey == catalogKey)
                .firstOrNull
                ?.itemName ??
            (await lookupProduct(itemCode)).itemName,
        drugCode: drugCode,
        linkedCodes: 1,
      ),
    );
    return true;
  }
}

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _show(
  WidgetTester tester,
  _Repository repository, {
  Future<void> Function(List<UppIndexEntry>)? export,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(
        body: UppIndexPage(repository: repository, onExport: export),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'catalog search reads badge flags and sends the selected identity when saving',
    () async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          final params = jsonDecode(request.body) as Map;
          if (request.url.path.endsWith('/upp_index_search_products')) {
            expect(params, {'p_query': '16-01', 'p_limit': 30});
            return http.Response(
              jsonEncode([
                {
                  'item_code': '16-01-001',
                  'item_name': 'Alpha',
                  'drug_codes': ['D001'],
                  'catalog_key': 'selected-key',
                  'is_block': false,
                  'duplicate_code': true,
                },
                {
                  'item_code': '16-01-002',
                  'item_name': 'Beta',
                  'drug_codes': [],
                  'catalog_key': 'blocked-key',
                  'is_block': true,
                  'duplicate_code': false,
                },
              ]),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          expect(request.url.path, endsWith('/upp_index_add_catalog_link'));
          expect(params['p_catalog_key'], 'selected-key');
          return http.Response(
            '{"created":true}',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      final repository = UppIndexRemoteDs(client);
      final rows = await repository.searchProducts('16-01');
      expect(rows.every((row) => row.showBlockBadge), isTrue);
      expect(rows.first.duplicateCode, isTrue);
      expect(rows.last.isBlocked, isTrue);
      expect(
        await repository.addLink(
          rows.first.itemCode,
          'D002',
          catalogKey: rows.first.catalogKey,
        ),
        isTrue,
      );
    },
  );

  test(
    'complete batches preserve associations and reject a changed snapshot',
    () async {
      var requests = 0;
      var changed = false;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          requests++;
          final params = jsonDecode(request.body) as Map;
          expect(params['p_limit'], DataBatchConfig.batchSize);
          final after = params['p_after'] as int;
          expect(after, isIn([0, DataBatchConfig.batchSize]));
          if (after != 0) expect(params['p_snapshot'], 'v1');
          return http.Response(
            jsonEncode({
              'total': 5001,
              'products': 1,
              'multiple_products': 1,
              'snapshot': changed && after > 0 ? 'v2' : 'v1',
              'rows': [
                for (
                  var i = after + 1;
                  i <= (after == 0 ? DataBatchConfig.batchSize : 5001);
                  i++
                )
                  {
                    'source_row': i,
                    'apg_item_code': '00123',
                    'item_name': 'Alpha',
                    'drug_code': 'D$i',
                    'linked_codes': 5001,
                  },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      final source = UppIndexRemoteDs(client);
      expect((await source.fetchAll()).rows.length, 5001);
      expect(requests, 2);
      changed = true;
      await expectLater(source.fetchAll(), throwsStateError);
    },
  );

  testWidgets('search and column filters export the visible associations', (
    tester,
  ) async {
    _screen(tester, const Size(1440, 950));
    final repository = _Repository();
    List<UppIndexEntry>? exported;
    await _show(tester, repository, export: (rows) async => exported = rows);
    await tester.enterText(find.byKey(const ValueKey('upp-search')), 'alpha');
    await tester.pumpAndSettle();
    final grid = tester.widget<SfDataGrid>(
      find.byKey(const ValueKey('upp-index-grid')),
    );
    final source = grid.source as UppIndexGridSource;
    expect(source.visibleEntries.length, 2);
    source.addFilter(
      'drug_code',
      const FilterCondition(type: FilterType.equals, value: 'D002'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(exported!.map((row) => row.drugCode), ['D002']);
    expect(exported!.single.itemCode, '00123');
    await tester.tap(find.byTooltip('Clear all filters'));
    await tester.pumpAndSettle();
    expect(source.visibleEntries.length, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'adding a code preserves an existing item and rejects its existing code',
    (tester) async {
      _screen(tester, const Size(1440, 950));
      final repository = _Repository();
      await _show(tester, repository);
      await tester.tap(find.text('Add Index'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('upp-item-code-input')),
        '00123',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text('Already linked'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('upp-drug-code-input')),
        'd001',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('upp-save-link')));
      await tester.pumpAndSettle();
      expect(
        find.text('This Drug Code is already linked to this item.'),
        findsOneWidget,
      );
      expect(repository.saves, 0);
      await tester.enterText(
        find.byKey(const ValueKey('upp-drug-code-input')),
        'D004',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('upp-save-link')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(repository.entries.length, 4);
      expect(
        repository.entries
            .where((row) => row.itemCode == '00123')
            .map((row) => row.drugCode),
        ['D001', 'D002', 'D004'],
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an outdated item lookup cannot enable saving the wrong product',
    (tester) async {
      _screen(tester, const Size(1000, 900));
      final first = Completer<UppIndexProduct>();
      final repository = _Repository()..lookup = (_) => first.future;
      await _show(tester, repository);
      await tester.tap(find.text('Add Index'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('upp-item-code-input')),
        '00123',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.enterText(
        find.byKey(const ValueKey('upp-item-code-input')),
        '',
      );
      first.complete(
        const UppIndexProduct(
          itemCode: '00123',
          itemName: 'Outdated name',
          drugCodes: [],
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('upp-drug-code-input')),
        'D004',
      );
      await tester.pumpAndSettle();
      expect(find.text('Outdated name'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('upp-save-link')))
            .onPressed,
        isNull,
      );
      expect(repository.saves, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'partial names show Block badges and save the selected catalog identity',
    (tester) async {
      _screen(tester, const Size(1100, 1000));
      final repository = _Repository()
        ..catalog = const [
          UppIndexProduct(
            itemCode: '00123',
            itemName: 'Alpha active tablets',
            drugCodes: ['D001', 'D002'],
            catalogKey: 'active-version',
            duplicateCode: true,
          ),
          UppIndexProduct(
            itemCode: '00123',
            itemName: 'Alpha old tablets',
            drugCodes: ['D001', 'D002'],
            catalogKey: 'blocked-version',
            isBlocked: true,
            duplicateCode: true,
          ),
        ];
      await _show(tester, repository);
      await tester.tap(find.text('Add Index'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('upp-item-code-input')),
        'ALPHA',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text('Alpha active tablets'), findsOneWidget);
      expect(find.text('Alpha old tablets'), findsOneWidget);
      expect(find.text('Block'), findsNWidgets(2));
      final badgeText = tester.widget<Text>(find.text('Block').first);
      expect(badgeText.style!.color, Colors.white);
      final badge = tester.widget<Container>(
        find
            .ancestor(
              of: find.text('Block').first,
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        (badge.decoration! as BoxDecoration).color,
        const Color(0xFFD92D20),
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('upp-save-link')))
            .onPressed,
        isNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('upp-candidate-blocked-version')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alpha active tablets'), findsNothing);
      expect(find.text('Alpha old tablets'), findsOneWidget);
      expect(find.text('Block'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('upp-drug-code-input')),
        'D009',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('upp-save-link')));
      await tester.pumpAndSettle();
      expect(repository.lastCatalogKey, 'blocked-version');
      expect(repository.entries.last.itemName, 'Alpha old tablets');
      expect(repository.entries.last.itemCode, '00123');
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'Excel keeps item and drug identifiers as text and has column filters',
    () async {
      final archive = ZipDecoder().decodeBytes(
        await UppIndexExport.build(_initial),
      );
      String contents(String path) =>
          utf8.decode(archive.findFile(path)!.content as List<int>);
      final strings = contents('xl/sharedStrings.xml');
      final sheet = contents('xl/worksheets/sheet1.xml');
      expect(strings, contains('00123'));
      expect(strings, contains('D001'));
      expect(strings, contains('D002'));
      expect(sheet, contains('autoFilter ref="A1:D4"'));
      expect(sheet, contains('state="frozen"'));
      expect(RegExp(r'<row\b').allMatches(sheet).length, 4);
    },
  );

  testWidgets('desktop and narrow layouts stay usable', (tester) async {
    final preview = Platform.environment['UPP_PREVIEW_DIR'];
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
          File(
            'validation/stock_current_preview_fonts_20261029/${font.value.toLowerCase()}',
          ),
          File('validation/stock_current_preview_fonts_20261029/${font.value}'),
        ];
        final file = candidates.where((file) => file.existsSync()).firstOrNull;
        if (file != null) {
          await (FontLoader(font.key)..addFont(
                Future.value(ByteData.sublistView(file.readAsBytesSync())),
              ))
              .load();
        }
      }
    }
    for (final size in [const Size(1440, 950), const Size(430, 900)]) {
      _screen(tester, size);
      final boundary = GlobalKey();
      final repository = _Repository()
        ..catalog = const [
          UppIndexProduct(
            itemCode: '00123',
            itemName: 'Alpha active tablets',
            drugCodes: ['D001', 'D002'],
            catalogKey: 'active-preview',
            duplicateCode: true,
          ),
          UppIndexProduct(
            itemCode: '00123',
            itemName: 'Alpha blocked tablets',
            drugCodes: ['D001', 'D002'],
            catalogKey: 'blocked-preview',
            duplicateCode: true,
            isBlocked: true,
          ),
        ];
      Future<void> capture(String name) async {
        if (preview == null) return;
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()!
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
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              fontFamily: preview == null ? null : 'Roboto',
            ),
            home: Scaffold(body: UppIndexPage(repository: repository)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add Index'), findsOneWidget);
      expect(find.text('Export'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture('upp_index');
      await tester.tap(find.text('Add Index'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('upp-item-code-input')),
        'Alpha',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text('Block'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await capture('upp_index_search');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });
}
