@TestOn('browser')
library;

import 'dart:async';

import 'package:daily_order/data/models/daily_order_row_model.dart';
import 'package:daily_order/domain/entities/daily_order_row.dart';
import 'package:daily_order/domain/entities/order_submission_snapshot.dart';
import 'package:daily_order/domain/repositories/orders_repository.dart';
import 'package:daily_order/domain/usecases/fetch_orders_all.dart';
import 'package:daily_order/presentation/orders/bloc/order_bloc/orders_bloc.dart';
import 'package:daily_order/presentation/orders/bloc/order_bloc/orders_event.dart';
import 'package:daily_order/presentation/orders/bloc/order_bloc/orders_state.dart';
import 'package:daily_order/presentation/orders/pages/branch_orders_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';

OrderSubmissionSnapshot review({List<SavedOrderDraft>? drafts}) =>
    OrderSubmissionSnapshot(
      runDate: '2026-12-11',
      branch: 'Synthetic Branch',
      status: 'draft',
      reviewToken: 'review-token',
      drafts:
          drafts ??
          [
            const SavedOrderDraft(
              id: '1',
              itemCode: 'LOST',
              itemName: 'Saved zero product',
              oldQty: 1,
              newQty: 0,
              reason: 'No need',
              applyMaxAdj: true,
            ),
          ],
    );
DailyOrderRow row(String qty) => DailyOrderRowModel.fromMap({
  'branch': 'Synthetic Branch',
  'item_code': 'LOST',
  'item_name': 'Saved zero product',
  'final_reorder_qty_store_stock_gt_0': qty,
});

class _Repo implements OrdersRepository {
  OrderSubmissionSnapshot saved = review();
  OrderSubmissionSnapshot? submitted;
  bool failSubmit = false, failReset = false, failReload = false;
  int calls = 0, resets = 0;
  Completer<void>? gate;
  String? closure;
  int closureReads = 0;

  @override
  Future<String?> fetchAdditionalClosure() async {
    closureReads++;
    return closure;
  }

  @override
  Future<OrderSubmissionSnapshot> prepareOrderSubmission({
    required String runDate,
    required String branchName,
  }) async => saved;
  @override
  Future<void> submitSavedOrderDrafts(OrderSubmissionSnapshot snapshot) async {
    calls++;
    if (gate != null) await gate!.future;
    if (failSubmit) throw StateError('Server rejected changed review');
    submitted = snapshot;
  }

  @override
  Future<OrderSubmissionSnapshot> resetSavedOrderDrafts(
    OrderSubmissionSnapshot snapshot,
    List<String> itemCodes,
  ) async {
    if (failReset) throw StateError('Offline reset');
    resets++;
    return saved = review(
      drafts: snapshot.drafts
          .where((d) => !itemCodes.contains(d.itemCode))
          .toList(),
    );
  }

