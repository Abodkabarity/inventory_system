import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_export_folders.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'export_folders_test.dart' show FolderBackend, ExportRepository;
import 'picking_monitor_test.dart' show section;

void main() {
  test('server scope gates only change export availability', () {
    final original = MonitorBranch('Sample', [
      section('Medicine', uploaded: 10),
      section('General'),
    ]);
    final scoped = MonitorBranch(
      'Sample',
      original.sections,
      exportScopes: const {
        'Medicine': true,
        'General': false,
        'Fridge': true,
        'Both': false,
      },
    );
    expect(scoped.status, original.status);
    expect(scoped.completed, original.completed);
    expect(scoped.required, original.required);
    expect(scoped.uploaded, original.uploaded);
    expect(scoped.canExport('Fridge'), true);
    expect(scoped.canExport('Both'), false);
    expect(original.canExport('Fridge'), false);
  });

  for (final (scope, label, filename) in [
    ('Fridge', 'Fridge', 'Fridge'),
    (
      'Both',
      'Medicine + General + Fridge (one file)',
      'Medicine and General and Fridge',
    ),
  ]) {
    testWidgets(
      '$scope option uses scoped request, original ERP workbook and dated folder save',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repo = ExportRepository();
        final controller = PickingMonitorController(repo);
        final backend = FolderBackend();
        final folders = PickingExportFolders(backend);
        addTearDown(() async {
          controller.dispose();
          folders.dispose();
          await repo.events.close();
        });
        await controller.start('2026-12-23');
        await folders.load();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BranchExportButton(
                branch: MonitorBranch(
                  'Sample',
                  [
                    section('Medicine', uploaded: 10),
                    section('General', uploaded: 10),
                  ],
                  exportScopes: const {
                    'Medicine': true,
                    'General': true,
                    'Both': true,
                    'Fridge': true,
                  },
                ),
                controller: controller,
                exportFolders: folders,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excel'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widgetList<PopupMenuItem<String>>(
                find.byType(PopupMenuItem<String>),
              )
              .length,
          4,
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(repo.arguments, ['Sample', '2026-12-23', scope]);
        expect(
          backend.calls,
          contains('save:Sample $filename 23-12-2026.xlsx'),
        );
        expect(folders.busy, false);
        final zip = ZipDecoder().decodeBytes(backend.bytes!);
        final xml = utf8.decode(
          zip.findFile('xl/worksheets/sheet1.xml')!.content,
        );
        expect(xml, contains('<x:v>001</x:v>'));
        expect(xml, contains('<x:v>TEST MEDICINE</x:v>'));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
