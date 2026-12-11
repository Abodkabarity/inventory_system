import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/pick_list_page.dart';
import 'package:mobile_order_picking/presentation/pages/scanner_page.dart';
import 'package:mobile_order_picking/presentation/widgets/batch_pick_dialog.dart';
import 'package:mobile_order_picking/presentation/widgets/picking_outcome_style.dart';
import 'batch_pick_dialog_test.dart' show FakeRepository, item, reserved;
import 'pick_completion_test.dart' show product;

class FlowBloc extends MobileOrderBloc {
  FlowBloc(FakeRepository repo)
    : super(repo, currentWorkDate: () => item.movementDate) {
    emit(
      MobileOrderState.initial().copyWith(
        status: MobileOrderStatus.picking,
        date: item.movementDate,
        selectedBranch: 'TEST',
        pickerName: 'Picker',
        selectedCategory: item.pickCategory,
        items: [item, product('NEXT')],
        batchPicks: {if (repo.line != null) item.itemCode: repo.line!},
      ),
    );
  }
}

Future<(FlowBloc, ValueChanged<List<String>> Function())> start(
  WidgetTester tester,
  FakeRepository repo,
) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final bloc = FlowBloc(repo);
  addTearDown(bloc.close);
  late ValueChanged<List<String>> feed;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: BlocProvider<MobileOrderBloc>.value(
        value: bloc,
        child: PickListPage(
          scannerBuilder: (item) => ScannerPage(
            item: item,
            cameraBuilder: (onCodes) {
              feed = onCodes;
              return const ColoredBox(color: Colors.black);
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (bloc, () => feed);
}

void main() {
  testWidgets(
    'saving zero closes dialog, marks Not found, shows green feedback and enables update upload',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved(status: 'submitted', amount: 7);
      final (bloc, feed) = await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      feed()(['123']);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('actual-picked-qty')),
        '0',
      );
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(find.byType(BatchPickDialog), findsNothing);
      expect(repo.actions, ['scan_reserve', 'not_found']);
      expect(bloc.state.batchPicks['001']!.qty, 0);
      expect(bloc.state.batchPicks['001']!.notFound, true);
      expect(bloc.state.visibleItems.last.itemCode, '001');
      expect(find.text('Upload updates (1)'), findsOneWidget);
      expect(
        find.text('Saved: Not found (Qty 0). Upload to sync.'),
        findsOneWidget,
      );
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
        const Color(0xff15803d),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'failed zero save keeps dialog and old total without green success',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved(status: 'submitted', amount: 7)
        ..failAction = 'not_found';
      final (bloc, feed) = await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      feed()(['123']);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('actual-picked-qty')),
        '0',
      );
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(find.byType(BatchPickDialog), findsOneWidget);
      expect(bloc.state.batchPicks['001']!.qty, 7);
      expect(find.textContaining('Connection lost'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      repo.failAction = null;
      await tester.tap(find.text('Check saved status'));
      await tester.pumpAndSettle();
      expect(find.byType(BatchPickDialog), findsOneWidget);
      expect(
        find.text('The new Qty was not saved. Review it and save again.'),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(find.byType(BatchPickDialog), findsNothing);
      expect(bloc.state.batchPicks['001']!.qty, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('closing an unchanged product does not claim it was saved', (
    tester,
  ) async {
    final repo = FakeRepository()
      ..line = reserved(status: 'submitted', amount: 7);
    final (_, feed) = await start(tester, repo);
    await tester.tap(find.byKey(const ValueKey('pick_001')));
    await tester.pumpAndSettle();
    feed()(['123']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(repo.actions, ['scan_reserve']);
    expect(find.text('Upload updates (1)'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'rescan uploaded item preloads old Qty, reduces it and enables Upload updates',
    (tester) async {
      final repo = FakeRepository()
        ..line = reserved(status: 'submitted', amount: 7);
      final (bloc, feed) = await start(tester, repo);
      expect(find.text('Upload updates (1)'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      feed()(['123']);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        '7',
      );
      await tester.enterText(
        find.byKey(const ValueKey('actual-picked-qty')),
        '6',
      );
      await tester.tap(find.text('Update Qty'));
      await tester.pumpAndSettle();
      expect(find.text('Return the removed Qty first'), findsNothing);
      expect(find.byType(BatchPickDialog), findsNothing);
      final success = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(success.backgroundColor, const Color(0xff15803d));
      expect(success.duration, const Duration(seconds: 5));
      expect((success.content as Text).style!.color, Colors.white);
      expect((success.content as Text).style!.fontWeight, FontWeight.w800);
      expect(bloc.state.batchPicks['001']!.qty, 6);
      expect(find.text('Upload updates (1)'), findsOneWidget);
      expect(
        tester
            .widget<ElevatedButton>(
              find.widgetWithText(ElevatedButton, 'Upload updates (1)'),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      feed()(['123']);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        '6',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'tap opens camera; mismatch warns without reservation; matched scan reserves once then blank Qty dialog',
    (tester) async {
      final repo = FakeRepository();
      final (bloc, feed) = await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      expect(find.byType(ScannerPage), findsOneWidget);
      expect(find.byType(BatchPickDialog), findsNothing);
      expect(repo.actions, isEmpty);
      feed()(['WRONG', '']);
      await tester.pumpAndSettle();
      expect(find.byType(ScannerPage), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      final warning = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(warning.backgroundColor, const Color(0xffb3261e));
      expect((warning.content as Text).style!.color, Colors.white);
      expect((warning.content as Text).style!.fontWeight, FontWeight.w800);
      expect(repo.actions, isEmpty);
      feed()(['WRONG', '123']);
      await tester.pumpAndSettle();
      expect(find.byType(ScannerPage), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(BatchPickDialog), findsOneWidget);
      expect(repo.actions, ['scan_reserve']);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.enterText(
        find.byKey(const ValueKey('actual-picked-qty')),
        '7',
      );
      await tester.tap(find.text('Confirm Qty'));
      await tester.pumpAndSettle();
      expect(repo.actions, [
        'scan_reserve',
        'confirm_pick',
      ]); // No post-save reload round trip.
      expect(find.byType(BatchPickDialog), findsNothing);
      expect(bloc.state.batchPicks['001']!.outcome, PickOutcome.short);
      expect(bloc.state.visibleItems.last.itemCode, '001');
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'wrong barcode notice expires without queuing repeated detections; blank scans show nothing',
    (tester) async {
      final repo = FakeRepository();
      final (_, feed) = await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      feed()(['', '  ']);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      for (var i = 0; i < 30; i++) {
        feed()(['WRONG']);
      }
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.byType(ScannerPage), findsOneWidget);
      expect(find.byType(BatchPickDialog), findsNothing);
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(ScannerPage),
        matchesGoldenFile('goldens/scanner_wrong_barcode.png'),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      feed()(['WRONG']);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      feed()(['OTHER']);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(repo.actions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final issue in [
    ('Not found', 'not_found', PickOutcome.notFound),
    ('Barcode unreadable', 'barcode_unreadable', PickOutcome.barcodeUnreadable),
  ]) {
    testWidgets(
      'camera ${issue.$1} saves distinct outcome and moves item down without reservation or Qty dialog',
      (tester) async {
        final repo = FakeRepository();
        final (bloc, feed) = await start(tester, repo);
        await tester.tap(find.byKey(const ValueKey('pick_001')));
        await tester.pumpAndSettle();
        expect(find.text('Not found'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('barcode-unreadable-button')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(
            ValueKey(
              issue.$2 == 'not_found'
                  ? 'not-found-button'
                  : 'barcode-unreadable-button',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(repo.actions, isEmpty);
        expect(find.byType(AlertDialog), findsOneWidget);
        feed()(['123']);
        await tester.pumpAndSettle();
        expect(find.byType(BatchPickDialog), findsNothing);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.byType(ScannerPage), findsOneWidget);
        expect(repo.actions, isEmpty);
        await tester.tap(
          find.byKey(
            ValueKey(
              issue.$2 == 'not_found'
                  ? 'not-found-button'
                  : 'barcode-unreadable-button',
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(repo.actions, [issue.$2]);
        expect(bloc.state.batchPicks['001']!.outcome, issue.$3);
        expect(bloc.state.visibleItems.last.itemCode, '001');
        expect(find.byType(BatchPickDialog), findsNothing);
        final ink = tester.widget<Ink>(
          find
              .descendant(
                of: find.byKey(const ValueKey('pick_001')),
                matching: find.byType(Ink),
              )
              .first,
        );
        expect(
          (ink.decoration as BoxDecoration).color,
          PickingOutcomeStyle.forOutcome(issue.$3).background,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'unreadable uses only the issue confirmation even with a reserved batch',
    (tester) async {
      final repo = FakeRepository()..line = reserved();
      await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('barcode-unreadable-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(find.text('Return reserved stock first'), findsNothing);
      expect(repo.actions, ['barcode_unreadable']);
      expect(repo.line!.barcodeUnreadable, true);
      expect(find.byType(BatchPickDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('failed allocation does not open Qty or mark completion', (
    tester,
  ) async {
    final repo = FakeRepository()..failAction = 'scan_reserve';
    final (bloc, feed) = await start(tester, repo);
    await tester.tap(find.byKey(const ValueKey('pick_001')));
    await tester.pumpAndSettle();
    feed()(['123']);
    await tester.pumpAndSettle();
    expect(find.byType(BatchPickDialog), findsNothing);
    expect(bloc.state.batchPicks, isEmpty);
    expect(find.textContaining('Connection lost'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('camera buttons preserve clear original camera layout', (
    tester,
  ) async {
    final (_, feed) = await start(tester, FakeRepository());
    await tester.tap(find.byKey(const ValueKey('pick_001')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final first = tester.getSize(
      find.byKey(const ValueKey('barcode-unreadable-button')),
    );
    final second = tester.getSize(
      find.byKey(const ValueKey('not-found-button')),
    );
    expect(first, second);
    expect(first.height, 68);
    feed()(['wrong']);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(ScannerPage),
      matchesGoldenFile('goldens/scanner_with_issue_buttons.png'),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
