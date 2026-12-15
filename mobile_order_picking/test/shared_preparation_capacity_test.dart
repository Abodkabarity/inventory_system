import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/data/offline_workspace.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'batch_pick_dialog_test.dart' as dialog;
import 'pick_completion_test.dart' show product;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'shared positive batch is visible with a blank Qty despite zero exclusive reservation',
    (t) async {
      final r = dialog.FakeRepository()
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
      await dialog.open(
        t,
        r,
        maxOfflineQty: 10,
        batchBudget: const [BatchAllocation(batchNo: 'POSITIVE', qty: 10)],
      );
      expect(find.text('POSITIVE'), findsOneWidget);
      expect(find.textContaining('No positive batch stock'), findsNothing);
      expect(find.textContaining('Short Qty'), findsNothing);
      expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        '',
      );
      await t.enterText(find.byKey(const ValueKey('actual-picked-qty')), '1');
      await t.tap(find.text('Confirm Qty'));
      await t.pumpAndSettle();
      expect(r.actions, ['confirm_pick']);
      expect(r.line!.qty, 1);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  test(
    'nonexclusive downloaded plan saves offline, restarts, and keeps exact dirty revision',
    () async {
      final p = product('P1');
      final raw = {
        'id': 'line',
        'item_code': 'P1',
        'revision': 2,
        'status': 'reserved',
        'qty': 0,
        'expected_qty': 10,
        'allocations': <dynamic>[],
      };
      final w = OfflineWorkspace('shared-test', {
        'lease': {'picker_name': 'Tester'},
        'lines': [raw],
        'base': {'P1': raw},
        'budgets': {
          'P1': {
            'qty': 10,
            'allocations': [
              {'batch_no': 'POSITIVE', 'qty': 10},
            ],
          },
        },
        'dirty': <String, dynamic>{},
      });
      final saved = await w.act('confirm_pick', p, 3, p.barcode, false);
      expect(saved.line!.qty, 3);
      expect(saved.line!.allocations.single.batchNo, 'POSITIVE');
      expect((w.data['dirty'] as Map)['P1']['revision'], 2);
      final restarted = (await OfflineWorkspace.load('shared-test'))!;
      expect(restarted.lines['P1']!.qty, 3);
      expect(restarted.budget('P1').qty, 10);
      await expectLater(
        restarted.act('amend_pick', p, 11, p.barcode, false),
        throwsStateError,
      );
      expect(restarted.lines['P1']!.qty, 3);
      await restarted.act('not_found', p, null, null, false);
      expect(restarted.lines['P1']!.notFound, true);
      expect(restarted.lines['P1']!.qty, 0);
    },
  );

  test(
    'a saved zero outcome can receive a larger plan without losing an unsynced edit',
    () async {
      final p = product('P1');
      final raw = {
        'id': 'line',
        'item_code': 'P1',
        'revision': 2,
        'status': 'reconciled',
        'qty': 0,
        'expected_qty': 10,
        'not_found': true,
        'barcode_unreadable': false,
        'allocations': <dynamic>[],
      };
      final w = OfflineWorkspace('refresh-shared', {
        'lease': {'picker_name': 'Tester'},
        'lines': [raw],
        'base': {'P1': raw},
        'budgets': {
          'P1': {'qty': 0, 'allocations': <dynamic>[]},
        },
        'dirty': <String, dynamic>{},
      });
      Future<Map<String, dynamic>> read() async => {
        'lines': [raw],
        'budgets': {
          'P1': {
            'qty': 10,
            'allocations': [
              {'batch_no': 'POSITIVE', 'qty': 10},
            ],
          },
        },
      };
      await w.refreshBudgets(read);
      expect(w.budget('P1').qty, 10);
      expect(w.lines['P1']!.notFound, true);
      await w.act('confirm_pick', p, 3, p.barcode, false);
      await w.refreshBudgets(read);
      expect(w.lines['P1']!.qty, 3);
      expect((w.data['dirty'] as Map)['P1']['revision'], 2);
      expect((w.data['dirty'] as Map)['P1']['qty'], 3);
    },
  );
}
