import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/mobile_order_repository.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/pick_list_page.dart';
import 'package:mobile_order_picking/presentation/widgets/picking_outcome_style.dart';

MobileOrderItem product(String code) => MobileOrderItem(
  movementId: code,
  branch: 'TEST',
  movementDate: DateTime(2026, 11, 26),
  itemCode: code,
  itemName: 'PANADOL ULTRA SOFTGEL CAPSULES 20 S ($code)',
  barcode: '6291109121862',
  validBarcodes: const [],
  supplier: 'AHMED KHALIL AL BAKER TRADING',
  category: '',
  classification: 'Medicine',
  expectedQty: 10,
  sourceId: '',
);
BatchPick completion(
  String code, {
  num qty = 10,
  bool missing = false,
  String status = 'confirmed',
  int? hour,
}) => BatchPick(
  id: code,
  itemCode: code,
  revision: 2,
  status: status,
  qty: qty,
  expectedQty: 10,
  notFound: missing,
  handledAt: hour == null ? null : DateTime.utc(2026, 11, 26, hour),
  scannedBarcode: '',
  allocations: const [],
);
MobileOrderState scenario() => MobileOrderState.initial().copyWith(
  status: MobileOrderStatus.picking,
  selectedBranch: 'TEST',
  pickerName: 'Picker',
  selectedCategory: PickCategory.medicine,
  items: [
    'FULL',
    'UNTOUCHED',
    'SHORT',
    'MISSING',
    'RESERVED',
  ].map(product).toList(),
  batchPicks: {
    'FULL': completion('FULL', hour: 12),
    'SHORT': completion('SHORT', qty: 4, hour: 11),
    'MISSING': completion('MISSING', qty: 0, missing: true, hour: 13),
    'RESERVED': completion('RESERVED', status: 'reserved'),
  },
);

class PreviewRepository implements MobileOrderRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PreviewBloc extends MobileOrderBloc {
  PreviewBloc(MobileOrderState initial)
    : super(PreviewRepository(), currentWorkDate: () => initial.date) {
    emit(initial);
  }
}

void main() {
  test(
    'unfinished items retain order; full, short and not-found move to end by completion time',
    () {
      final state = scenario();
      expect(state.visibleItems.map((e) => e.itemCode), [
        'UNTOUCHED',
        'RESERVED',
        'SHORT',
        'FULL',
        'MISSING',
      ]);
      final next = state.copyWith(
        batchPicks: {
          ...state.batchPicks,
          'UNTOUCHED': completion('UNTOUCHED', hour: 14),
        },
      );
      expect(next.visibleItems.map((e) => e.itemCode), [
        'RESERVED',
        'SHORT',
        'FULL',
        'MISSING',
        'UNTOUCHED',
      ]);
      final reopened = next.copyWith(
        batchPicks: {
          ...next.batchPicks,
          'FULL': completion('FULL', status: 'released', qty: 0),
        },
      );
      expect(reopened.visibleItems.first.itemCode, 'FULL');
      expect(
        state.items.first.itemCode,
        'FULL',
      ); // Authoritative/source order is untouched.
    },
  );
  test('outcomes survive deserialization and upload without reordering', () {
    final missing = BatchPick.fromJson({
      'id': 'm',
      'item_code': 'm',
      'revision': 3,
      'status': 'reconciled',
      'qty': 0,
      'expected_qty': 10,
      'not_found': true,
      'handled_at': '2026-11-26T12:00:00Z',
      'allocations': [],
    });
    expect(missing.outcome, PickOutcome.notFound);
    expect(missing.uploaded, isTrue);
    expect(missing.handledAt, DateTime.utc(2026, 11, 26, 12));
    expect(completion('a').outcome, PickOutcome.full);
    expect(completion('a', qty: 5).outcome, PickOutcome.short);
    expect(
      completion('a', qty: 10, status: 'reserved').outcome,
      PickOutcome.pending,
    );
  });
  testWidgets(
    'visible list uses green, orange, red and pending cards in work order',
    (tester) async {
      tester.view.physicalSize = const Size(960, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bloc = PreviewBloc(scenario());
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const RepaintBoundary(
              key: ValueKey('completion-screen'),
              child: PickListPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final positions = {
        for (final code in [
          'UNTOUCHED',
          'RESERVED',
          'SHORT',
          'FULL',
          'MISSING',
        ])
          code: tester.getTopLeft(find.byKey(ValueKey('pick_$code'))).dy,
      };
      expect(positions['UNTOUCHED']!, lessThan(positions['RESERVED']!));
      expect(positions['RESERVED']!, lessThan(positions['SHORT']!));
      expect(positions['SHORT']!, lessThan(positions['FULL']!));
      expect(positions['FULL']!, lessThan(positions['MISSING']!));
      for (final entry in {
        'FULL': PickOutcome.full,
        'SHORT': PickOutcome.short,
        'MISSING': PickOutcome.notFound,
      }.entries) {
        final ink = tester.widget<Ink>(
          find
              .descendant(
                of: find.byKey(ValueKey('pick_${entry.key}')),
                matching: find.byType(Ink),
              )
              .first,
        );
        expect(
          (ink.decoration as BoxDecoration).color,
          PickingOutcomeStyle.forOutcome(entry.value).background,
        );
      }
      expect(find.text('Full Qty · 10 / 10'), findsOneWidget);
      expect(find.text('Short Qty · 4 / 10'), findsOneWidget);
      expect(find.text('Not found · 0 / 10'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('completion-screen')),
        matchesGoldenFile('goldens/pick_completion_statuses.png'),
      );
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('completion-screen')),
        matchesGoldenFile('goldens/pick_compact_mobile.png'),
      );
      await tester.pumpWidget(const SizedBox());
      addTearDown(bloc.close);
    },
  );
}
