import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:daily_order/core/utils/online_master_trial_workbook.dart';
import 'package:crypto/crypto.dart';
import 'package:daily_order/core/config/online_overview_local_config.dart';
import 'package:daily_order/presentation/inventory_dashboard/page/online_master_trial_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const snapshot = String.fromEnvironment('ONLINE_MASTER_TEST_WORKBOOK');
  if (snapshot.isNotEmpty) {
    test('reads both complete prepared sheets', () async {
      final bytes = await File(snapshot).readAsBytes();
      final watch = Stopwatch()..start();
      final products = await readOnlineMasterTable(
        bytes,
        OnlineMasterSheet.products,
      );
      expect(products.rows.length, 8110);
      expect(products.headers.length, 40);
      expect(products.rows.first[0], '16-01-00172');
      expect(products.rows.first[7], 118.35);
      stdout.writeln('Product sheet read in ${watch.elapsedMilliseconds} ms');
      watch.reset();
      final branches = await readOnlineMasterTable(
        bytes,
        OnlineMasterSheet.branches,
      );
      expect(branches.rows.length, 129760);
      expect(branches.headers.length, 26);
      expect(branches.rows.first[0], 'ADNOC999-AD');
      expect(branches.rows.first[17], 2);
      expect(branches.rows.first[18], 0);
      for (final (sheet, table) in [
        (OnlineMasterSheet.products, products),
        (OnlineMasterSheet.branches, branches),
      ]) {
        final ordered = sheet.displayOrder
            .map((i) => table.headers[i])
            .toList();
        expect(sheet.displayOrder.toSet(), {
          for (var i = 0; i < sheet.width; i++) i,
        });
        expect(ordered.first, 'Final Rank');
        expect(ordered.sublist(ordered.length - 3), [
          'Category',
          'Brand',
          'Item Status',
        ]);
      }

      stdout.writeln('Branch sheet read in ${watch.elapsedMilliseconds} ms');
    });
  }

  testWidgets(
    'reads products, opens branch detail, and checks every workbook chunk before saving',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final bytes = _fixture();
      final generation = sha256.convert(bytes).toString();
      var corrupt = false;
      final offsets = <int>[];
      const uid = OnlineOverviewLocalConfig.allowedUserId;
      late SupabaseClient client;
      await tester.runAsync(() async {
        client = SupabaseClient(
          'https://inventory-test.supabase.co',
          'test-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((req) async {
            http.Response json(Object v) => http.Response(
              jsonEncode(v),
              200,
              headers: {'content-type': 'application/json'},
              request: req,
            );
            if (req.url.path.endsWith('/auth/v1/token')) {
              String part(Object v) => base64Url
                  .encode(utf8.encode(jsonEncode(v)))
                  .replaceAll('=', '');
              return json({
                'access_token':
                    '${part({'alg': 'HS256'})}.${part({'sub': uid, 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test',
                'expires_in': 3600,
                'refresh_token': 'test',
                'token_type': 'bearer',
                'user': {
                  'id': uid,
                  'aud': 'authenticated',
                  'created_at': '2026-12-18T00:00:00Z',
                },
              });
            }
            expect(req.url.path, '/rest/v1/rpc/get_local_online_master_trial');
            final p = jsonDecode(req.body);
            if (p['p_action'] == 'state') {
              return json({
                'bytes': bytes.length,
                'generation': generation,
                'products': 1,
                'branches': 1,
                'rows': 1,
                'sales_end': '2026-12-17',
                'stock_day': '2026-12-17',
                'counts': {'A': 1},
                'availability': [
                  {
                    'name': 'SAMA',
                    'type': 'Hub',
                    'values': {'A': 1},
                  },
                ],
              });
            }
            expect(p['p_generation'], generation);
            final offset = p['p_offset'] as int;
            offsets.add(offset);
            final chunk = Uint8List.fromList(
              bytes.sublist(offset, (offset + 262144).clamp(0, bytes.length)),
            );
            if (corrupt) chunk[0] ^= 1;
            return json(base64.encode(chunk));
          }),
        );
        await client.auth.signInWithPassword(
          email: 'trial@example.test',
          password: 'fixture',
        );
      });
      final received = <Uint8List>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OnlineMasterTrialPage(
              client: client,
              saveFile: (b, name) async {
                expect(name, 'Online Master 2026-12-17.xlsx');
                received.add(b);
              },
            ),
          ),
        ),
      );
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
        expect(finder, findsWidgets);
      }

      await waitFor(find.text('Test product'));
      expect(find.text('Final Rank'), findsOneWidget);
      await tester.tap(find.text('Branch availability'));
      await tester.pumpAndSettle();
      expect(find.text('Stock for 21 days'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test product'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View branches'));
      await waitFor(find.text('SAMA'));
      await tester.tap(find.text('Columns'));
      await tester.pumpAndSettle();
      expect(find.text('Branch Level columns'), findsOneWidget);
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export Excel'));
      for (var i = 0; i < 100 && received.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(offsets, [0, 262144]);
      expect(received.single, bytes);
      corrupt = true;
      await tester.tap(find.byTooltip('Reload report'));
      await waitFor(find.text('Could not load the report.'));
      await tester.tap(find.text('Export Excel'));
      await waitFor(find.textContaining('Could not export Excel'));
      expect(received.length, 1);
      expect(find.textContaining('Could not export Excel'), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(client.dispose);
    },
  );
}

Uint8List _fixture() {
  final archive = Archive();
  for (final sheet in OnlineMasterSheet.values) {
    final columns = List.generate(sheet.width, (i) => 'Column ${i + 1}');
    columns[sheet.code] = 'Item Code';
    columns[sheet.name] = 'Item Name';
    columns[sheet.rank] = 'Final Rank';
    final row = <int, String>{
      sheet.code: 'sku-001',
      sheet.name: 'Test product',
      sheet.rank: 'A',
    };
    if (sheet == OnlineMasterSheet.branches) {
      row[0] = 'SAMA';
      row[22] = 'Partial Availability';
    } else {
      row[27] = 'High online sales.';
    }
    String cell(int i, int r, String text) {
      final letter = i < 26
          ? String.fromCharCode(65 + i)
          : 'A${String.fromCharCode(65 + i - 26)}';
      return '<c r="$letter$r" t="inlineStr"><is><t>$text</t></is></c>';
    }

    final xml =
        '<worksheet><sheetData><row r="1"/><row r="2"/><row r="3"/>'
        '<row r="4">${[for (var i = 0; i < columns.length; i++) cell(i, 4, columns[i])].join()}</row>'
        '<row r="5">${[for (final entry in row.entries) cell(entry.key, 5, entry.value)].join()}</row>'
        '</sheetData></worksheet>';
    final bytes = utf8.encode(xml);
    archive.add(
      ArchiveFile(
        'xl/worksheets/sheet${sheet.index + 1}.xml',
        bytes.length,
        bytes,
      ),
    );
  }
  final random = Random(241);
  final padding = Uint8List.fromList(
    List.generate(275000, (_) => random.nextInt(256)),
  );
  archive.add(ArchiveFile('test-padding', padding.length, padding));
  return ZipEncoder().encodeBytes(archive);
}
