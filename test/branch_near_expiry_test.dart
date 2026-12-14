import 'dart:io';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'package:daily_order/core/utils/branch_near_expiry_excel.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/core/utils/stock_excel_report.dart';
import 'package:daily_order/data/repositories/branch_near_expiry_repository.dart';
import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_near_expiry_page.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_count_page.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_order_return_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_review_grid.dart';
import 'package:flutter_test/flutter_test.dart';
import 'branch_near_expiry_excel_test.dart' as excel_fixture;

Map<String, dynamic> expiryEntry(
  String id,
  String project,
  String key, {
  String unit = 'BOX',
  num qty = 3,
  String code = '16-01-00362',
}) => {
  'id': id,
  'session_id': project,
  'project_name': project == 'p1'
      ? 'Morning count · Front shelves'
      : 'Evening count · Back store',
  'item_code': code,
  'item_name': code == '16-01-00362'
      ? 'Artelac Advanced SDU Eye Drops 0.5 ml 30 s'
      : 'Panadol Advance 500 mg Tablets 24 s',
  'unit_type': unit,
  'quantity': qty,
  'expiry_date': '2027-02-01',
  'barcode': '6291105570123',
  'duplicate_key': key,
};

class ExpiryFake implements BranchNearExpiryRepository {
  List<BranchExpiryEntry> entries = [
    BranchExpiryEntry(expiryEntry('1', 'p1', 'duplicate')),
    BranchExpiryEntry(expiryEntry('2', 'p2', 'duplicate', qty: 4)),
    BranchExpiryEntry(
      expiryEntry(
        '3',
        'p2',
        'tablet',
        unit: 'TABLET',
        qty: 12,
        code: '18-01-00081',
      ),
    ),
  ];
  final reviewed = <String>{};
  final actions = <String>[];
  final payloads = <Map<String, dynamic>>[];
  int revision = 1;
  bool confirmed = false;
  bool backendReady = true;
  bool excelImportReady = false;
  int failAdds = 0, failUpdates = 0;
  int failCreates = 0;
  final loadedMonths = <DateTime?>[];
  final projects = <Map<String, dynamic>>[
    {'id': 'p1', 'name': 'Morning count · Front shelves', 'status': 'draft'},
    {'id': 'p2', 'name': 'Evening count · Back store', 'status': 'draft'},
  ];
  @override
  Future<BranchExpirySnapshot> load(String branch, {DateTime? month}) async {
    loadedMonths.add(month);
    return BranchExpirySnapshot({
      'backend_ready': backendReady,
      'excel_import_ready': excelImportReady,
      'source_token': backendReady ? null : 'fixture-token',
      'month': month?.toIso8601String() ?? '2026-11-01',
      'revision': revision,
      'total': entries.length,
      'confirmed_at': confirmed ? '2026-11-03T11:40:00Z' : null,
      'unresolved_duplicates': reviewed.contains('duplicate') || confirmed
          ? 0
          : 1,
      'reviewed_keys': reviewed.toList(),
      'projects': projects,
    }, entries);
  }

  @override
  Future<void> mutate(
    String branch,
    int expected,
    String action,
    Map<String, dynamic> payload,
  ) async {
    expect(expected, revision);
    if (action == 'create_project' && failCreates > 0) {
      failCreates--;
      throw StateError('Could not create the project. Please retry.');
    }
    if (action == 'add' && failAdds > 0) {
      failAdds--;
      throw StateError('Could not save. Please try again.');
    }
    if ((action == 'update' || action == 'import_excel') && failUpdates > 0) {
      failUpdates--;
      throw StateError('Could not save. Please try again.');
    }
    actions.add(action);
    payloads.add(Map<String, dynamic>.from(payload));
    revision++;
    if (action == 'review') reviewed.add('${payload['key']}');
    if (action == 'confirm') confirmed = true;
    if (action == 'create_project') {
      projects.add({
        'id': 'p-$revision',
        'name': payload['name'],
        'status': 'draft',
      });
    }
    if (action == 'add') {
      entries.add(
        BranchExpiryEntry({
          'id': 'added-$revision',
          'session_id': payload['session_id'],
          'project_name': 'Web count',
          'item_code': payload['item_code'],
          'item_name': 'Artelac Advanced',
          'barcode': payload['barcode'],
          'unit_type': payload['unit_type'],
          'quantity': payload['quantity'],
          'expiry_date': payload['expiry_date'],
          'duplicate_key': 'added-$revision',
        }),
      );
    }
    if (action == 'delete_selected') {
      entries.removeWhere((e) => (payload['ids'] as List).contains(e.id));
    }
    if (action == 'remove_exact_duplicates') {
      final snapshot = await load('fixture');
      final removed = snapshot.exactDuplicates
          .expand((g) => g.skip(1))
          .map((e) => e.id)
          .toSet();
      entries.removeWhere((e) => removed.contains(e.id));
    }
    if (action == 'merge_selected') {
      final ids = Set<String>.from(payload['ids'] as List);
      final selected = entries.where((e) => ids.contains(e.id)).toList()
        ..sort((a, b) => a.id.compareTo(b.id));
      final total = selected.fold<num>(0, (sum, e) => sum + e.quantity);
      entries = entries
          .where((e) => !ids.contains(e.id) || e.id == selected.first.id)
          .map(
            (e) => e.id == selected.first.id
                ? BranchExpiryEntry({...e.data, 'quantity': total})
                : e,
          )
          .toList();
    }
    if (action == 'delete') entries.removeWhere((e) => e.id == payload['id']);
    if (action == 'update') {
      entries = entries
          .map(
            (e) => e.id == payload['id']
                ? BranchExpiryEntry({
                    ...e.data,
                    'quantity': payload['quantity'],
                    'expiry_date': payload['expiry_date'],
                  })
                : e,
          )
          .toList();
    }
    if (action == 'import_excel') {
      for (final raw in payload['changes'] as List) {
        final change = Map<String, dynamic>.from(raw as Map);
        if (change['action'] == 'delete') {
          entries.removeWhere((row) => row.id == change['id']);
        } else if (change['action'] == 'update') {
          entries = [
            for (final row in entries)
              if (row.id == change['id'])
                BranchExpiryEntry({
                  ...row.data,
                  'quantity': change['quantity'],
                  'expiry_date': change['expiry_date'],
                })
              else
                row,
          ];
        } else {
          entries.add(
            BranchExpiryEntry({
              'session_id': change['session_id'],
              'project_name': 'Web count',
              'item_code': change['item_code'],
              'item_name': 'Artelac Advanced',
              'unit_type': change['unit_type'],
              'barcode': change['barcode'],
              ...change,
              'id': 'added-$revision-${entries.length}',
              'duplicate_key': 'added-$revision-${entries.length}',
            }),
          );
        }
      }
    }
  }

