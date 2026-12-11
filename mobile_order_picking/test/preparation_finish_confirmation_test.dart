import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/pick_list_page.dart';
import 'batch_pick_dialog_test.dart' show FakeRepository, item, reserved;

class FinalUploadRepository extends FakeRepository {
  int uploads = 0;
  @override
  Future<void> submitPickedItems({
    required String branch,
    required DateTime date,
    required String pickerName,
    required PickCategory category,
    required List<MobileOrderItem> items,
    required Map<String, PickedItem> picked,
  }) async {
    uploads++;
  }

  @override
  Future<List<BranchOption>> fetchBranchesForDate(DateTime date) async =>
      const [];
  @override
  Future<void> releaseCategory() async {}
}

class FinalUploadBloc extends MobileOrderBloc {
  FinalUploadBloc(FinalUploadRepository super.repository)
    : super(currentWorkDate: () => item.movementDate) {
    final line = reserved(status: 'confirmed', amount: 2);
    emit(
      state.copyWith(
        status: MobileOrderStatus.picking,
        selectedBranch: 'TEST',
        pickerName: 'Picker',
        selectedCategory: PickCategory.medicine,
        items: [item],
        batchPicks: {item.itemCode: line},
        picked: {
          item.itemCode: PickedItem(
            itemCode: item.itemCode,
            pickedQty: 2,
            scannedBarcode: '123',
            pickedAt: item.movementDate,
          ),
        },
      ),
    );
  }
}

void main() {
  testWidgets(
    'final preparation upload requires confirmation; Cancel never uploads',
    (t) async {
      final repository = FinalUploadRepository();
      final bloc = FinalUploadBloc(repository);
      addTearDown(bloc.close);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: BlocProvider<MobileOrderBloc>.value(
            value: bloc,
            child: const PickListPage(),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Finish & upload (1)'));
      await t.pumpAndSettle();
      expect(find.text('Finish preparation?'), findsOneWidget);
      expect(repository.uploads, 0);
      expect(
        t.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      await t.tap(find.text('Keep preparing'));
      await t.pumpAndSettle();
      expect(repository.uploads, 0);
      await t.tap(find.text('Finish & upload (1)'));
      await t.pumpAndSettle();
      await t.tap(find.text('Finish & upload'));
      await t.pumpAndSettle();
      expect(repository.uploads, 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
