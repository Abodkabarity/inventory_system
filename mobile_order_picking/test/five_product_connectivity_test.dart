import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/pick_list_page.dart';
import 'package:mobile_order_picking/presentation/pages/scanner_page.dart';
import 'package:mobile_order_picking/presentation/widgets/batch_pick_dialog.dart';
import 'batch_pick_dialog_test.dart' show FakeRepository;
import 'pick_completion_test.dart' show product;

class FiveRepo extends FakeRepository {
  bool online = true;
  final lines = <String, BatchPick>{};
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
    actions.add('$itemCode:$action');
    if (!online) throw Exception('Connection lost');
    if (action == 'scan_reserve' || action == 'confirm_pick') {
      final confirmed = action == 'confirm_pick';
      lines[itemCode] = BatchPick(
        id: itemCode,
        itemCode: itemCode,
        revision: revision + 1,
        status: confirmed ? 'confirmed' : 'reserved',
        qty: confirmed ? qty! : 10,
        expectedQty: 10,
        scannedBarcode: barcode ?? '',
        allocations: [
          BatchAllocation(batchNo: 'B1', qty: confirmed ? qty! : 10),
        ],
        handledAt: confirmed ? DateTime.utc(2026, 12, 7) : null,
      );
    }
    final l = lines[itemCode];
    return BatchWorkspace(
      revision: l?.revision ?? 0,
      busy: false,
      heldBy: '',
      reportDate: '2026-12-07',
      line: l,
      stock: const [],
    );
  }

  @override
  Future<Map<String, BatchPick>> loadBatchPicks({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  }) async => Map.of(lines);
}

class FiveBloc extends MobileOrderBloc {
  FiveBloc(FiveRepo super.r)
    : super(currentWorkDate: () => product('P1').movementDate) {
    emit(
      MobileOrderState.initial().copyWith(
        status: MobileOrderStatus.picking,
        date: product('P1').movementDate,
        selectedBranch: 'TEST',
        pickerName: 'Picker',
        selectedCategory: PickCategory.medicine,
        items: [for (var i = 1; i <= 5; i++) product('P$i')],
      ),
    );
  }
}

void main() {
  testWidgets(
    'five products: online, offline allocation, recovery, offline confirmation and reconnection',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = FiveRepo();
      // Use one repository consistently for UI and authoritative fake server.
      final b = FiveBloc(r);
      addTearDown(b.close);
      late ValueChanged<List<String>> feed;
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<MobileOrderBloc>.value(
            value: b,
            child: PickListPage(
              scannerBuilder: (item) => ScannerPage(
                item: item,
                cameraBuilder: (f) {
                  feed = f;
                  return const ColoredBox(color: Colors.black);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> scan(String code) async {
        await tester.ensureVisible(find.byKey(ValueKey('pick_$code')));
        await tester.tap(find.byKey(ValueKey('pick_$code')));
        await tester.pumpAndSettle();
        feed(['6291109121862']);
        await tester.pumpAndSettle();
      }

      Future<void> confirm(String value) async {
        await tester.enterText(
          find.byKey(const ValueKey('actual-picked-qty')),
          value,
        );
        await tester.tap(find.text('Confirm Qty'));
        await tester.pumpAndSettle();
      }

      await scan('P1');
      expect(find.byType(BatchPickDialog), findsOneWidget);
      await confirm('10');
      expect(r.lines['P1']!.qty, 10);
      await scan('P2');
      await confirm('5');
      expect(r.lines['P2']!.qty, 5);
      r.online = false;
      await scan('P3');
      expect(find.byType(BatchPickDialog), findsNothing);
      expect(r.lines.containsKey('P3'), false);
      expect(find.textContaining('Connection lost'), findsWidgets);
      r.online = true;
      await scan('P3');
      await confirm('8');
      expect(r.lines['P3']!.qty, 8);
      await scan('P4');
      r.online = false;
      await confirm('4');
      expect(find.text('Check saved status'), findsOneWidget);
      expect(r.lines['P4']!.status, 'reserved');
      r.online = true;
      await tester.tap(find.text('Check saved status'));
      await tester.pumpAndSettle();
      expect(find.byType(BatchPickDialog), findsOneWidget);
      await confirm('4');
      expect(r.lines['P4']!.qty, 4);
      await scan('P5');
      await confirm('10');
      expect(r.lines.length, 5);
      expect(r.lines.values.every((l) => l.status == 'confirmed'), true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
