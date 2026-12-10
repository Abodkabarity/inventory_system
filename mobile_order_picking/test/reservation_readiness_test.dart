import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/branch_select_page.dart';
import 'package:mobile_order_picking/presentation/pages/category_select_page.dart';
import 'batch_pick_dialog_test.dart' show item, reserved;
import 'live_workspace_test.dart' show LiveRepository, TestBloc;

BranchOption branch(
  ReservationReadiness medicine,
  ReservationReadiness general,
) => BranchOption(
  'TEST',
  categories: [
    CategoryWorkStatus('Medicine', 'available', '', reservation: medicine),
    CategoryWorkStatus('General', 'available', '', reservation: general),
  ],
);

class TwoSectionRepository extends LiveRepository {
  @override
  Future<List<MobileOrderItem>> fetchBranchOrder({
    required String branch,
    required DateTime date,
  }) async {
    orderLoads++;
    return [
      item,
      MobileOrderItem.fromJson({
        ...item.toJson(),
        'classification': 'General',
        'itemCode': 'GENERAL',
      }),
    ];
  }
}

void main() {
  test(
    'ready is independent, ignores empty/completed sections and never invents legacy readiness',
    () {
      expect(
        CategoryWorkStatus.fromJson({
          'category': 'Medicine',
          'status': 'available',
          'reservation_state': 'ready',
        }).reservation,
        ReservationReadiness.ready,
      );
      expect(
        CategoryWorkStatus.fromJson({
          'category': 'Medicine',
          'status': 'available',
        }).reservation,
        ReservationReadiness.unknown,
      );
      expect(
        branch(
          ReservationReadiness.ready,
          ReservationReadiness.reserving,
        ).reservation,
        ReservationReadiness.reserving,
      );
      expect(
        branch(
          ReservationReadiness.ready,
          ReservationReadiness.ready,
        ).reservation,
        ReservationReadiness.ready,
      );
      expect(
        branch(
          ReservationReadiness.ready,
          ReservationReadiness.notRequired,
        ).reservation,
        ReservationReadiness.ready,
      );
      expect(
        branch(
          ReservationReadiness.ready,
          ReservationReadiness.attention,
        ).reservation,
        ReservationReadiness.attention,
      );
    },
  );

  testWidgets(
    'pending section blocks entry; readiness updates only metadata and preserve scanned work',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = TwoSectionRepository()
        ..line = reserved(status: 'confirmed', amount: 1)
        ..branches = [
          branch(ReservationReadiness.reserving, ReservationReadiness.ready),
        ];
      final bloc = TestBloc(repo);
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
      });
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      bloc.add(OrderRequested());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const CategorySelectPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Reserving batches'), findsOneWidget);
      expect(find.text('Ready to prepare'), findsOneWidget);
      await expectLater(
        find.byType(CategorySelectPage),
        matchesGoldenFile('goldens/reservation_category_states.png'),
      );
      await tester.tap(find.text('Medicine').first);
      await tester.pumpAndSettle();
      expect(repo.acquisitions, 0);
      final loads = repo.directoryLoads;
      repo.branches = [
        branch(ReservationReadiness.ready, ReservationReadiness.ready),
      ];
      for (var i = 0; i < 10; i++) {
        repo.live.add(const PickingLiveUpdate(refresh: true));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(repo.directoryLoads, loads + 1);
      expect(repo.orderLoads, 1);
      expect(find.text('Reserving batches'), findsNothing);
      expect(find.text('Ready to prepare'), findsNWidgets(2));
      await tester.tap(find.text('Medicine').first);
      await tester.pumpAndSettle();
      expect(repo.acquisitions, 1);
      expect(bloc.state.status, MobileOrderStatus.picking);
      final lines = bloc.state.batchPicks;
      repo.branches = [
        branch(ReservationReadiness.ready, ReservationReadiness.attention),
      ];
      repo.live.add(const PickingLiveUpdate(refresh: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(bloc.state.batchPicks, lines);
      expect(repo.orderLoads, 1);
      expect(tester.takeException(), isNull);
      await tester.runAsync(bloc.close);
    },
  );

  testWidgets(
    'searchable branch directory shows live status and keeps selection local',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = TwoSectionRepository()
        ..branches = [
          const BranchOption(
            'TEST',
            categories: [
              CategoryWorkStatus(
                'Medicine',
                'in_process',
                'Ali',
                reservation: ReservationReadiness.ready,
              ),
              CategoryWorkStatus(
                'General',
                'available',
                '',
                reservation: ReservationReadiness.reserving,
              ),
            ],
          ),
        ];
      final bloc = TestBloc(repo);
      addTearDown(() async {
        await bloc.close();
        await repo.live.close();
      });
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const BranchSelectPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Reserving batches'), findsWidgets);
      expect(find.text('Ready to prepare'), findsWidgets);
      await expectLater(
        find.byType(BranchSelectPage),
        matchesGoldenFile('goldens/reservation_branch_states.png'),
      );
      await tester.tap(find.byKey(const ValueKey('open-branch-directory')));
      await tester.pumpAndSettle();
      repo.branches = [
        ...repo.branches,
        for (final name in [
          'ADNOC999-AD',
          'AIN - (Br 02) - Falaj Hazza 02',
          'AL AIN MAIN',
          'AL DHAHER',
          'Arabian M.C.',
          'BAWADI',
        ])
          BranchOption(
            name,
            categories: const [
              CategoryWorkStatus(
                'General',
                'available',
                '',
                reservation: ReservationReadiness.ready,
              ),
            ],
          ),
      ];
      repo.live.add(const PickingLiveUpdate(refresh: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/preparation_branch_directory.png'),
      );
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.widgetWithText(TextField, 'Search branches'),
        'missing',
      );
      await tester.pumpAndSettle();
      expect(find.text('No matching branches'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Search branches'),
        'falaj',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('AIN - (Br 02) - Falaj Hazza 02'));
      await tester.pumpAndSettle();
      expect(bloc.state.selectedBranch, 'AIN - (Br 02) - Falaj Hazza 02');
      expect(repo.orderLoads, 0);
      bloc.add(BranchSelected('TEST'));
      await tester.pumpAndSettle();
      repo.branches = [
        branch(ReservationReadiness.ready, ReservationReadiness.ready),
      ];
      repo.live.add(const PickingLiveUpdate(refresh: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('Reserving batches'), findsNothing);
      expect(find.text('Ready to prepare'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
