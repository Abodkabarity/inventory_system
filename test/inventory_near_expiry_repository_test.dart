import 'dart:async';
import 'package:daily_order/data/repositories/inventory_near_expiry_repository.dart';
import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:daily_order/domain/entities/inventory_near_expiry.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> receivedEntry(
  String id, {
  String code = 'P1',
  String unit = 'BOX',
  num quantity = 1,
  String expiry = '2027-02-01',
  String batch = '',
  String project = 'one',
}) => {
  'id': id,
  'session_id': project,
  'project_name': project,
  'item_code': code,
  'item_name': code == 'P1' ? 'Panadol Cold & Flu All In One' : 'Eye Drops',
  'unit_type': unit,
  'quantity': quantity,
  'expiry_date': expiry,
  'batch_number': batch,
  'duplicate_key': '$code-$unit-$expiry',
};

class InventoryExpiryFakeReader implements InventoryExpiryReader {
  List<Map<String, dynamic>> roster = [
    {'branch_name': 'SAMA', 'is_active': true},
    {'branch_name': 'Asharej Branch', 'is_active': true},
    {'branch_name': 'Empty Branch', 'is_active': true},
    {'branch_name': 'Inactive Branch', 'is_active': false},
  ];
  final entries = <String, List<Map<String, dynamic>>>{
    'SAMA': [
      receivedEntry('1'),
      receivedEntry('2', unit: 'STRIP', quantity: 2),
      receivedEntry('3', code: 'P2', quantity: 4),
    ],
    'Asharej Branch': [receivedEntry('draft-secret', quantity: 999)],
  };
  final confirmations = <String, String>{'SAMA': '2026-12-04T08:15:00Z'};
  final calls = <(String, DateTime, int, int)>[];
  bool denied = false,
      failPending = false,
      changed = false,
      duplicate = false,
      emptyPage = false;
  int accessChecks = 0, productLoads = 0, concurrent = 0, maxConcurrent = 0;
  int? cap;
  Completer<void>? gate;
  List<BranchExpiryProduct> catalog = [
    BranchExpiryProduct({
      'item_code': 'P1',
      'unit': 'BOX',
      'subunit': 'STRIP',
      'subunit_count': 3,
    }),
    BranchExpiryProduct({'item_code': 'P2', 'unit': 'BOX'}),
  ];
  @override
  Future<void> checkInventoryAccess() async {
    accessChecks++;
    if (denied) throw StateError('An active Inventory account is required.');
  }

  @override
  Future<List<Map<String, dynamic>>> branches() async => roster;
  @override
  Future<List<BranchExpiryProduct>> products(Set<String> codes) async {
    productLoads++;
    expect(codes, isNot(contains('draft-secret')));
    return catalog.where((p) => codes.contains(p.code)).toList();
  }

  @override
  Future<Map<String, dynamic>> page(
    String branch,
    DateTime month,
    int offset,
    int limit,
  ) async {
    concurrent++;
    if (concurrent > maxConcurrent) maxConcurrent = concurrent;
    try {
      calls.add((branch, month, offset, limit));
      if (gate != null) await gate!.future;
      await Future<void>.delayed(Duration.zero);
      if (failPending && branch == 'Asharej Branch') {
        throw StateError('Read failed for a branch.');
      }
      final all = entries[branch] ?? [];
      final rows = all
          .skip(offset)
          .take(cap == null || cap! > limit ? limit : cap!)
          .toList();
      return {
        'month': '${month.year}-${month.month.toString().padLeft(2, '0')}-01',
        'revision': changed && offset > 0 ? 2 : 1,
        'total': all.length,
        'confirmed_at': confirmations[branch],
        'projects': all.isEmpty
            ? []
            : [
                {'id': 'one', 'name': 'one'},
              ],
        'rows': offset > 0 && emptyPage
            ? []
            : offset > 0 && duplicate
            ? [all.first]
            : rows,
      };
    } finally {
      concurrent--;
    }
  }
}

