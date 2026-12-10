import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/core/store_branch_identity_registry.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/branch_select_page.dart';
import 'package:mobile_order_picking/presentation/pages/category_select_page.dart';
import 'batch_pick_dialog_test.dart' show item, reserved;
import 'live_workspace_test.dart' show LiveRepository, TestBloc, openSection;

class UploadRepository extends LiveRepository {
  String outcome = 'partial_medicine';
  @override
  Future<void> submitPickedItems({
    required String branch,
    required DateTime date,
    required String pickerName,
    required PickCategory category,
    required List<MobileOrderItem> items,
    required Map<String, PickedItem> picked,
  }) async {
    line = reserved(status: 'submitted', amount: 1);
    branches = [
      BranchOption(
        'TEST',
        completionStatus: outcome,
        categories: [
          CategoryWorkStatus(
            'Medicine',
            outcome == 'partial_medicine' ? 'in_process' : 'completed',
            'Picker',
            partiallyCompleted: outcome == 'partial_medicine',
          ),
          if (outcome == 'fully_completed')
            const CategoryWorkStatus('General', 'completed', 'Other'),
        ],
      ),
    ];
  }
}

void main() {
  for (final outcome in [
    'partial_medicine',
    'medicine_completed',
    'fully_completed',
  ]) {
    testWidgets(
      'Upload shows the persisted $outcome notification with branch identity',
      (tester) async {
        final repo = UploadRepository()
          ..outcome = outcome
          ..line = reserved(status: 'confirmed', amount: 1);
        final bloc = TestBloc(repo);
        StoreBranchIdentityRegistry.groups.value = {'TEST': '71'};
        await openSection(tester, bloc);
        bloc.add(CategorySubmitted());
        await tester.pumpAndSettle();
        final label = BranchOption(
          'TEST',
          completionStatus: outcome,
        ).completionLabel;
        expect(bloc.state.info, '71 TEST · $label');
        expect(bloc.state.selectedBranchOption!.completionStatus, outcome);
        expect(bloc.state.batchPicks[item.itemCode]!.uploaded, isTrue);
        bloc.add(BackToCategorySelection());
        await tester.pumpAndSettle();
        unawaited(bloc.close());
        await tester.pump();
        StoreBranchIdentityRegistry.groups.value = {};
      },
    );
  }
  testWidgets(
    'partial and completed branch badges keep branch text black and category progress persists',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = LiveRepository()
        ..branches = const [
          BranchOption(
            'TEST',
            completionStatus: 'general_completed',
            categories: [
              CategoryWorkStatus(
                'Medicine',
                'in_process',
                'Ali',
                partiallyCompleted: true,
              ),
              CategoryWorkStatus('General', 'completed', ''),
            ],
          ),
        ];
      final bloc = TestBloc(repo);
      StoreBranchIdentityRegistry.groups.value = {'TEST': '71'};
      bloc.add(BranchesRequested(date: item.movementDate));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const BranchSelectPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('General completed · Partial Medicine'), findsWidgets);
      expect(
        tester.widget<Text>(find.text('71 TEST').first).style!.color,
        Colors.black,
      );
      bloc.add(OrderRequested());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const CategorySelectPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Partial Medicine'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('General completed · Partial Medicine'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(CategorySelectPage),
        matchesGoldenFile('goldens/category_completion_status.png'),
      );
      await tester.pumpWidget(const SizedBox());
      unawaited(bloc.close());
      await tester.pump();
      StoreBranchIdentityRegistry.groups.value = {};
    },
  );
}
