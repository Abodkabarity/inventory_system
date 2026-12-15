import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/pick_list_page.dart';
import 'pick_completion_test.dart' show PreviewBloc;

MobileOrderItem item(String code, PickCategory category) => MobileOrderItem(
  movementId: code,
  branch: 'TEST',
  movementDate: DateTime(2026, 12, 15),
  itemCode: code,
  itemName: 'Product $code',
  barcode: '123$code',
  validBarcodes: const [],
  supplier: 'Supplier',
  category: '',
  classification: category.label,
  expectedQty: 3,
  sourceId: '',
);

BatchPick pick(
  String code, {
  bool unreadable = false,
  bool missing = false,
  String status = 'confirmed',
}) => BatchPick(
  id: code,
  itemCode: code,
  revision: 1,
  status: status,
  qty: missing ? 0 : 2,
  expectedQty: 3,
  scannedBarcode: '',
  barcodeUnreadable: unreadable,
  notFound: missing,
  allocations: const [],
);

MobileOrderState scenario(PickCategory category) =>
    MobileOrderState.initial().copyWith(
      status: MobileOrderStatus.picking,
      selectedBranch: 'TEST',
      pickerName: 'Tester',
      selectedCategory: category,
      items: [
        for (final code in [
          'PENDING',
          'UNREAD',
          'SAVED',
          'MISSING',
          'UPLOADED',
          'RELEASED',
        ])
          item(code, category),
        item(
          'OTHER',
          category == PickCategory.general
              ? PickCategory.medicine
              : PickCategory.general,
        ),
      ],
      batchPicks: {
        'UNREAD': pick('UNREAD', unreadable: true),
        'SAVED': pick('SAVED', unreadable: true, status: 'submitted'),
        'MISSING': pick('MISSING', missing: true),
        'UPLOADED': pick('UPLOADED', missing: true, status: 'reconciled'),
        'RELEASED': pick('RELEASED', unreadable: true, status: 'released'),
        'OTHER': pick('OTHER', missing: true),
      },
    );

Future<void> choose(WidgetTester t, String filter) async {
  await t.tap(find.byKey(const ValueKey('preparation-product-filter')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(ValueKey('preparation-filter-$filter')));
  await t.pumpAndSettle();
}

Future<PreviewBloc> open(
  WidgetTester t,
  PickCategory category, {
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final bloc = PreviewBloc(scenario(category));
  addTearDown(bloc.close);
  await t.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: BlocProvider<MobileOrderBloc>.value(
        value: bloc,
        child: const PickListPage(),
      ),
    ),
  );
  await t.pumpAndSettle();
  return bloc;
}

void main() {
  for (final category in PickCategory.values) {
    testWidgets(
      '${category.label}: issues filter locally across saved/uploaded results and combine with search',
      (t) async {
        final bloc = await open(t, category);
        final original = bloc.state;
        await choose(t, 'unreadable');
        expect(find.byKey(const ValueKey('pick_UNREAD')), findsOneWidget);
        expect(find.byKey(const ValueKey('pick_SAVED')), findsOneWidget);
        expect(find.byKey(const ValueKey('pick_PENDING')), findsNothing);
        expect(find.byKey(const ValueKey('pick_RELEASED')), findsNothing);
        expect(find.byKey(const ValueKey('pick_OTHER')), findsNothing);
        await t.enterText(find.byType(TextField), 'SAVED');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('pick_SAVED')), findsOneWidget);
        expect(find.byKey(const ValueKey('pick_UNREAD')), findsNothing);
        await choose(t, 'notFound');
        expect(find.text('No products match.'), findsOneWidget);
        expect(
          t.widget<TextField>(find.byType(TextField)).controller!.text,
          'SAVED',
        );
        await t.enterText(find.byType(TextField), '');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('pick_MISSING')), findsOneWidget);
        expect(find.byKey(const ValueKey('pick_UPLOADED')), findsOneWidget);
        expect(
          bloc.state,
          same(original),
        ); // No network/write/event to alter business state.
        await choose(t, 'all');
        expect(find.byKey(const ValueKey('pick_PENDING')), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'small phone and enlarged text: filter opens and empty result can reset both controls',
    (t) async {
      await open(
        t,
        PickCategory.medicine,
        size: const Size(320, 640),
        scale: 1.6,
      );
      await choose(t, 'notFound');
      await t.enterText(find.byType(TextField), 'NO MATCH');
      await t.pumpAndSettle();
      expect(find.text('No products match.'), findsOneWidget);
      await t.tap(find.text('Show all products'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text('All'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