  final products = <BranchExpiryProduct>[
    BranchExpiryProduct({
      'item_code': '16-01-00362',
      'item_name': 'Artelac Advanced',
      'barcodes': ['6291105570123'],
      'unit': 'BOX',
      'subunit': 'TABLET',
      'subunit_count': 30,
    }),
  ];
  @override
  Future<List<BranchExpiryProduct>> catalog({
    void Function(BranchExpiryCatalogProgress)? onProgress,
  }) async {
    onProgress?.call(
      BranchExpiryCatalogProgress(
        loaded: products.length,
        total: products.length,
        verified: true,
      ),
    );
    return List.of(products);
  }
}

class ExpiryExcelPicker extends FilePicker {
  final Uint8List bytes;
  ExpiryExcelPicker(this.bytes);

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    PlatformFile(name: 'near-expiry.xlsx', size: bytes.length, bytes: bytes),
  ]);
}

Future<void> startNearCheck(
  WidgetTester tester, {
  String projectId = 'p1',
}) async {
  await tester.tap(find.byKey(const ValueKey('expiry-count')));
  await tester.pumpAndSettle();
  final project = find.byKey(ValueKey('expiry-picker-project-$projectId'));
  if (project.evaluate().isNotEmpty) {
    await tester.tap(project);
    await tester.pumpAndSettle();
  }
}

