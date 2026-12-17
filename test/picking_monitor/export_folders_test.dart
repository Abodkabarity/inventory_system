import 'dart:async';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_export_folders.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/transfer_export_row.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository, section, now;

class FolderBackend implements PickingExportFolderBackend {
  @override
  bool get isWeb => true;
  bool supported = true, cancel = false;
  String name = '';
  Object? failure;
  Completer<ExportFolderReply>? permission;
  final calls = <String>[];
  Uint8List? bytes;
  @override
  Future<ExportFolderReply> load() async =>
      ExportFolderReply(supported: supported, name: name);
  @override
  Future<ExportFolderReply> choose() async {
    calls.add('choose');
    if (cancel) return const ExportFolderReply(cancelled: true);
    name = 'Work';
    return ExportFolderReply(name: name);
  }

  @override
  Future<ExportFolderReply> begin(String date, String branch) async {
    calls.add('begin:$date:$branch');
    if (failure != null) throw failure!;
    if (cancel) return const ExportFolderReply(cancelled: true);
    return permission?.future ??
        const ExportFolderReply(name: 'Desktop', ticket: 'chosen');
  }

  @override
  Future<ExportFolderReply> save(
    String ticket,
    Uint8List data,
    String name,
  ) async {
    calls.add('save:$name');
    bytes = data;
    if (failure != null) throw failure!;
    return ExportFolderReply(
      path: 'Desktop/Daily Orders/14-12-2026/SAMA/$name',
    );
  }

  @override
  Future<void> end(String ticket) async {
    calls.add('end:$ticket');
  }
}

class ExportRepository extends FakeMonitorRepository {
  int exports = 0;
  Object? exportError;
  final arguments = <String>[];
  @override
  Future<List<TransferExportRow>> export(
    String branch,
    String date,
    String category,
  ) async {
    exports++;
    arguments.addAll([branch, date, category]);
    if (exportError != null) throw exportError!;
    return [
      for (final qty in [2, 1])
        TransferExportRow(
          itemCode: '001',
          quantity: 3,
          description: 'TEST MEDICINE',
          batchNo: 'B$qty',
          expiryDate: DateTime.utc(2028, 1, 1),
          batchQty: qty,
        ),
    ];
  }
}

