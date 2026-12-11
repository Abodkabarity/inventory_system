import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/data/transfer_excel_exporter.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/domain/transfer_export.dart';
import 'package:mobile_order_picking/domain/picking_live.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/widgets/transfer_export_actions.dart';
import 'package:flutter/foundation.dart';
import 'live_workspace_test.dart' show LiveRepository;
import 'batch_pick_dialog_test.dart' show item;

class ExportRepository extends LiveRepository {
  int exports = 0;
  String? branch;
  PickCategory? category;
  Completer<List<TransferExportRow>>? delayed;
  Object? error;
  List<TransferExportRow> rows = [
    const TransferExportRow(
      itemCode: '001',
      quantity: 1,
      description: 'Test',
      batchNo: '',
      expiryDate: null,
      batchQty: 1,
    ),
  ];
  @override
  Future<List<TransferExportRow>> fetchTransferExport({
    required String branch,
    required DateTime date,
    required PickCategory category,
  }) async {
    exports++;
    this.branch = branch;
    this.category = category;
    if (error != null) throw error!;
    return delayed?.future ?? rows;
  }
}

class ExportBloc extends MobileOrderBloc {
  ExportBloc(super.repo) : super(currentWorkDate: () => item.movementDate) {
    emit(
      state.copyWith(
        status: MobileOrderStatus.categorySelection,
        selectedBranch: 'TEST',
        date: item.movementDate,
        branches: const [
          BranchOption(
            'TEST',
            categories: [
              CategoryWorkStatus(
                'Medicine',
                'available',
                '',
                partiallyCompleted: true,
              ),
              CategoryWorkStatus('General', 'completed', ''),
            ],
          ),
        ],
      ),
    );
  }
}

class ExportSaver extends TransferExcelExporter {
  int saves = 0;
  bool saved = true;
  String? name;
  @override
  Future<Uint8List> build(List<TransferExportRow> rows) async =>
      Uint8List.fromList([1]);
  @override
  Future<bool> save(Uint8List bytes, String name) async {
    saves++;
    this.name = name;
    return saved;
  }
}

void main() {
  Future<(ExportBloc, ExportSaver)> open(
    WidgetTester tester,
    ExportRepository repo,
  ) async {
    final bloc = ExportBloc(repo), saver = ExportSaver();
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<MobileOrderBloc>.value(
          value: bloc,
          child: Scaffold(body: TransferExportActions(exporter: saver)),
        ),
      ),
    );
    return (bloc, saver);
  }

  testWidgets(
    'only completed section exports, duplicate taps suppressed, no section claim acquired',
    (tester) async {
      final repo = ExportRepository()..delayed = Completer();
      final (_, saver) = await open(tester, repo);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('export-Medicine')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('export-General')));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('export-General')))
            .onPressed,
        isNull,
      );
      expect(repo.exports, 1);
      expect(repo.branch, 'TEST');
      expect(repo.category, PickCategory.general);
      repo.delayed!.complete(repo.rows);
      await tester.pumpAndSettle();
      expect(saver.saves, 1);
      expect(saver.name, 'TEST General.xlsx');
      expect(repo.acquisitions, 0);
      expect(repo.releases, 0);
      expect(find.text('General Excel saved.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('General Excel saved.'), findsNothing);
    },
  );
  testWidgets(
    'server changed order denies export with temporary message and no stale workbook',
    (tester) async {
      final repo = ExportRepository()
        ..error = const PostgrestException(
          message: 'Changed source',
          code: 'PT409',
        );
      final (_, saver) = await open(tester, repo);
      await tester.tap(find.byKey(const ValueKey('export-General')));
      await tester.pumpAndSettle();
      expect(saver.saves, 0);
      expect(find.textContaining('verification scanning'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.textContaining('verification scanning'), findsNothing);
    },
  );
  testWidgets(
    'all-zero section shows no-transfer message without an empty import workbook',
    (tester) async {
      final repo = ExportRepository()..rows = [];
      final (_, saver) = await open(tester, repo);
      await tester.tap(find.byKey(const ValueKey('export-General')));
      await tester.pumpAndSettle();
      expect(saver.saves, 0);
      expect(
        find.text('No positive prepared Qty in General to export.'),
        findsOneWidget,
      );
    },
  );
  testWidgets('canceling save does not claim the file was saved', (
    tester,
  ) async {
    final (_, saver) = await open(tester, ExportRepository());
    saver.saved = false;
    await tester.tap(find.byKey(const ValueKey('export-General')));
    await tester.pumpAndSettle();
    expect(saver.saves, 1);
    expect(find.text('General Excel saved.'), findsNothing);
  });
}
