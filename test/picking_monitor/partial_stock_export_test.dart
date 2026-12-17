import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_export_folders.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_repository.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/stock_import_dialog.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/transfer_export_row.dart';
import 'picking_monitor_test.dart' show section;
import 'export_folders_test.dart' show ExportRepository, FolderBackend;

class PartialRepo extends ExportRepository
    implements PartialTransferExportRepository {
  final exclusions = <List<String>>[];
  bool extraShortage = false;
  PostgrestException shortage(String code) => PostgrestException(
    message: 'No stock',
    code: 'PT409',
    details: jsonEncode({
      'stock_shortages': [
        {
          'code': code,
            'name': 'Missing $code',
          'required': 1,
          'available': 0,
          'short': 1,
        },
      ],
    }),
  );
  @override
  Future<List<TransferExportRow>> export(
    String branch,
    String date,
    String category,
  ) async {
    exports++;
    throw shortage('P01');
  }

  @override
  Future<List<TransferExportRow>> exportExcluding(
    String branch,
    String date,
    String category,
    List<String> codes,
  ) async {
    exclusions.add(List.of(codes));
    if (extraShortage && !codes.contains('P02')) throw shortage('P02');
    return [
      TransferExportRow(
        itemCode: 'OK',
        quantity: 1,
        description: 'Remaining product',
        batchNo: ' B01 ',
        expiryDate: DateTime.utc(2028, 1, 1),
        batchQty: 1,
      ),
    ];
  }
}

void main() {
  Future<(PartialRepo, FolderBackend, PickingExportFolders)> mount(
    WidgetTester t, {
    bool second = false,
  }) async {
    final repo = PartialRepo()..extraShortage = second;
    final controller = PickingMonitorController(repo);
    await controller.start('2026-12-14');
    final backend = FolderBackend();
    final folders = PickingExportFolders(backend);
    await folders.load();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BranchExportButton(
            branch: MonitorBranch('SAMA', [section('Medicine', uploaded: 10)]),
            controller: controller,
            exportFolders: folders,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    addTearDown(() async {
      controller.dispose();
      folders.dispose();
      await repo.events.close();
    });
    await t.tap(find.text('Excel'));
    await t.pumpAndSettle();
    await t.tap(find.text('Medicine'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    return (repo, backend, folders);
  }

  testWidgets('cancel never starts a partial export or writes a file', (
    t,
  ) async {
    final (repo, backend, folders) = await mount(t);
    expect(find.text('Export without these products'), findsOneWidget);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    expect(repo.exclusions, isEmpty);
    expect(backend.bytes, isNull);
    expect(folders.busy, false);
  });
  testWidgets(
    'explicit omission preserves template and exact batch; new shortages need explicit action',
    (t) async {
      final (repo, backend, folders) = await mount(t, second: true);
      await t.tap(find.text('Export without these products'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 400));
      expect(repo.exclusions.single, ['P01']);
      expect(backend.bytes, isNull);
      expect(find.textContaining('Missing P02'), findsOneWidget);
      await t.tap(find.text('Export without these products'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 400));
      expect(repo.exclusions.last.toSet(), {'P01', 'P02'});
      expect(backend.calls.where((s) => s.startsWith('begin:')), hasLength(1));
      expect(
        backend.calls,
        contains('save:SAMA Medicine 14-12-2026 Partial.xlsx'),
      );
      final archive = ZipDecoder().decodeBytes(backend.bytes!, verify: true);
      final xml = utf8.decode(
        archive.findFile('xl/worksheets/sheet1.xml')!.content,
      );
      expect(xml, contains('Remaining product'));
      expect(xml, contains(' B01 '));
      expect(xml, isNot(contains('P01')));
      expect(xml, isNot(contains('P02')));
      expect(folders.busy, false);
      expect(repo.exports, 1);
    },
  );
  testWidgets('all shortages and actions fit a narrow screen', (t) async {
    t.view.physicalSize = const Size(350, 580);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockShortageDialog(
            rows: [
              {
                'code': 'X',
                'name': 'Missing product',
                'required': 7,
                'available': 5,
                'short': 2,
              },
            ],
            canImport: true,
            canExclude: true,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Export without these products'), findsOneWidget);
    expect(find.text('Import latest stock'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