void main() {
  final month = DateTime(2026, 12);
  test(
    'unresolved project duplicates stay separate; explicit saved merge produces one row',
    () async {
      final reader = InventoryExpiryFakeReader();
      reader.entries['SAMA'] = [
        receivedEntry('a', quantity: 3, project: 'Front shelves'),
        receivedEntry('b', quantity: 1, project: 'Back store'),
        receivedEntry('c', unit: 'STRIP', quantity: 1, project: 'Back store'),
      ];
      final repository = InventoryNearExpiryRepository(reader);
      var report = await repository.load(month);
      expect(report.rows.length, 2);
      expect(
        report.rows.singleWhere((r) => r.projects == 'Front shelves').quantity,
        3,
      );
      expect(
        report.rows.singleWhere((r) => r.projects == 'Back store').quantity,
        closeTo(1 + 1 / 3, .000001),
      );
      expect(report.rows.every((r) => r.unit == 'BOX'), isTrue);
      expect(reader.entries['SAMA']!.length, 3);
      // This is the persisted result after the branch explicitly merges, not a
      // report-side merge. Deleted source rows no longer appear in guarded loads.
      reader.entries['SAMA'] = [
        receivedEntry('a', quantity: 4 + 1 / 3, project: 'Front shelves'),
      ];
      report = await repository.load(month);
      expect(report.rows.length, 1);
      expect(report.rows.single.quantity, closeTo(4 + 1 / 3, .000001));
    },
  );
  test(
    'same-unit duplicates inside the same project remain separate, even with subunits',
    () async {
      final reader = InventoryExpiryFakeReader();
      reader.entries['SAMA'] = [
        receivedEntry('a', quantity: 3),
        receivedEntry('b', quantity: 3),
        receivedEntry('c', unit: 'STRIP', quantity: 1),
      ];
      final report = await InventoryNearExpiryRepository(reader).load(month);
      expect(report.rows.length, 3);
      expect(report.rows.map((r) => r.first.id), containsAll(['a', 'b', 'c']));
      expect(report.rows.map((r) => r.quantity), containsAll([3, 3, 1 / 3]));
      expect(report.rows.every((r) => r.unit == 'BOX'), isTrue);
    },
  );
  test('default month uses Dubai even across UTC month boundary', () {
    expect(nearExpiryUaeMonth(DateTime.utc(2026, 11, 30, 20, 5)), month);
    expect(
      nearExpiryUaeMonth(DateTime.utc(2026, 12, 31, 20)),
      DateTime(2027, 1),
    );
  });
  test(
    'only confirmed branch products arrive; statuses derive from confirmation',
    () async {
      final reader = InventoryExpiryFakeReader();
      final result = await InventoryNearExpiryRepository(reader).load(month);
      expect(result.branches.length, 3);
      expect(result.count(NearExpiryBranchStatus.confirmed), 1);
      expect(result.count(NearExpiryBranchStatus.inProgress), 1);
      expect(result.count(NearExpiryBranchStatus.notStarted), 1);
      expect(result.rows.every((r) => r.branch == 'SAMA'), true);
      expect(result.rows.length, 2);
      final panadol = result.rows.singleWhere((r) => r.first.itemCode == 'P1');
      expect(panadol.quantity, closeTo(1 + 2 / 3, .000001));
      expect(panadol.unit, 'BOX');
      expect(panadol.summary.entries.length, 2);
      expect(
        reader.calls.where((c) => c.$1 == 'Asharej Branch').map((c) => c.$4),
        [1],
      );
      expect(reader.maxConcurrent, lessThanOrEqualTo(2));
      expect(reader.accessChecks, 2);
    },
  );
  test(
    'same product different expiry or batch stays separate; strip-only converts',
    () async {
      final reader = InventoryExpiryFakeReader();
      reader.entries['SAMA'] = [
        receivedEntry('1', unit: 'STRIP', quantity: 1, batch: 'A'),
        receivedEntry('2', unit: 'STRIP', quantity: 2, batch: 'B'),
        receivedEntry(
          '3',
          unit: 'STRIP',
          quantity: 3,
          batch: 'A',
          expiry: '2027-03-01',
        ),
      ];
      final result = await InventoryNearExpiryRepository(reader).load(month);
      expect(result.rows.length, 3);
      expect(
        result.rows.map((r) => r.quantity),
        containsAll([1 / 3, 2 / 3, 1]),
      );
    },
  );
  test(
    'capped API pages are completed using actual returned counts and shared batch',
    () async {
      final reader = InventoryExpiryFakeReader()..cap = 1;
      final result = await InventoryNearExpiryRepository(reader).load(month);
      expect(result.rows.length, 2);
      expect(
        reader.calls.where((c) => c.$1 == 'SAMA').map((c) => (c.$3, c.$4)),
        [(0, 1), (1, 4000), (2, 4000)],
      );
    },
  );
  for (final fault in ['changed', 'duplicate', 'empty', 'pending failure']) {
    test(
      '$fault never returns partial products or marks an unread branch not started',
      () async {
        final reader = InventoryExpiryFakeReader()
          ..changed = fault == 'changed'
          ..duplicate = fault == 'duplicate'
          ..emptyPage = fault == 'empty'
          ..failPending = fault == 'pending failure';
        await expectLater(
          InventoryNearExpiryRepository(reader).load(month),
          throwsStateError,
        );
        expect(reader.productLoads, 0);
      },
    );
  }
  test(
    'missing catalogue mapping stays visible with no invented BOX conversion',
    () async {
      final reader = InventoryExpiryFakeReader()..catalog = [];
      final result = await InventoryNearExpiryRepository(reader).load(month);
      expect(result.rows.length, 2);
      expect(result.conversionIssues, 1);
      expect(
        result.rows.singleWhere((r) => r.first.itemCode == 'P1').quantity,
        null,
      );
      expect(
        result.rows.singleWhere((r) => r.first.itemCode == 'P2').quantity,
        4,
      );
    },
  );
  test('inactive branch with confirmed history remains available', () async {
    final reader = InventoryExpiryFakeReader();
    reader.confirmations['Inactive Branch'] = '2026-10-31T10:00:00Z';
    reader.entries['Inactive Branch'] = [receivedEntry('old')];
    final result = await InventoryNearExpiryRepository(
      reader,
    ).load(DateTime(2026, 10));
    expect(result.branches.length, 4);
    expect(result.count(NearExpiryBranchStatus.confirmed), 2);
    expect(result.rows.any((r) => r.branch == 'Inactive Branch'), true);
  });
  test(
    'incompatible main unit cannot relabel saved BOX quantity or emit nonfinite totals',
    () async {
      final reader = InventoryExpiryFakeReader();
      reader.entries['SAMA'] = [receivedEntry('1', code: 'P2')];
      reader.catalog = [
        BranchExpiryProduct({
          'item_code': 'P2',
          'unit': 'PACK',
          'subunit': 'STRIP',
          'subunit_count': 3,
        }),
      ];
      var report = await InventoryNearExpiryRepository(reader).load(month);
      expect(report.rows.single.quantity, null);
      reader.entries['SAMA'] = [
        receivedEntry('1', code: 'P2', unit: 'STRIP', quantity: 1e9),
      ];
      reader.catalog = [
        BranchExpiryProduct({
          'item_code': 'P2',
          'unit': 'BOX',
          'subunit': 'STRIP',
          'subunit_count': 1e-308,
        }),
      ];
      report = await InventoryNearExpiryRepository(reader).load(month);
      expect(report.rows.single.quantity, null);
    },
  );
  test('access denied stops before any branch or product read', () async {
    final reader = InventoryExpiryFakeReader()..denied = true;
    await expectLater(
      InventoryNearExpiryRepository(reader).load(month),
      throwsStateError,
    );
    expect(reader.calls, isEmpty);
    expect(reader.productLoads, 0);
  });
  test('stale month read stops scheduling further branches', () async {
    final reader = InventoryExpiryFakeReader()..gate = Completer<void>();
    var current = true;
    final load = InventoryNearExpiryRepository(
      reader,
    ).load(month, isCurrent: () => current);
    final expectation = expectLater(load, throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    current = false;
    reader.gate!.complete();
    await expectation;
    expect(reader.calls.length, lessThanOrEqualTo(2));
    expect(reader.productLoads, 0);
  });
  test(
    'rapid month changes share the same two-read concurrency limit',
    () async {
      final reader = InventoryExpiryFakeReader()..gate = Completer<void>();
      final repository = InventoryNearExpiryRepository(reader);
      var current = true;
      final old = repository.load(month, isCurrent: () => current);
      final oldExpectation = expectLater(old, throwsStateError);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      current = false;
      final newest = repository.load(DateTime(2026, 10));
      reader.gate!.complete();
      await oldExpectation;
      expect((await newest).month, DateTime(2026, 10));
      expect(reader.maxConcurrent, lessThanOrEqualTo(2));
    },
  );
}
