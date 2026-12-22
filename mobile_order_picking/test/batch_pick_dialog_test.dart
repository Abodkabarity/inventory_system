import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/core/store_branch_identity_registry.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/mobile_order_repository.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/widgets/batch_pick_dialog.dart';

final item = MobileOrderItem(
  movementId: '1',
  branch: 'TEST',
  movementDate: DateTime(2026, 11, 27),
  itemCode: '001',
  itemName: 'Example medicine 500 mg',
  barcode: '123',
  validBarcodes: const ['123', 'ALT'],
  supplier: '',
  category: '',
  classification: 'Medicine',
  expectedQty: 10,
  sourceId: '',
);
BatchPick reserved({String status = 'reserved', num amount = 10}) => BatchPick(
  id: 'line',
  itemCode: '001',
  revision: 2,
  status: status,
  qty: amount,
  expectedQty: 10,
  scannedBarcode: '123',
  allocations: const [
    BatchAllocation(batchNo: '000123', qty: 5),
    BatchAllocation(batchNo: '', qty: 5),
  ],
);

class FakeRepository implements MobileOrderRepository {
  BatchPick? line;
  String? failAction;
  bool loseConfirm = false;
  final actions = <String>[];
  BatchWorkspace get view => BatchWorkspace(
    revision: line?.revision ?? 0,
    busy: false,
    heldBy: '',
    reportDate: '2026-11-27',
    line: line,
    stock: const [],
  );
  @override
  Future<BatchWorkspace> batchAction({
    required String action,
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
    required String itemCode,
    num? qty,
    int revision = 0,
    String? barcode,
    bool returned = false,
    List<BatchAllocation>? missingBatches,
  }) async {
    actions.add(action);
    if (failAction == action) throw Exception('Connection lost');
    if (action == 'scan_reserve') line ??= reserved();
    if (action == 'amend_pick') {
      if (qty! < line!.qty) expect(returned, isFalse);
      line = BatchPick(
        pendingUpdate: line!.uploaded || line!.pendingUpdate,
        missingBatches: missingBatches ?? const [],
        id: 'line',
        itemCode: itemCode,
        revision: revision + 1,
        status: 'confirmed',
        qty: qty,
        expectedQty: 10,
        scannedBarcode: barcode!,
        allocations: [
          const BatchAllocation(batchNo: 'OLD', qty: 1),
          if (qty > 1) BatchAllocation(batchNo: 'EXTRA', qty: qty - 1),
        ],
      );
    }
    if (action == 'confirm_pick') {
      expect(barcode, '123');
      line = BatchPick(
        missingBatches: missingBatches ?? const [],
        id: 'line',
        itemCode: itemCode,
        revision: revision + 1,
        status: 'confirmed',
        qty: qty!,
        expectedQty: 10,
        scannedBarcode: barcode!,
        allocations: const [],
        handledAt: DateTime.utc(2026, 11, 27, 12),
      );
      if (loseConfirm) throw Exception('Response lost');
    }
    if (action == 'not_found' || action == 'barcode_unreadable') {
      if (line?.allocations.isNotEmpty == true) expect(returned, isFalse);
      line = BatchPick(
        pendingUpdate: line?.uploaded == true || line?.pendingUpdate == true,
        missingBatches: missingBatches ?? const [],
        id: 'line',
        itemCode: itemCode,
        revision: revision + 1,
        status: 'confirmed',
        qty: action == 'barcode_unreadable' ? (qty ?? 0) : 0,
        expectedQty: 10,
        scannedBarcode: '',
        allocations: action == 'barcode_unreadable' && (qty ?? 0) > 0
            ? [BatchAllocation(batchNo: 'UNREAD', qty: qty!)]
            : const [],
        notFound: action == 'not_found',
        barcodeUnreadable: action == 'barcode_unreadable',
        handledAt: DateTime.utc(2026, 11, 27, 12),
      );
    }
    if (action == 'release') {
      expect(returned, isTrue);
      line = null;
    }
    return view;
  }