void main() {
  test(
    'path changes persist, cancelled change preserves name, active export blocks changes',
    () async {
      final backend = FolderBackend();
      final folders = PickingExportFolders(backend);
      await folders.load();
      expect(folders.ready, true);
      expect(await folders.choose(), true);
      expect(folders.folderName, 'Work');
      backend.cancel = true;
      expect(await folders.choose(), false);
      expect(folders.folderName, 'Work');
      backend.cancel = false;
      final destination = (await folders.begin('2026-12-14', 'SAMA'))!;
      expect(await folders.choose(), false);
      await expectLater(
        folders.begin('2026-12-14', 'FOAH'),
        throwsA(isA<ExportFolderException>()),
      );
      await folders.end(destination);
      expect(folders.busy, false);
      folders.dispose();
    },
  );

  Future<
    (
      ExportRepository,
      PickingMonitorController,
      FolderBackend,
      PickingExportFolders,
    )
  >
  mount(WidgetTester t) async {
    final repository = ExportRepository();
    final controller = PickingMonitorController(repository);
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
      await repository.events.close();
    });
    return (repository, controller, backend, folders);
  }

  Future<void> clickExport(WidgetTester t) async {
    await t.tap(find.text('Excel'));
    await t.pumpAndSettle();
    await t.tap(find.text('Medicine'));
    await t.pump(const Duration(milliseconds: 250));
  }

  testWidgets(
    'permission happens before export RPC, selected order date and unchanged ERP template are saved',
    (t) async {
      final (repo, _, backend, folders) = await mount(t);
      backend.permission = Completer<ExportFolderReply>();
      await clickExport(t);
      expect(backend.calls.single, 'begin:2026-12-14:SAMA');
      expect(repo.exports, 0);
      expect(folders.busy, true);
      backend.permission!.complete(
        const ExportFolderReply(name: 'Desktop', ticket: 'chosen'),
      );
      await t.pumpAndSettle();
      expect(repo.exports, 1);
      expect(repo.arguments, ['SAMA', '2026-12-14', 'Medicine']);
      expect(backend.calls, contains('save:SAMA Medicine 14-12-2026.xlsx'));
      expect(backend.calls.last, 'end:chosen');
      expect(folders.busy, false);
      final archive = ZipDecoder().decodeBytes(backend.bytes!);
      expect(archive.findFile('xl/worksheets/sheet1.xml'), isNotNull);
      expect(archive.findFile('[Content_Types].xml'), isNotNull);
      expect(
        find.textContaining(
          'Excel saved: Desktop/Daily Orders/14-12-2026/SAMA/',
        ),
        findsOneWidget,
      );
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final denied in [false, true]) {
    testWidgets(
      '${denied ? 'permission denied' : 'picker cancelled'} makes no export RPC or save',
      (t) async {
        final (repo, _, backend, folders) = await mount(t);
        if (denied) {
          backend.failure = const ExportFolderException(
            'permission',
            'Allow access to the export folder.',
          );
        } else {
          backend.cancel = true;
        }
        await clickExport(t);
        await t.pumpAndSettle();
        expect(repo.exports, 0);
        expect(backend.bytes, isNull);
        expect(folders.busy, false);
        expect(find.textContaining('Excel saved:'), findsNothing);
        if (denied) {
          expect(
            find.text('Allow access to the export folder.'),
            findsOneWidget,
          );
        }
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'date change while choosing cancels before business export and releases folder session',
    (t) async {
      final (repo, controller, backend, folders) = await mount(t);
      backend.permission = Completer<ExportFolderReply>();
      await clickExport(t);
      controller.date = '2026-12-15';
      backend.permission!.complete(
        const ExportFolderReply(name: 'Desktop', ticket: 'chosen'),
      );
      await t.pumpAndSettle();
      expect(repo.exports, 0);
      expect(backend.calls.last, 'end:chosen');
      expect(folders.busy, false);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'server shortage produces no file and releases destination for retry',
    (t) async {
      final (repo, _, backend, folders) = await mount(t);
      repo.exportError = const ExportFolderException(
        'stock',
        'Stock changed. Refresh before exporting.',
      );
      await clickExport(t);
      await t.pumpAndSettle();
      expect(repo.exports, 1);
      expect(backend.bytes, isNull);
      expect(folders.busy, false);
      expect(backend.calls.last, 'end:chosen');
      expect(
        find.text('Stock changed. Refresh before exporting.'),
        findsOneWidget,
      );
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final width in [390.0, 1280.0]) {
    testWidgets(
      'folder control fits at $width and supports changing the chosen location',
      (t) async {
        t.view.physicalSize = Size(width, 1600);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final repo = ExportRepository();
        final backend = FolderBackend();
        final folders = PickingExportFolders(backend);
        await t.pumpWidget(
          MaterialApp(
            home: PickingMonitorPage(
              runDate: '2026-11-27',
              repository: repo,
              clock: () => now,
              exportFolders: folders,
            ),
          ),
        );
        await t.pumpAndSettle();
        final button = find.byKey(const ValueKey('change-export-folder'));
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pumpAndSettle();
        expect(find.text('Change export folder'), findsOneWidget);
        expect(backend.calls, ['choose']);
        backend.cancel = true;
        await t.tap(button);
        await t.pumpAndSettle();
        expect(folders.folderName, 'Work');
        expect(t.takeException(), isNull);
        if (width > 1000) {
          await t.pump(const Duration(seconds: 6));
          await t.drag(find.byType(CustomScrollView), const Offset(0, 3000));
          await t.pumpAndSettle();
          await expectLater(
            find.byType(PickingMonitorPage),
            matchesGoldenFile('goldens/export_folders_toolbar.png'),
          );
        }
        await t.pumpWidget(const SizedBox());
        await repo.events.close();
        folders.dispose();
      },
    );
  }
}
