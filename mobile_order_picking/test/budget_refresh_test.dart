import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/data/offline_workspace.dart';
import 'pick_completion_test.dart' show product;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<OfflineWorkspace> workspace(num qty) async {
    final row = {
      'id': 'L',
      'item_code': 'P1',
      'revision': 2,
      'status': 'reserved',
      'qty': qty,
      'expected_qty': 10,
      'allocations': qty > 0
          ? [
              {'batch_no': 'B', 'qty': qty},
            ]
          : [],
    };
    final w = OfflineWorkspace('refresh-test', {});
    await w.persist({
      'lease': {'picker_name': 'Picker'},
      'lines': [row],
      'base': {'P1': row},
      'dirty': {},
      'budgets': {
        'P1': {'qty': qty, 'allocations': row['allocations']},
      },
    });
    return w;
  }

  Map<String, dynamic> response(num qty, {String batch = 'B'}) => {
    'lines': [
      {
        'id': 'L',
        'item_code': 'P1',
        'revision': 2,
        'status': 'reserved',
        'qty': qty,
        'expected_qty': 10,
        'allocations': [
          {'batch_no': batch, 'qty': qty},
        ],
      },
    ],
    'budgets': {
      'P1': {
        'qty': qty,
        'allocations': [
          {'batch_no': batch, 'qty': qty},
        ],
      },
    },
  };

  test(
    'zero reservation refreshes to corrected server capacity and survives restart',
    () async {
      final w = await workspace(0);
      await w.refreshBudgets(() async => response(10));
      expect(w.lines['P1']!.qty, 10);
      expect(w.budget('P1').qty, 10);
      expect(w.lines['P1']!.revision, 2);
      expect((await OfflineWorkspace.load(w.key))!.budget('P1').qty, 10);
      await w.act(
        'confirm_pick',
        product('P1'),
        3,
        product('P1').barcode,
        false,
      );
      expect(w.lines['P1']!.qty, 3);
    },
  );
  test(
    'capacity growth preserves already saved local count and exact dirty revision',
    () async {
      final w = await workspace(5);
      await w.act(
        'confirm_pick',
        product('P1'),
        3,
        product('P1').barcode,
        false,
      );
      final dirty = Map.from(w.data['dirty'] as Map);
      await w.refreshBudgets(() async => response(10));
      expect(w.lines['P1']!.qty, 3);
      expect(w.budget('P1').qty, 10);
      expect(w.data['dirty'], dirty);
      final frozen = await w.freeze();
      int calls = 0;
      await w.refreshBudgets(() async {
        calls++;
        return response(10);
      });
      expect(calls, 0);
      expect(await w.freeze(), frozen);
    },
  );
  test(
    'cannot shrink or switch downloaded batches while offline work is held',
    () async {
      final w = await workspace(5);
      await w.refreshBudgets(() async => response(2));
      expect(w.budget('P1').qty, 5);
      await w.refreshBudgets(() async => response(10, batch: 'OTHER'));
      expect(w.budget('P1').qty, 5);
      expect(w.budget('P1').allocations.single.batchNo, 'B');
    },
  );
  test(
    'quantity writes and exit cannot race an in-flight budget refresh',
    () async {
      final w = await workspace(0);
      final gate = Completer<Map<String, dynamic>>();
      final refreshing = w.refreshBudgets(() => gate.future);
      await expectLater(
        w.act('not_found', product('P1'), null, null, false),
        throwsStateError,
      );
      await expectLater(w.freezeExit(), throwsStateError);
      gate.complete(response(10));
      await refreshing;
      expect(w.budget('P1').qty, 10);
      await w.act(
        'confirm_pick',
        product('P1'),
        1,
        product('P1').barcode,
        false,
      );
      expect(w.lines['P1']!.qty, 1);
    },
  );
}
