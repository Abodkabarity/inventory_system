import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_order_picking/data/offline_workspace.dart';
import 'pick_completion_test.dart' show product;

Map<String, dynamic> row(List<num> amounts) => {
  'id': 'L',
  'item_code': 'P1',
  'revision': 1,
  'status': 'reserved',
  'qty': amounts.fold<num>(0, (a, b) => a + b),
  'expected_qty': 10,
  'allocations': [
    for (var i = 0; i < amounts.length; i++)
      {'batch_no': 'B$i', 'qty': amounts[i]},
  ],
};
Future<OfflineWorkspace> setup(List<num> amounts) async {
  SharedPreferences.setMockInitialValues({});
  final r = row(amounts);
  final w = OfflineWorkspace('whole', {});
  await w.persist({
    'lines': [r],
    'base': {'P1': r},
    'dirty': {},
  });
  return w;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('4.5 supplies 4 whole boxes and leaves source unchanged', () async {
    final w = await setup([0.5, 4.5]);
    final item = product('P1');
    await w.act('confirm_pick', item, 4, item.barcode, false);
    expect(w.lines['P1']!.allocations.single.batchNo, 'B1');
    expect(w.lines['P1']!.allocations.single.qty, 4);
    expect(w.budget('P1').allocations.last.qty, 4.5);
  });
  test(
    'split whole takes, reject decimal entry and cross-batch fraction pooling',
    () async {
      final w = await setup([1.6, 1.6]);
      final item = product('P1');
      await w.act('confirm_pick', item, 2, item.barcode, false);
      expect(w.lines['P1']!.allocations.map((b) => b.qty), [1, 1]);
      final old = w.data;
      await expectLater(
        w.act('amend_pick', item, 1.5, item.barcode, false),
        throwsStateError,
      );
      expect(w.data, same(old));
      final tiny = await setup([0.6, 0.6]);
      final before = tiny.data;
      await expectLater(
        tiny.act('confirm_pick', item, 1, item.barcode, false),
        throwsStateError,
      );
      expect(tiny.data, same(before));
      expect(tiny.data['dirty'], isEmpty);
    },
  );
  test(
    'policy upgrade retains dirty quantities and exact frozen intent',
    () async {
      final w = await setup([0.5, 2.5]);
      final item = product('P1');
      await w.act('confirm_pick', item, 2, item.barcode, false);
      final dirty = w.data['dirty'];
      final local = w.lines['P1']!.qty;
      final r = row([3]);
      final fresh = {
        'batch_unit': 'whole_box_v1',
        'lines': [r],
        'budgets': {
          'P1': {
            'qty': 3,
            'allocations': [
              {'batch_no': 'NEW', 'qty': 3},
            ],
          },
        },
      };
      await w.refreshBudgets(() async => fresh);
      expect(w.budget('P1').allocations.single.batchNo, 'NEW');
      expect(w.data['dirty'], dirty);
      expect(w.lines['P1']!.qty, local);
      final frozen = await w.freeze();
      var called = false;
      await w.refreshBudgets(() async {
        called = true;
        return fresh;
      });
      expect(called, false);
      expect(await w.freeze(), frozen);
    },
  );
}