  @override
  Future<List<DailyOrderRow>> fetchOrdersAll({
    required String runDate,
    required String branchName,
    int batchSize = 4000,
    void Function(int loaded)? onProgress,
  }) async {
    if (failReload) throw StateError('Read offline');
    return [row('')];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

OrdersBloc _makeBloc(
  _Repo repo, {
  Map<String, AdditionalRequestEdit> drafts = const {},
}) => OrdersBloc(
  initialState:
      OrdersState.initial(
        runDate: '2026-12-11',
        branchName: 'Synthetic Branch',
      ).copyWith(
        rows: [row('1')],
        viewRows: [row('1')],
        finalEdits: const {},
        additionalEdits: drafts,
        status: OrdersStatus.ready,
      ),
  fetchOrdersAll: FetchOrdersAll(repo),
  repo: repo,
);

void main() {
  testWidgets(
    'closed branch sees the custom message instead of the Add panel',
    (tester) async {
      final repo = _Repo()..closure = 'Store Closed Today';
      final bloc = _makeBloc(repo);
      addTearDown(bloc.close);
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: bloc,
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => BranchOrdersActions.openAdditionalSidePanel(
                    context: context,
                    state: bloc.state,
                    row: row('1'),
                  ),
                  child: const Text('Add Additional'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Add Additional'));
      await tester.pumpAndSettle();
      expect(find.text('Additional Orders closed'), findsOneWidget);
      expect(find.text('Store Closed Today'), findsOneWidget);
      expect(repo.closureReads, 1);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Store Closed Today'), findsNothing);
    },
  );

  test(
    'send rechecks closure and keeps the draft when the branch is closed',
    () async {
      final repo = _Repo()..closure = 'Store closed for lunch';
      final bloc = _makeBloc(
        repo,
        drafts: const {
          'LOST': AdditionalRequestEdit(
            id: 'draft',
            itemCode: 'LOST',
            itemName: 'Saved product',
            requestQty: 1,
            reason: 'test',
            isUrgent: false,
          ),
        },
      );
      addTearDown(bloc.close);
      final failure = bloc.stream.firstWhere(
        (s) => s.status == OrdersStatus.failure,
      );
      bloc.add(const OrdersSendAdditionalRequestsPressed(zone: 'Zone'));
      final result = await failure;
      expect(result.error, 'Store closed for lunch');
      expect(result.additionalEdits.keys, ['LOST']);
      expect(repo.closureReads, 1);
    },
  );

  test(
    'Clear all cancels server drafts even when local map is empty',
    () async {
      final repo = _Repo();
      final bloc = _makeBloc(repo);
      addTearDown(bloc.close);
      bloc.add(const OrdersClearAllEdits());
      await Future<void>.delayed(Duration.zero);
      expect(repo.resets, 1);
      expect(repo.saved.drafts, isEmpty);
    },
  );
  test(
    'Submit applies authoritative saved zero even when screen edit map is empty',
    () async {
      final repo = _Repo();
      final bloc = _makeBloc(repo);
      addTearDown(bloc.close);
      expect(bloc.state.finalEdits, isEmpty);
      final done = bloc.stream.firstWhere(
        (s) => s.submissionStatus == 'submitted',
      );
      bloc.add(OrdersSubmitOrderPressed(zone: 'Zone', snapshot: repo.saved));
      final result = await done;
      expect(repo.submitted!.drafts.single.newQty, 0);
      expect(repo.calls, 1);
      expect(result.rows.single.finalReorderQtyStoreStockGt0, '');
      expect(result.finalEdits, isEmpty);
    },
  );
  test(
    'no Submitted success on server failure; no legacy save/status calls',
    () async {
      final repo = _Repo()..failSubmit = true;
      final bloc = _makeBloc(repo);
      addTearDown(bloc.close);
      final done = bloc.stream.firstWhere(
        (s) => s.status == OrdersStatus.failure,
      );
      bloc.add(OrdersSubmitOrderPressed(zone: 'Zone', snapshot: repo.saved));
      final result = await done;
      expect(result.submissionStatus, isNot('submitted'));
      expect(repo.submitted, isNull);
    },
  );
  test(
    'display reload failure preserves committed success and confirmed zero',
    () async {
      final repo = _Repo()..failReload = true;
      final bloc = _makeBloc(repo);
      addTearDown(bloc.close);
      final done = bloc.stream.firstWhere(
        (s) => s.submissionStatus == 'submitted',
      );
      bloc.add(OrdersSubmitOrderPressed(zone: 'Zone', snapshot: repo.saved));
      final result = await done;
      expect(result.status, OrdersStatus.ready);
      expect(result.finalEdits['LOST']!.newQty, 0);
      expect(result.progressMessage, contains('Submitted successfully'));
    },
  );
  test('double click sends only one in-flight submission', () async {
    final repo = _Repo()..gate = Completer<void>();
    final bloc = _makeBloc(repo);
    addTearDown(bloc.close);
    final done = bloc.stream.firstWhere(
      (s) => s.submissionStatus == 'submitted',
    );
    bloc.add(OrdersSubmitOrderPressed(zone: 'Zone', snapshot: repo.saved));
    bloc.add(OrdersSubmitOrderPressed(zone: 'Zone', snapshot: repo.saved));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(repo.calls, 1);
    repo.gate!.complete();
    await done;
  });
  test(
    'Reset is durable before state is cleared; failed reset preserves edit',
    () async {
      final repo = _Repo()..failReset = true;
      final bloc = _makeBloc(repo);
      addTearDown(bloc.close);
      final loaded = bloc.stream.firstWhere((s) => s.finalEdits.isNotEmpty);
      bloc.add(OrdersSavedDraftsLoaded(repo.saved));
      await loaded;
      final failed = bloc.stream.firstWhere((s) => s.error != null);
      bloc.add(const OrdersResetFinalEdit('LOST'));
      await failed;
      expect(bloc.state.finalEdits['LOST']!.newQty, 0);
      repo.failReset = false;
      final reset = bloc.stream.firstWhere((s) => s.finalEdits.isEmpty);
      bloc.add(const OrdersResetFinalEdit('LOST'));
      await reset;
      expect(repo.saved.drafts, isEmpty);
    },
  );
  for (final failure in [false, true]) {
    testWidgets(
      'real submit review loads missing server draft; reset failure=$failure',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repo = _Repo()..failReset = failure;
        final bloc = _makeBloc(repo);
        addTearDown(bloc.close);
        OrderSubmissionSnapshot? confirmed;
        await tester.pumpWidget(
          ScreenUtilInit(
            designSize: const Size(1400, 1000),
            builder: (_, _) => MaterialApp(
              home: BlocProvider.value(
                value: bloc,
                child: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () async {
                        confirmed =
                            await BranchOrdersActions.openSubmitReviewDialog(
                              context: context,
                              state: bloc.state,
                              zone: 'Zone',
                            );
                      },
                      child: const Text('Review saved changes'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Review saved changes'));
        await tester.pumpAndSettle();
        expect(find.text('Saved zero product'), findsOneWidget);
        expect(find.text('LOST'), findsOneWidget);
        expect(find.text('1 change(s) ready'), findsOneWidget);
        await tester.tap(find.text('Reset'));
        await tester.pumpAndSettle();
        if (failure) {
          expect(
            find.textContaining('The saved change was not reset.'),
            findsOneWidget,
          );
          expect(find.text('Saved zero product'), findsOneWidget);
          final button = tester.widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm Submit'),
          );
          expect(button.onPressed, isNull);
        } else {
          expect(repo.saved.drafts, isEmpty);
          await tester.tap(find.text('Confirm Submit'));
          await tester.pumpAndSettle();
          expect(confirmed!.drafts, isEmpty);
        }
      },
    );
  }
}