Future<void> openPage(
  WidgetTester tester,
  ExpiryFake repo, {
  Size size = const Size(1440, 1100),
  DateTime? initialMonth,
  bool showBack = false,
  VoidCallback? onBack,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
      builder: (context, child) => showBack || onBack != null
          ? MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            )
          : child!,
      home: Scaffold(
        body: RepaintBoundary(
          key: const ValueKey('expiry-golden'),
          child: BranchNearExpiryPage(
            branchName: 'Asharej Branch',
            repository: repo,
            initialMonth: initialMonth,
            onBack: onBack ?? (showBack ? () {} : null),
            now: () => DateTime.utc(2026, 11, 3, 11, 30),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => precacheImage(
      const AssetImage('assets/images/near_expiry_warehouse.png'),
      tester.element(find.byType(BranchNearExpiryPage)),
    ),
  );
  await tester.runAsync(
    () => precacheImage(
      const AssetImage('assets/images/near_expiry_scanner_empty.png'),
      tester.element(find.byType(BranchNearExpiryPage)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> chooseCountExpiry(
  WidgetTester tester, {
  int year = 2027,
  int month = 2,
}) async {
  final picker = find.byWidgetPredicate(
    (w) => w is DropdownButtonFormField<DateTime>,
  );
  await Scrollable.ensureVisible(tester.element(picker), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(picker);
  await tester.pumpAndSettle();
  final label = '${month.toString().padLeft(2, '0')}/$year';
  await tester.ensureVisible(find.text(label).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'animated return button pulses, respects reduced motion and invokes navigation',
    (tester) async {
      var returned = 0;
      Widget host({bool reducedMotion = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reducedMotion),
          child: Scaffold(
            body: BranchExpiryOrderReturnButton(onPressed: () => returned++),
          ),
        ),
      );
      await tester.pumpWidget(host());
      final transform = find
          .descendant(
            of: find.byType(BranchExpiryOrderReturnButton),
            matching: find.byType(Transform),
          )
          .first;
      final initial = tester.widget<Transform>(transform).transform.storage[0];
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.widget<Transform>(transform).transform.storage[0],
        greaterThan(initial),
      );
      await tester.tap(find.text('Go to Order Page'));
      expect(returned, 1);
      await tester.pumpWidget(host(reducedMotion: true));
      await tester.pumpAndSettle();
      expect(tester.widget<Transform>(transform).transform.storage[0], 1);
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );
  testWidgets(
    'New project opens its scanner and selects the new project even when older projects exist',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(tester, repo);
      expect(find.text('New project'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('expiry-count')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New project').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Project name'),
        'New shelf check',
      );
      await tester.pump();
      await tester.tap(find.text('Create project'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['create_project']);
      expect(find.byType(BranchExpiryCountPage), findsOneWidget);
      expect(find.text('New shelf check'), findsOneWidget);
      expect(
        find.text('Artelac Advanced SDU Eye Drops 0.5 ml 30 s'),
        findsNothing,
      );
      await tester.tap(find.byTooltip('New project'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Project name'),
        'Second new shelf',
      );
      await tester.pump();
      await tester.tap(find.text('Create project'));
      await tester.pumpAndSettle();
      expect(
        find.byType(BranchExpiryCountPage),
        findsOneWidget,
        reason: 'Do not push a second scanner route from within the scanner.',
      );
      expect(find.text('Second new shelf'), findsOneWidget);
      await tester.tap(find.byTooltip('Back to monthly review'));
      await tester.pumpAndSettle();
      expect(find.byType(BranchExpiryCountPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cancelled or failed project creation stays on review', (
    tester,
  ) async {
    final repo = ExpiryFake()..failCreates = 1;
    await openPage(tester, repo);
    await tester.tap(find.byKey(const ValueKey('expiry-count')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New project').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close projects'));
    await tester.pumpAndSettle();
    expect(repo.actions, isEmpty);
    expect(find.byType(BranchExpiryCountPage), findsNothing);
    await tester.tap(find.byKey(const ValueKey('expiry-count')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New project').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Project name'),
      'Failed project',
    );
    await tester.pump();
    await tester.tap(find.text('Create project'));
    await tester.pumpAndSettle();
    expect(repo.actions, isEmpty);
    expect(find.byType(BranchExpiryCountPage), findsNothing);
    expect(
      find.text('Could not create the project. Please retry.'),
      findsOneWidget,
    );
  });
  testWidgets(
    'return to Daily Order remains visible on a narrow review header',
    (tester) async {
      var returned = 0;
      await openPage(
        tester,
        ExpiryFake(),
        size: const Size(390, 844),
        onBack: () => returned++,
      );
      await tester.tap(find.text('Go to Order Page'));
      await tester.pumpAndSettle();
      expect(returned, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Excel Add shows quantity addition before sending a new row',
    (tester) async {
      final repo = ExpiryFake()..excelImportReady = true;
      final bytes = BranchNearExpiryExcel.build(
        'Asharej Branch',
        await repo.load('Asharej Branch'),
      );
      FilePicker.platform = ExpiryExcelPicker(
        excel_fixture.edit(bytes, {
          'A9': 'Morning count · Front shelves',
          'C9': '16-01-00362',
          'D9': 'BOX',
          'E9': '2',
          'F9': 'February',
          'G9': '2027',
          'H9': 'Add',
        }),
      );
      await openPage(tester, repo);
      await tester.tap(find.text('Edit via Excel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import edited workbook'));
      await tester.pumpAndSettle();
      expect(find.text('1 to add · 0 to update · 0 to delete'), findsOneWidget);
      expect(find.textContaining('to saved quantity 3'), findsOneWidget);
      expect(repo.actions, isEmpty);
      await tester.tap(find.text('Apply changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      final row = (repo.payloads.single['changes'] as List).single as Map;
      expect(row['action'], 'add');
      expect(row['session_id'], 'p1');
      expect(row['quantity'], 2);
      expect(row.containsKey('id'), false);
      expect(tester.takeException(), isNull);
    },
    // Retain this scenario until the user restores the Edit via Excel menu.
    skip: true,
  );
  testWidgets(
    'Excel import shows the stale workbook row and blocks saving',
    (tester) async {
      final repo = ExpiryFake()..excelImportReady = true;
      const branch = 'Asharej Branch';
      final workbook = BranchNearExpiryExcel.build(
        branch,
        await repo.load(branch),
      );
      // An unchanged workbook skips rows subsequently changed on the server.
      // Explicitly edit the quantity to exercise the conflict warning.
      final archive = ZipDecoder().decodeBytes(workbook);
      final sheet = XmlDocument.parse(
        utf8.decode(archive.findFile('xl/worksheets/sheet1.xml')!.content),
      );
      final cell = sheet
          .findAllElements('c')
          .firstWhere((c) => c.getAttribute('r') == 'E6');
      cell.findElements('v').single.children
        ..clear()
        ..add(XmlText('9'));
      archive.addFile(
        ArchiveFile.string('xl/worksheets/sheet1.xml', sheet.toXmlString()),
      );
      FilePicker.platform = ExpiryExcelPicker(
        ZipEncoder().encodeBytes(archive),
      );
      repo.entries[0] = BranchExpiryEntry({
        ...repo.entries[0].data,
        'quantity': 7,
      });
      await openPage(tester, repo, size: const Size(390, 844));
      expect(find.text('Export report'), findsOneWidget);
      final menu = find.text('Edit via Excel');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -480));
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Download edit workbook'), findsOneWidget);
      expect(
        find.text('Preview your changes before saving them.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Import edited workbook'));
      await tester.pumpAndSettle();
      expect(find.text('Fix the Excel workbook'), findsOneWidget);
      expect(find.text('Row 6 · Entry'), findsOneWidget);
      expect(find.textContaining('changed after export'), findsOneWidget);
      expect(find.text('Apply changes'), findsNothing);
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), isNull);
    },
    // Retain this scenario until the user restores the Edit via Excel menu.
    skip: true,
  );
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'Ahem': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final file = File(
        '$root/bin/cache/artifacts/material_fonts/${entry.value}',
      );
      if (file.existsSync()) {
        await (FontLoader(
          entry.key,
        )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });
  tearDown(() {
    StoreBranchIdentityRegistry.groups.value = {};
  });
  test(
    'exact duplicate preview ignores differing quantities, units, names, barcodes and expiry months',
    () async {
      final repo = ExpiryFake();
      final base = repo.entries.first.data;
      repo.entries.addAll([
        BranchExpiryEntry({...base, 'id': 'copy', 'session_id': 'p2'}),
        BranchExpiryEntry({...base, 'id': 'barcode', 'barcode': 'other'}),
        BranchExpiryEntry({...base, 'id': 'name', 'item_name': 'Other label'}),
        BranchExpiryEntry({...base, 'id': 'unit', 'unit_type': 'TABLET'}),
        BranchExpiryEntry({...base, 'id': 'date', 'expiry_date': '2027-03-01'}),
      ]);
      final snapshot = await repo.load('fixture');
      expect(snapshot.redundantExactCount, 1);
      expect(snapshot.exactDuplicates.single.map((e) => e.id), ['1', 'copy']);
    },
  );
  testWidgets(
    'temporary history editing saves to October and confirmed historical months stay locked',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(
        tester,
        repo,
        initialMonth: DateTime(2026, 10),
        size: const Size(2000, 1200),
      );
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      expect(grid.allowEditing, isTrue);
      await grid.controller!.beginEdit(RowColumnIndex(0, 7));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-edit-quantity')),
        '6',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.actions, ['update']);
      expect(repo.payloads.single['month'], '2026-10-01');
      expect(repo.entries.first.quantity, 6);
      expect(find.byKey(const ValueKey('expiry-confirm')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('expiry-select-1')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('expiry-delete-selected')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      repo.confirmed = true;
      await openPage(
        tester,
        repo,
        initialMonth: DateTime(2026, 10),
        size: const Size(2000, 1200),
      );
      expect(
        tester.widget<SfDataGrid>(find.byType(SfDataGrid)).allowEditing,
        isFalse,
      );
      expect(
        find.byKey(const ValueKey('expiry-delete-selected')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('expiry-remove-duplicates')),
        findsNothing,
      );
      expect(find.byTooltip('Edit entry'), findsNothing);
      expect(find.text('Confirmed · read only'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'quantity editor retries failed writes and expiry editor picks month and year',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(tester, repo, size: const Size(2000, 1200));
      var grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      await grid.controller!.beginEdit(RowColumnIndex(0, 7));
      await tester.pumpAndSettle();
      final qty = find.byKey(const ValueKey('expiry-edit-quantity'));
      expect(qty, findsOneWidget);
      await tester.enterText(qty, '-2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(
        find.text('Enter zero or a positive quantity for BOX.'),
        findsOneWidget,
      );
      repo.failUpdates = 1;
      await tester.enterText(qty, '8');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(
        qty,
        findsOneWidget,
        reason: 'A failed server write must retain the edit dialog.',
      );
      expect(find.text('Could not save. Please try again.'), findsOneWidget);
      expect(tester.widget<TextField>(qty).controller!.text, '8');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.actions, ['update']);
      expect(repo.payloads.single['id'], '1');
      expect(repo.payloads.single['expected_quantity'], 3);
      expect(repo.entries.first.quantity, 8);
      expect(
        qty,
        findsNothing,
        reason: 'Successful cell saves must finish editing.',
      );
      grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      expect(
        grid.source.effectiveRows.first
            .getCells()
            .firstWhere((c) => c.columnName == 'quantity')
            .value,
        8,
      );
      final dateCell = find
          .descendant(
            of: find.byType(SfDataGrid),
            matching: find.text('Feb 2027'),
          )
          .first;
      await tester.tap(dateCell);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(dateCell);
      await tester.pumpAndSettle();
      expect(find.text('Edit expiry month'), findsOneWidget);
      expect(qty, findsNothing);
      expect(
        tester
            .widgetList<IconButton>(find.byType(IconButton))
            .singleWhere((button) => button.tooltip == 'Next year')
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('expiry-picker-month-4')));
      await tester.pumpAndSettle();
      expect(repo.actions, ['update']);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['update', 'update']);
      expect(repo.entries.first.expiry, DateTime(2027, 4));
      expect(repo.entries.first.quantity, 8);
      grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      await grid.controller!.beginEdit(RowColumnIndex(0, 7));
      await tester.pumpAndSettle();
      await tester.enterText(qty, '99');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(repo.actions, ['update', 'update']);
      expect(repo.entries.first.quantity, 8);
      expect(qty, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'quantity editor shows BOX and zero STRIP together and preserves both',
    (tester) async {
      final repo = ExpiryFake();
      repo.entries[0] = BranchExpiryEntry(
        expiryEntry('1', 'p1', 'duplicate', qty: 1),
      );
      repo.products[0] = BranchExpiryProduct({
        'item_code': '16-01-00362',
        'unit': 'BOX',
        'subunit': 'STRIP',
        'subunit_count': 3,
      });
      await openPage(
        tester,
        repo,
        size: const Size(2000, 1200),
        initialMonth: DateTime(2026, 10),
      );
      final quantity = find.byKey(const ValueKey('expiry-edit-quantity'));
      final grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      await grid.controller!.beginEdit(RowColumnIndex(0, 7));
      await tester.pumpAndSettle();
      final strip = find.byKey(const ValueKey('expiry-edit-quantity-strip'));
      expect(strip, findsOneWidget);
      expect(tester.widget<TextField>(strip).controller!.text, '0');
      expect(tester.widget<TextField>(quantity).controller!.text, '1');
      await tester.enterText(strip, '2');
      await tester.pump();
      expect(find.text('Total: 1.667 BOX'), findsOneWidget);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['add']);
      expect(repo.payloads.single, containsPair('require_new_unit', true));
      expect(repo.payloads.single, containsPair('month', '2026-10-01'));
      expect(repo.entries.first.quantity, 1);
      expect(repo.entries.last.unit, 'STRIP');
      expect(repo.entries.last.quantity, 2);
      expect(repo.entries.last.sessionId, 'p1');
      expect(repo.entries.last.expiry, repo.entries.first.expiry);
      final refreshed = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      await refreshed.controller!.beginEdit(RowColumnIndex(0, 7));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(quantity).controller!.text, '1');
      expect(tester.widget<TextField>(strip).controller!.text, '2');
      await tester.enterText(strip, '4');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['add', 'update']);
      expect(repo.entries.first.quantity, 1);
      expect(repo.entries.last.quantity, 4);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('selected delete and merge target only selected rows', (
    tester,
  ) async {
    final repo = ExpiryFake();
    await openPage(tester, repo, size: const Size(2000, 1200));
    await tester.tap(find.byKey(const ValueKey('expiry-select-1')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('expiry-delete-selected')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('expiry-select-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expiry-merge-selected')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Merge quantities'));
    await tester.pumpAndSettle();
    expect(repo.actions, ['merge_selected']);
    expect(repo.entries.length, 2);
    expect(repo.entries.first.quantity, 7);
    await tester.tap(find.byKey(const ValueKey('expiry-select-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expiry-select-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expiry-delete-selected')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete selected'));
    await tester.pumpAndSettle();
    expect(repo.actions, ['merge_selected', 'delete_selected']);
    expect(repo.entries, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'remove all duplicates keeps one unchanged quantity and ignores distinct quantities',
    (tester) async {
      final repo = ExpiryFake();
      repo.entries.add(BranchExpiryEntry(expiryEntry('4', 'p2', 'duplicate')));
      await openPage(tester, repo, size: const Size(2000, 1200));
      await tester.tap(find.byKey(const ValueKey('expiry-remove-duplicates')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Remove all duplicates'),
      );
      await tester.pumpAndSettle();
      expect(repo.actions, ['remove_exact_duplicates']);
      expect(repo.entries.map((e) => e.id), ['1', '2', '3']);
      expect(repo.entries.first.quantity, 3);
      expect(repo.entries[1].quantity, 4);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Excel filters retain duplicate context, selection follows visible rows and widths survive filtering',
    (tester) async {
      tester.view.physicalSize = const Size(2000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final snapshot = await ExpiryFake().load('SAMA');
      final key = GlobalKey<BranchExpiryReviewGridState>();
      var selected = <String>{};
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setLocal) => BranchExpiryReviewGrid(
                key: key,
                groups: snapshot.groups,
                readOnly: false,
                busy: false,
                selectedIds: selected,
                onSelectionChanged: (ids) => setLocal(() => selected = ids),
                onEdit: (_) {},
                onDelete: (_) {},
                onReview: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expiry-column-filter-name')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('datagrid_filtering_checkbox_listView'),
        ),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(10, 790));
      await tester.pumpAndSettle();
      var grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      final column = grid.columns.firstWhere((c) => c.columnName == 'name');
      grid.onColumnResizeUpdate!(
        ColumnResizeUpdateDetails(column: column, width: 520, columnIndex: 4),
      );
      await tester.pumpAndSettle();
      grid.source.addFilter(
        'project',
        const FilterCondition(
          type: FilterType.equals,
          value: 'Morning count · Front shelves',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        key.currentState!.visibleEntries.map((e) => e.id),
        containsAll(['1', '2']),
      );
      expect(key.currentState!.visibleEntries.length, 2);
      await tester.tap(find.byKey(const ValueKey('expiry-select-visible')));
      await tester.pumpAndSettle();
      expect(selected, {'1', '2'});
      grid = tester.widget<SfDataGrid>(find.byType(SfDataGrid));
      expect(grid.columns.firstWhere((c) => c.columnName == 'name').width, 520);
      grid.source.clearFilters();
      await tester.pumpAndSettle();
      expect(key.currentState!.visibleEntries.length, 3);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'spreadsheet sorting preserves whole duplicate groups and editing targets the sorted row',
    (tester) async {
      tester.view.physicalSize = const Size(2000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final snapshot = await ExpiryFake().load('SAMA');
      final edited = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BranchExpiryReviewGrid(
              groups: snapshot.groups,
              readOnly: false,
              busy: false,
              onEdit: (e) => edited.add(e.id),
              onDelete: (_) {},
              onReview: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final source = tester.widget<SfDataGrid>(find.byType(SfDataGrid)).source;
      source.sortedColumns.add(
        const SortColumnDetails(
          name: 'quantity',
          sortDirection: DataGridSortDirection.descending,
        ),
      );
      await source.sort();
      await tester.pumpAndSettle();
      final quantities = source.effectiveRows
          .map(
            (r) => r
                .getCells()
                .firstWhere((c) => c.columnName == 'quantity')
                .value,
          )
          .toList();
      expect(quantities, [4, 3, 12]);
      await tester.tap(find.byTooltip('Edit entry').first);
      expect(edited, ['2']);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.text('4 BOX'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SfDataGrid>(find.byType(SfDataGrid))
            .controller!
            .currentCell
            .columnIndex,
        7,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(copied, '4');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'October project history loads explicitly and switching back restores current counting',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(
        tester,
        repo,
        initialMonth: DateTime(2026, 10),
        showBack: true,
        size: const Size(1781, 883),
      );
      await expectLater(
        find.byKey(const ValueKey('expiry-golden')),
        matchesGoldenFile('goldens/branch_near_expiry_reference_web.png'),
      );
      expect(repo.loadedMonths.last, DateTime(2026, 10));
      expect(find.text('Historical month · test editing'), findsOneWidget);
      expect(find.byKey(const ValueKey('expiry-count')), findsNothing);
      expect(find.byKey(const ValueKey('expiry-confirm')), findsNothing);
      expect(find.byTooltip('Edit entry'), findsWidgets);
      expect(
        find.byKey(const ValueKey('expiry-remove-duplicates')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('expiry-review-month')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile('goldens/branch_near_expiry_month_menu.png'),
      );
      await tester.tap(find.text('November 2026').last);
      await tester.pumpAndSettle();
      expect(repo.loadedMonths.last, DateTime(2026, 11));
      expect(find.text('Historical month'), findsNothing);
      expect(find.byKey(const ValueKey('expiry-count')), findsOneWidget);
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'summary cards filter duplicates and pending review independently',
    (tester) async {
      final repo = ExpiryFake()..reviewed.add('duplicate');
      await openPage(tester, repo);
      await tester.tap(find.byKey(const ValueKey('expiry-stat-3')));
      await tester.pumpAndSettle();
      expect(find.text('Pending review'), findsOneWidget);
      expect(find.text('No matching entries'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('expiry-stat-2')));
      await tester.tap(find.byKey(const ValueKey('expiry-stat-2')));
      await tester.pumpAndSettle();
      expect(find.text('Pending review'), findsNothing);
      expect(find.text('Reviewed duplicate'), findsWidgets);
      expect(find.text('No matching entries'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, 'All entries'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All entries'))
            .selected,
        isTrue,
      );
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'count exports decorate group 71 before worker preparation and keep other branches unchanged',
    () {
      StoreBranchIdentityRegistry.groups.value = {
        'ASHAREJ BRANCH': '71',
        'NATIONAL': 'APG',
      };
      final entry = BranchExpiryEntry(expiryEntry('1', 'p1', 'one'));
      final products = [
        BranchExpiryProduct({'item_code': entry.itemCode, 'unit': 'BOX'}),
      ];
      final rows = branchExpiryCountExportRows('Asharej Branch', [
        entry,
      ], products: products);
      expect(rows.single['Branch'], '71 Asharej Branch');
      expect(rows.single['Quantity'], 3);
      expect(rows.single['Expiry Month'], '02/2027');
      final report = StockExcelReport(rows, 'near_expiry_count.xlsx');
      expect(report.values.single.first, '71 Asharej Branch');
      expect(
        branchExpiryCountExportRows('NATIONAL', [
          entry,
        ], products: products).single['Branch'],
        'NATIONAL',
      );
      expect(entry.quantity, 3);
    },
  );
  testWidgets('counting remains available without monthly confirmation setup', (
    tester,
  ) async {
    final repo = ExpiryFake()..backendReady = false;
    StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': 'APG'};
    await openPage(tester, repo);
    expect(find.text('Asharej Branch'), findsOneWidget);
    expect(find.text('71 Asharej Branch'), findsNothing);
    expect(find.text('Near Check available'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('expiry-count')))
          .onPressed,
      isNotNull,
    );
    expect(find.byKey(const ValueKey('expiry-confirm')), findsNothing);
    expect(find.byTooltip('Edit entry'), findsWidgets);
    expect(find.textContaining('Artelac Advanced SDU'), findsNWidgets(2));
    expect(repo.actions, isEmpty);
  });
  testWidgets(
    'keyboard search, quantity controls, expiry selection and Ctrl Enter form a continuous count',
    (tester) async {
      final repo = ExpiryFake();
      repo.products.add(
        BranchExpiryProduct({
          'item_code': 'P2',
          'item_name': 'Artelac Plus',
          'unit': 'BOX',
          'barcodes': ['SECOND'],
        }),
      );
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-scan-product')),
        'Artelac',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('expiry-item-name')))
            .controller!
            .text,
        'Artelac Plus',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('expiry-quantity')))
            .controller!
            .text,
        '1',
      );
      await tester.tap(find.byTooltip('Increase quantity'));
      await chooseCountExpiry(tester, year: 2027, month: 5);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(repo.actions, ['add']);
      expect(repo.payloads.single['item_code'], 'P2');
      expect(repo.payloads.single['quantity'], 2);
      expect(repo.payloads.single['expiry_date'], '2027-05-01');
      final scanner = tester.widget<TextField>(
        find.byKey(const ValueKey('expiry-scan-product')),
      );
      expect(scanner.controller!.text, isEmpty);
      expect(scanner.focusNode!.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'table scroll and responsive reflow preserve an unfinished count',
    (tester) async {
      final repo = ExpiryFake();
      repo.entries = [
        for (var i = 0; i < 20; i++)
          BranchExpiryEntry(expiryEntry('row-$i', 'p1', 'key-$i')),
      ];
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-scan-product')),
        '6291105570123',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-quantity')),
        '7',
      );
      await chooseCountExpiry(tester, year: 2027, month: 5);
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(
        find.byKey(const ValueKey('expiry-count-entry-panel')),
      );
      await tester.drag(
        find.byKey(const ValueKey('expiry-counted-items-scroll')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(
          find.byKey(const ValueKey('expiry-count-entry-panel')),
        ),
        before,
      );
      for (final size in [const Size(820, 1000), const Size(1440, 1100)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('expiry-item-name')))
              .controller!
              .text,
          'Artelac Advanced',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('expiry-quantity')))
              .controller!
              .text,
          '7',
        );
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('expiry-approve')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      }
      expect(repo.actions, isEmpty);
    },
  );
  testWidgets('a failed save keeps entered details for a safe retry', (
    tester,
  ) async {
    final repo = ExpiryFake()..failAdds = 1;
    await openPage(tester, repo);
    await startNearCheck(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('expiry-scan-product')),
      '6291105570123',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expiry-quantity')), '4');
    await chooseCountExpiry(tester, month: 3);
    await tester.ensureVisible(find.byKey(const ValueKey('expiry-approve')));
    await tester.tap(find.byKey(const ValueKey('expiry-approve')));
    await tester.pumpAndSettle();
    expect(repo.actions, isEmpty);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('expiry-quantity')))
          .controller!
          .text,
      '4',
    );
    expect(
      tester
          .state<FormFieldState<DateTime>>(
            find.byWidgetPredicate(
              (w) => w is DropdownButtonFormField<DateTime>,
            ),
          )
          .value,
      DateTime(2027, 3),
    );
    expect(find.text('Could not save. Please try again.'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('expiry-approve')));
    await tester.pumpAndSettle();
    expect(repo.actions, ['add']);
    expect(repo.payloads.single['quantity'], 4);
    expect(find.text('Artelac Advanced saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'a repeated product warns on scan and asks before adding to its saved quantity',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-scan-product')),
        '6291105570123',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('expiry-previous-product-notice')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('expiry-quantity')),
        '2',
      );
      await chooseCountExpiry(tester);
      await tester.tap(find.byKey(const ValueKey('expiry-approve')));
      await tester.pumpAndSettle();
      expect(find.text('Product already recorded'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Product already recorded'), findsOneWidget);
      expect(find.text('Add 2 BOX'), findsOneWidget);
      expect(repo.actions, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('expiry-quantity')))
            .controller!
            .text,
        '2',
      );
      await tester.tap(find.byKey(const ValueKey('expiry-approve')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 2 BOX'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['add']);
      expect(repo.payloads.single['quantity'], 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('approval stays disabled until all fields are valid', (
    tester,
  ) async {
    final repo = ExpiryFake();
    await openPage(tester, repo);
    await startNearCheck(tester);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('expiry-approve')))
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const ValueKey('expiry-scan-product')),
      '6291105570123',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expiry-quantity')), '0');
    await chooseCountExpiry(tester);
    await tester.pumpAndSettle();
    expect(find.text('Enter a positive quantity'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('expiry-approve')))
          .onPressed,
      isNull,
    );
    expect(repo.actions, isEmpty);
    await tester.enterText(find.byKey(const ValueKey('expiry-quantity')), '3');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('expiry-approve')))
          .onPressed,
      isNotNull,
    );
  });
  testWidgets(
    'sync recovers when the selected project is removed on another device',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-scan-product')),
        '6291105570123',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      repo.projects.removeWhere((p) => p['id'] == 'p1');
      await tester.tap(find.text('Upload'));
      await tester.pumpAndSettle();
      expect(find.text('Evening count · Back store'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('expiry-item-name')))
            .controller!
            .text,
        isEmpty,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('expiry-approve')))
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [const Size(390, 844), const Size(820, 1000)]) {
    testWidgets(
      'counting layout and controls fit browser ${size.width.toInt()}px',
      (tester) async {
        await openPage(tester, ExpiryFake(), size: size);
        await startNearCheck(tester);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('expiry-scan-product')),
          '6291105570123',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await chooseCountExpiry(tester);
        expect(tester.takeException(), isNull);
        final scroll = find
            .descendant(
              of: find.byKey(const ValueKey('expiry-count-page-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('expiry-approve')),
          200,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.byTooltip('Edit Near Check entry'),
          200,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'empty branch can create its first project and open counting directly',
    (tester) async {
      final repo = ExpiryFake()
        ..backendReady = false
        ..entries.clear()
        ..projects.clear();
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Project name'),
        'November web count',
      );
      await tester.pump();
      await tester.tap(find.text('Create project'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['create_project']);
      expect(find.text('Near Expiry'), findsOneWidget);
      expect(find.byKey(const ValueKey('expiry-scan-product')), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile('goldens/branch_near_expiry_counting_empty_web.png'),
      );
      await tester.scrollUntilVisible(
        find.text('No scanned products yet.'),
        250,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('expiry-count-page-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('No scanned products yet.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'counting opens a standalone page with the reference field order and editable entries',
    (tester) async {
      StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': '71'};
      final repo = ExpiryFake()..backendReady = false;
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-scan-product')),
        '6291105570123',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byKey(const ValueKey('expiry-item-name')), findsOneWidget);
      expect(find.text('Unit Type'), findsOneWidget);
      expect(find.text('Quantity'), findsWidgets);
      expect(find.text('Expiry Date (MM/YYYY)'), findsOneWidget);
      expect(find.text('Approve'), findsOneWidget);
      expect(find.byKey(const ValueKey('expiry-scan-product')), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('expiry-item-name'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('expiry-quantity'))).dy,
        ),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('expiry-quantity'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('expiry-approve'))).dy,
        ),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('expiry-item-name'))).dx,
        greaterThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('expiry-search-scanned')))
              .dx,
        ),
        reason:
            'Desktop counting places the entry form on the right of the saved table.',
      );
      await tester.enterText(
        find.byKey(const ValueKey('expiry-quantity')),
        '2',
      );
      await chooseCountExpiry(tester);
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile('goldens/branch_near_expiry_counting_web.png'),
      );
      tester.view.physicalSize = const Size(1916, 900);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.byTooltip('Edit Near Check entry')).dy,
        lessThan(900),
        reason:
            'Counting and the first saved row should share the desktop viewport.',
      );
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile('goldens/branch_near_expiry_counting_full_web.png'),
      );
      tester.view.physicalSize = const Size(1440, 1100);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byTooltip('Edit Near Check entry'),
        250,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('expiry-count-page-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit Near Check entry'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('expiry-edit-quantity')),
        '11',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['update']);
      expect(find.text('11 BOX'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'review entries and controls render without overflow on desktop and phone',
    (tester) async {
      StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': '71'};
      await openPage(tester, ExpiryFake());
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const ValueKey('expiry-golden')),
        matchesGoldenFile('goldens/branch_near_expiry_review_desktop.png'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await openPage(tester, ExpiryFake(), size: const Size(390, 844));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1300));
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const ValueKey('expiry-golden')),
        matchesGoldenFile('goldens/branch_near_expiry_review_mobile.png'),
      );
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'duplicates retain units, prioritize unresolved groups, and sum only compatible entries',
    () async {
      final repo = ExpiryFake();
      final s = await repo.load('Asharej Branch');
      expect(s.groups.first.duplicate, true);
      expect(s.groups.first.quantity, 7);
      expect(s.groups.last.quantity, 12);
      expect(s.groups.last.first.unit, 'TABLET');
      repo.reviewed.add('duplicate');
      expect((await repo.load('Asharej Branch')).groups.first.reviewed, true);
    },
  );

  testWidgets('desktop review design and authoritative branch 71 label', (
    tester,
  ) async {
    StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': '71'};
    await openPage(tester, ExpiryFake());
    expect(find.text('71 Asharej Branch'), findsOneWidget);
    expect(find.text('2 repeated entries'), findsWidgets);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('expiry-confirm')))
          .onPressed,
      isNotNull,
    );
    await expectLater(
      find.byKey(const ValueKey('expiry-golden')),
      matchesGoldenFile('goldens/branch_near_expiry_desktop.png'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'review unlocks confirm and confirmation removes all editing controls',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(tester, repo);
      await tester.tap(
        find.widgetWithText(TextButton, '2 repeated entries').first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Keep separate · reviewed'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep separate · reviewed'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['review']);
      await tester.tap(find.byKey(const ValueKey('expiry-confirm')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Further changes require Inventory to reopen it.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('expiry-review-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expiry-review-final-confirm')));
      await tester.pumpAndSettle();
      expect(repo.actions, ['review', 'confirm']);
      expect(find.byKey(const ValueKey('expiry-confirm')), findsNothing);
      expect(find.byTooltip('Edit entry'), findsNothing);
      expect(find.byKey(const ValueKey('expiry-count')), findsNothing);
      expect(find.text('Confirmed · read only'), findsOneWidget);
    },
  );

  testWidgets(
    'phone design has no overflow and branch metadata refreshes after opening',
    (tester) async {
      await openPage(tester, ExpiryFake(), size: const Size(390, 844));
      expect(find.text('Asharej Branch'), findsOneWidget);
      StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': '71'};
      await tester.pumpAndSettle();
      expect(find.text('71 Asharej Branch'), findsOneWidget);
      await expectLater(
        find.byKey(const ValueKey('expiry-golden')),
        matchesGoldenFile('goldens/branch_near_expiry_mobile.png'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'barcode finds APG product and saves explicit unit, quantity, project and expiry',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, 'Scan or Search Product');
      await tester.enterText(search, '6291105570123');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('expiry-item-name')))
            .controller!
            .text,
        'Artelac Advanced',
      );
      await tester.enterText(
        find.byKey(const ValueKey('expiry-quantity')),
        '1',
      );
      await chooseCountExpiry(tester);
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 1 BOX'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['add']);
      expect(find.text('Artelac Advanced saved'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