  @override
  Future<Map<String, BatchPick>> loadBatchPicks({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async => line == null ? {} : {line!.itemCode: line!};
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> open(
  WidgetTester tester,
  FakeRepository repo, {
  Size size = const Size(390, 844),
  num? maxOfflineQty,
  List<BatchAllocation>? batchBudget,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  StoreBranchIdentityRegistry.groups.value = {'TEST': '71'};
  final state = MobileOrderState.initial().copyWith(
    selectedBranch: 'TEST',
    pickerName: 'Picker',
    selectedCategory: PickCategory.medicine,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: RepaintBoundary(
          key: const ValueKey('screen'),
          child: BatchPickDialog(
            item: item,
            maxOfflineQty: maxOfflineQty,
            batchBudget: batchBudget,
            workspace: state,
            repository: repo,
            reservation: repo.view,
            scannedBarcode: '123',
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'missing batch checkbox saves with Qty and can be cleared on edit',
    (tester) async {
      final repo = FakeRepository()..line = reserved();
      Future<void> launch() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<BatchWorkspace>(
                    context: context,
                    builder: (_) => BatchPickDialog(
                      item: item,
                      workspace: MobileOrderState.initial().copyWith(
                        selectedBranch: 'TEST',
                        pickerName: 'Picker',
                        selectedCategory: PickCategory.medicine,
                      ),
                      repository: repo,
                      reservation: repo.view,
                      scannedBarcode: '123',
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
      }

      tester.view.physicalSize = const Size(700, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await launch();
      final check = find.byKey(const ValueKey('missing-batch-000123'));
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.enterText(
        find.byKey(const ValueKey('actual-picked-qty')),
        '7',
      );
      await tester.tap(find.text('Confirm Qty'));
      await tester.pumpAndSettle();
      expect(repo.line!.qty, 7);
      expect(repo.line!.missingBatches, const [
        BatchAllocation(batchNo: '000123', qty: 5),
      ]);
      expect(repo.line!.notFound, false);
      repo.line = BatchPick(
        id: 'line',
        itemCode: '001',
        revision: 3,
        status: 'confirmed',
        qty: 7,
        expectedQty: 10,
        scannedBarcode: '123',
        missingBatches: repo.line!.missingBatches,
        allocations: reserved().allocations,
      );
      await launch();
      expect(tester.widget<CheckboxListTile>(check).value, true);
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(repo.line!.qty, 7);
      expect(repo.line!.missingBatches, isEmpty);
    },
  );

  testWidgets('zero budget accepts Qty zero as Not found', (tester) async {
    final repo = FakeRepository()
      ..line = const BatchPick(
        id: 'zero',
        itemCode: '001',
        revision: 1,
        status: 'reserved',
        qty: 0,
        expectedQty: 10,
        scannedBarcode: '123',
        allocations: [],
      );
    await open(tester, repo);
    expect(find.byKey(const ValueKey('actual-picked-qty')), findsOneWidget);
    expect(find.textContaining('No positive batch stock'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('actual-picked-qty')),
      '0',
    );
    await tester.tap(find.text('Confirm Qty'));
    await tester.pumpAndSettle();
    expect(repo.line!.qty, 0);
    expect(repo.line!.notFound, true);
    expect(repo.actions, ['not_found']);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'offline amendment validates the downloaded budget before attempting a write',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved(status: 'confirmed', amount: 2);
      await open(tester, repo, maxOfflineQty: 3);
      await tester.enterText(
        find.byKey(const ValueKey('actual-picked-qty')),
        '4',
      );
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(find.text('Enter the actual Qty from 0 up to 3.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'confirmed partial scan preloads Qty and previews the new batches before saving',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved(status: 'confirmed', amount: 1);
      await open(
        tester,
        repo,
        maxOfflineQty: 10,
        batchBudget: const [
          BatchAllocation(batchNo: 'OLD', qty: 1),
          BatchAllocation(batchNo: 'EXTRA', qty: 9),
        ],
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        '1',
      );
      expect(find.text('Previously prepared Qty: 1'), findsOneWidget);
      expect(repo.actions, isEmpty);
      await tester.enterText(find.byType(TextField), '2');
      await tester.pumpAndSettle();
      expect(find.text('EXTRA'), findsOneWidget);
      expect(find.byType(BatchPickDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('screen')),
        matchesGoldenFile('goldens/amend_picked_qty_mobile.png'),
      );
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['amend_pick']);
      expect(repo.line!.qty, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'reducing confirmed Qty saves directly without a returned-stock confirmation',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved(status: 'confirmed', amount: 7);
      await open(tester, repo);
      await tester.enterText(find.byType(TextField), '6');
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(find.text('Return the removed Qty first'), findsNothing);
      expect(repo.line!.qty, 6);
      expect(repo.actions, ['amend_pick']);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'uploaded completion preloads an editable total and failed increase preserves old Qty',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved(status: 'submitted', amount: 1);
      await open(tester, repo);
      expect(find.byKey(const ValueKey('actual-picked-qty')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        '1',
      );
      expect(find.text('Update Qty'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      repo.line = reserved(status: 'confirmed', amount: 1);
      repo.failAction = 'amend_pick';
      await open(tester, repo);
      await tester.enterText(find.byType(TextField), '2');
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(repo.line!.qty, 1);
      expect(find.textContaining('Connection lost'), findsOneWidget);
      expect(find.text('Check saved status'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  test(
    'authoritative branch formatting keeps non-71 names and prefixes once',
    () {
      StoreBranchIdentityRegistry.groups.value = {
        'A': '71',
        'B': 'APG',
        '71 C': '71',
      };
      expect(StoreBranchIdentityRegistry.displayName('A'), '71 A');
      expect(StoreBranchIdentityRegistry.displayName('B'), 'B');
      expect(StoreBranchIdentityRegistry.displayName('71 C'), '71 C');
    },
  );
  testWidgets(
    'reserved dialog is immediate, actual Qty blank, no extra read/reserve/scanner controls',
    (tester) async {
      final repo = FakeRepository()..line = reserved();
      await open(tester, repo);
      expect(repo.actions, isEmpty);
      expect(find.textContaining('71 TEST'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        isEmpty,
      );
      expect(find.text('000123'), findsOneWidget);
      expect(find.text('TAKE QTY'), findsNWidgets(2));
      expect(find.text('Reserve for picking'), findsNothing);
      expect(find.text('Available to other picks now'), findsNothing);
      expect(find.text('Scan & confirm Qty'), findsNothing);
      expect(find.text('Not found'), findsNothing);
      await tester.tap(find.text('Confirm Qty'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter the actual Qty'), findsOneWidget);
      expect(repo.actions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'confirmation failure never shows success and a lost response can be checked',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved()
        ..loseConfirm = true;
      await open(tester, repo);
      await tester.enterText(find.byType(TextField), '7');
      await tester.tap(find.text('Confirm Qty'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['confirm_pick']);
      expect(find.textContaining('Response lost'), findsOneWidget);
      expect(find.text('Check saved status'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final screen in [
    ('mobile', const Size(390, 844)),
    ('wide', const Size(960, 900)),
  ]) {
    testWidgets('simple clear quantity dialog ${screen.$1}', (tester) async {
      await open(tester, FakeRepository()..line = reserved(), size: screen.$2);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('screen')),
        matchesGoldenFile('goldens/batch_pick_${screen.$1}.png'),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
