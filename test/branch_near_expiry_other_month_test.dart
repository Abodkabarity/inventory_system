import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_entry_editor.dart';
import 'package:daily_order/presentation/branch_near_expiry/other_expiry_month_picker.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'branch_near_expiry_test.dart'
    show ExpiryFake, openPage, startNearCheck, chooseCountExpiry;

Future<void> openOthers(WidgetTester tester) async {
  final field = find.byType(DropdownButtonFormField<DateTime>);
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text('Others…'),
    100,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(find.text('Others…').last);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('other-expiry-dialog')), findsOneWidget);
}

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'Ahem': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final file = File(
        '$root/bin/cache/artifacts/material_fonts/${entry.value}',
      );
      if (file.existsSync()) {
        await (FontLoader(
          entry.key,
        )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });
  testWidgets(
    'Others is last; cancel keeps selected month; special date saves through page guard',
    (tester) async {
      final repo = ExpiryFake();
      await openPage(tester, repo);
      await startNearCheck(tester);
      await tester.enterText(
        find.byKey(const ValueKey('expiry-scan-product')),
        '6291105570123',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await chooseCountExpiry(tester);
      final field = find.byType(DropdownButtonFormField<DateTime>);
      expect(
        tester
            .widget<DropdownButton<DateTime>>(
              find.descendant(
                of: field,
                matching: find.byType(DropdownButton<DateTime>),
              ),
            )
            .items!
            .last
            .value,
        otherExpiryMonthOption,
      );
      await openOthers(tester);
      expect(repo.actions, isEmpty);
      await tester.tap(find.byKey(const ValueKey('other-expiry-cancel')));
      await tester.pumpAndSettle();
      expect(
        tester.state<FormFieldState<DateTime>>(field).value,
        DateTime(2027, 2),
      );
      await openOthers(tester);
      await tester.tap(find.byKey(const ValueKey('other-expiry-next-year')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('other-expiry-month-12')));
      await tester.pumpAndSettle();
      expect(
        tester.state<FormFieldState<DateTime>>(field).value,
        DateTime(2028, 12),
      );
      expect(repo.actions, isEmpty);
      await tester.ensureVisible(find.byKey(const ValueKey('expiry-approve')));
      await tester.tap(find.byKey(const ValueKey('expiry-approve')));
      await tester.pumpAndSettle();
      expect(repo.actions, ['add']);
      expect(repo.payloads.single['expiry_date'], '2028-12-01');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'editing offers Others and returns a normalized month without changing quantities',
    (tester) async {
      final entry = ExpiryFake().entries.first;
      List<BranchExpiryUnitEdit>? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => BranchExpiryEntryEditor(
                    entry: entry,
                    related: [entry],
                    field: BranchExpiryEditField.expiry,
                    allowedExpiryMonths: [DateTime(2027, 2)],
                    loadProduct: null,
                    onSave: (changes) async {
                      saved = changes;
                      return null;
                    },
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expiry-picker-others')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('other-expiry-next-year')));
      await tester.tap(find.byKey(const ValueKey('other-expiry-month-1')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(saved!.single.expiry, DateTime(2028, 1));
      expect(saved!.single.quantity, entry.quantity);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'special picker has year selection and fits a narrow enlarged view',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      DateTime? selected;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await pickOtherExpiryMonth(
                    context,
                    initial: DateTime(2027, 2),
                    primary: Colors.blue,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('other-expiry-year')));
      await tester.pumpAndSettle();
      expect(find.byType(YearPicker), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('2028'),
        70,
        scrollable: find
            .descendant(
              of: find.byType(YearPicker),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('2028').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('other-expiry-month-4')));
      await tester.pumpAndSettle();
      expect(selected, DateTime(2028, 4));
      expect(tester.takeException(), isNull);
    },
  );
}
