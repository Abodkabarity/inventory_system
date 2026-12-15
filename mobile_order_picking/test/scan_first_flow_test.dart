import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/app_theme.dart';
import 'package:mobile_order_picking/domain/batch_pick.dart';
import 'package:mobile_order_picking/presentation/bloc/mobile_order_bloc.dart';
import 'package:mobile_order_picking/presentation/pages/pick_list_page.dart';
import 'package:mobile_order_picking/presentation/pages/scanner_page.dart';
import 'package:mobile_order_picking/presentation/widgets/batch_pick_dialog.dart';
import 'package:mobile_order_picking/presentation/widgets/manual_barcode_dialog.dart';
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
    'manual entry stays usable with a small screen, large text and keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: ManualBarcodeDialog(
              item: item,
              confirmUnreadable: () async => false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('manual-product-barcode')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('manual-product-barcode')),
        'WRONG',
      );
      await tester.ensureVisible(find.text('Verify barcode'));
      await tester.tap(find.text('Verify barcode'));
      await tester.pumpAndSettle();
      expect(find.text('Barcode does not match this product.'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('manual-barcode-unreadable')),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'manual barcode rejects partial, wrong and SKU entries; registered alternate opens blank Qty once',
    (tester) async {
      final repo = FakeRepository();
      final (_, feed) = await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('barcode-unreadable-button')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('manual-product-barcode'));
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      for (final code in ['', '12', 'WRONG', '001']) {
        await tester.enterText(field, code);
        await tester.tap(find.text('Verify barcode'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            code.isEmpty
                ? 'Enter the full product barcode.'
                : 'Barcode does not match this product.',
          ),
          findsOneWidget,
        );
        expect(tester.widget<TextField>(field).controller!.text, code);
        expect(repo.actions, isEmpty);
      }
      // Camera detections cannot complete preparation behind the manual dialog.
      feed()(['123']);
      await tester.pumpAndSettle();
      expect(find.byType(BatchPickDialog), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Barcode does not match this product.'), findsNothing);
      await tester.enterText(field, 'ALT');
      await tester.tap(find.byKey(const ValueKey('manual-barcode-unreadable')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'ALT');
      expect(repo.actions, isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.actions, ['scan_reserve']);
      expect(find.byType(ScannerPage), findsNothing);
      expect(find.byType(ManualBarcodeDialog), findsNothing);
      expect(find.byType(BatchPickDialog), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('actual-picked-qty')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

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
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text('Barcode read, but it does not match this product.'),
        findsOneWidget,
      );
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      final ok = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'OK'),
      );
      expect(ok.style!.backgroundColor!.resolve({}), AppTheme.deepBlue);
      expect(ok.style!.foregroundColor!.resolve({}), Colors.white);
      expect(find.byType(SnackBar), findsNothing);
      expect(repo.actions, isEmpty);
      feed()(['WRONG', '123']);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(repo.actions, isEmpty);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(ScannerPage), findsOneWidget);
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
    'wrong barcode dialog waits for OK without stacking or closing camera; repeated frames are suppressed',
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
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(ScannerPage), findsOneWidget);
      expect(find.byType(BatchPickDialog), findsNothing);
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/scanner_wrong_barcode.png'),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tapAt(const Offset(5, 100));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      final ok = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'OK'),
      );
      ok.onPressed!();
      ok.onPressed!();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ScannerPage), findsOneWidget);
      feed()(['WRONG']);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      feed()(['OTHER']);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.actions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'mismatch dialog fits small phone with large text; Back and disposal keep scan writes fenced',
    (tester) async {
      final repo = FakeRepository();
      final (_, feed) = await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      feed()(['WRONG']);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('OK'));
      expect(
        find.text('Barcode read, but it does not match this product.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ScannerPage), findsOneWidget);
      feed()(['OTHER']);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      feed()(['123']);
      expect(repo.actions, isEmpty);
      await tester.pumpWidget(const SizedBox());
      feed()(['123']);
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), isNull);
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
        if (issue.$2 == 'barcode_unreadable') repo.line = reserved();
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
        if (issue.$2 == 'barcode_unreadable') {
          expect(find.byType(ManualBarcodeDialog), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('manual-barcode-unreadable')),
          );
          await tester.pumpAndSettle();
        }
        feed()(['123']);
        await tester.pumpAndSettle();
        expect(find.byType(BatchPickDialog), findsNothing);
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();
        if (issue.$2 == 'barcode_unreadable') {
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        }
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
        if (issue.$2 == 'barcode_unreadable') {
          await tester.tap(
            find.byKey(const ValueKey('manual-barcode-unreadable')),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        if (issue.$2 == 'barcode_unreadable') {
          expect(repo.actions, ['view']);
          expect(find.byType(BatchPickDialog), findsOneWidget);
          expect(repo.line!.barcodeUnreadable, false);
          await tester.enterText(
            find.byKey(const ValueKey('actual-picked-qty')),
            '7',
          );
          await tester.tap(find.text('Confirm Qty'));
          await tester.pumpAndSettle();
          expect(repo.line!.qty, 7);
          expect(repo.actions, ['view', 'barcode_unreadable']);
        } else {
          expect(repo.actions, [issue.$2]);
        }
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
    'closing unreadable quantity entry leaves the original reservation untouched',
    (tester) async {
      final repo = FakeRepository()..line = reserved();
      await start(tester, repo);
      await tester.tap(find.byKey(const ValueKey('pick_001')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('barcode-unreadable-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('manual-barcode-unreadable')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(find.text('Return reserved stock first'), findsNothing);
      expect(repo.actions, ['view']);
      expect(repo.line!.barcodeUnreadable, false);
      expect(find.byType(BatchPickDialog), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(repo.line!.qty, 10);
      expect(repo.actions, ['view']);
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
    await start(tester, FakeRepository());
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
    await expectLater(
      find.byType(ScannerPage),
      matchesGoldenFile('goldens/scanner_with_issue_buttons.png'),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
