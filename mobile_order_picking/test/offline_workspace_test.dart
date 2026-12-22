import 'package:flutter_test/flutter_test.dart';
import 'dart:async';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/data/offline_workspace.dart';
import 'pick_completion_test.dart' show product;

class DelayedWorkspace extends OfflineWorkspace {
  DelayedWorkspace(super.key, super.data);
  Completer<void>? saving;
  @override
  Future<void> persist(Map<String, dynamic> next) async {
    if (saving != null) await saving!.future;
    await super.persist(next);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'batch notes survive restart, keep Qty, freeze exact upload and clear without Qty change',
    () async {
      SharedPreferences.setMockInitialValues({});
      final row = {
        'id': 'L',
        'item_code': 'P1',
        'revision': 1,
        'status': 'reserved',
        'qty': 10,
        'expected_qty': 10,
        'allocations': [
          {'batch_no': '00001', 'qty': 5},
          {'batch_no': 'B2', 'qty': 5},
        ],
      };
      final workspace = OfflineWorkspace('batch-notes', {});
      await workspace.persist({
        'lines': [row],
        'base': {'P1': row},
        'dirty': {},
      });
      final result = await workspace.act(
        'confirm_pick',
        product('P1'),
        7,
        product('P1').barcode,
        false,
        missingBatches: const [BatchAllocation(batchNo: '00001', qty: 5)],
      );
      expect(result.line!.qty, 7);
      expect(result.line!.allocations.map((b) => b.qty), [5, 2]);
      final restored = (await OfflineWorkspace.load('batch-notes'))!;
      expect(restored.lines['P1']!.missingBatches.first.batchNo, '00001');
      final first = await restored.freeze();
      expect((first['rows'] as List).single['missing_batches'], [
        {'batch_no': '00001', 'qty': 5},
      ]);
      final restarted = (await OfflineWorkspace.load('batch-notes'))!;
      expect(await restarted.freeze(), first);
      await expectLater(
        restarted.act(
          'amend_pick',
          product('P1'),
          7,
          product('P1').barcode,
          false,
          missingBatches: const [],
        ),
        throwsStateError,
      );
      // Simulate a confirmed sync response, then change only the informational marker.
      await restarted.persist({...restarted.data, 'pending': null});
      await restarted.act(
        'amend_pick',
        product('P1'),
        7,
        product('P1').barcode,
        false,
        missingBatches: const [],
      );
      expect(restarted.lines['P1']!.qty, 7);
      expect(restarted.lines['P1']!.missingBatches, isEmpty);
      expect(
        (restarted.data['dirty'] as Map)['P1']['missing_batches'],
        isEmpty,
      );
      expect(BatchPick.fromJson(row).missingBatches, isEmpty);
    },
  );
  test(
    'exit cannot freeze an empty payload while a quantity save is in flight',
    () async {
      SharedPreferences.setMockInitialValues({});
      final row = {
        'id': 'L',
        'item_code': 'P1',
        'revision': 1,
        'status': 'reserved',
        'qty': 10,
        'expected_qty': 10,
        'allocations': [
          {'batch_no': 'B', 'qty': 10},
        ],
      };
      final w = DelayedWorkspace('race', {});
      await w.persist({
        'lines': [row],
        'base': {'P1': row},
        'dirty': {},
      });
      final gate = Completer<void>();
      w.saving = gate;
      final saving = w.act(
        'confirm_pick',
        product('P1'),
        5,
        product('P1').barcode,
        false,
      );
      await expectLater(w.freezeExit(), throwsStateError);
      gate.complete();
      await saving;
      w.saving = null;
      final exit = await w.freezeExit();
      expect(exit['keep'], true);
      expect(w.lines['P1']!.qty, 5);
    },
  );
  test(
    'five downloaded products complete with no network, survive restart and freeze identical sync request',
    () async {
      SharedPreferences.setMockInitialValues({});
      final rows = [
        for (var i = 1; i <= 5; i++)
          {
            'id': 'L$i',
            'item_code': 'P$i',
            'revision': 2,
            'status': 'reserved',
            'qty': 10,
            'expected_qty': 10,
            'allocations': [
              {'batch_no': '001', 'qty': 5},
              {'batch_no': '', 'qty': 5},
            ],
          },
      ];
      final w = OfflineWorkspace('test', {});
      await w.persist({
        'lines': rows,
        'base': {for (final r in rows) r['item_code']: r},
        'dirty': {},
      });
      for (var i = 1; i <= 5; i++) {
        final item = product('P$i');
        await w.act('scan_reserve', item, null, item.barcode, false);
        final result = await w.act(
          'confirm_pick',
          item,
          i + 4,
          item.barcode,
          false,
        );
        expect(result.line!.confirmed, true);
        expect(result.line!.qty, i + 4);
      }
      final resumed = (await OfflineWorkspace.load('test'))!;
      expect(resumed.lines.length, 5);
      expect(resumed.lines.values.every((l) => l.confirmed), true);
      expect(resumed.lines['P1']!.allocations.first.batchNo, '001');
      expect(resumed.lines['P5']!.allocations.last.batchNo, '');
      final request = await resumed.freeze();
      final restarted = (await OfflineWorkspace.load('test'))!;
      expect(await restarted.freeze(), request);
      await expectLater(
        restarted.act('amend_pick', product('P1'), 10, '6291109121862', false),
        throwsStateError,
      );
    },
  );
  test(
    'offline Qty respects its budget and reductions do not claim a physical return',
    () async {
      SharedPreferences.setMockInitialValues({});
      final item = product('P1');
      final row = {
        'id': 'L',
        'item_code': 'P1',
        'revision': 1,
        'status': 'reserved',
        'qty': 3,
        'expected_qty': 10,
        'allocations': [
          {'batch_no': '001', 'qty': 3},
        ],
      };
      final w = OfflineWorkspace('test', {});
      await w.persist({
        'lines': [row],
        'base': {'P1': row},
        'dirty': {},
      });
      await expectLater(
        w.act('scan_reserve', item, null, 'WRONG', false),
        throwsStateError,
      );
      await expectLater(
        w.act('confirm_pick', item, 4, item.barcode, false),
        throwsStateError,
      );
      await w.act('confirm_pick', item, 3, item.barcode, false);
      await w.act('amend_pick', item, 2, item.barcode, false);
      expect(w.lines['P1']!.qty, 2);
      expect(((w.data['dirty'] as Map)['P1'] as Map)['returned'], false);
    },
  );
}
