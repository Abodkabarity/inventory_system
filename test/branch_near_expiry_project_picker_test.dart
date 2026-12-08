import 'dart:io';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_project_picker.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_count_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'branch_near_expiry_test.dart' as fixture;
import 'branch_near_expiry_project_test.dart' as projects;

Finder get picker => find.byType(BranchExpiryProjectPicker);

class CreationReadFailure extends projects.ProjectFake {
  @override
  Future<void> mutate(
    String branch,
    int revision,
    String action,
    Map<String, dynamic> payload,
  ) async {
    await super.mutate(branch, revision, action, payload);
    if (action == 'create_project') failNextRead = true;
  }
}

Future<void> open(
  WidgetTester tester,
  fixture.ExpiryFake repo, {
  Size size = const Size(1440, 1000),
}) async {
  await fixture.openPage(tester, repo, size: size);
  expect(find.text('New project'), findsNothing);
  await tester.tap(find.byKey(const ValueKey('expiry-count')));
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, String key) async {
  final button = find.byKey(ValueKey(key));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final e in {
      'Roboto': 'Roboto-Regular.ttf',
      'Ahem': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final file = File('$root/bin/cache/artifacts/material_fonts/${e.value}');
      if (file.existsSync()) {
        await (FontLoader(
          e.key,
        )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });
  testWidgets(
    'single entry button opens all projects and choosing one selects that exact scanner project',
    (tester) async {
      final repo = projects.ProjectFake();
      await open(tester, repo);
      expect(picker, findsOneWidget);
      expect(
        find.byKey(const ValueKey('expiry-picker-project-p1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('expiry-picker-project-p2')),
        findsOneWidget,
      );
      expect(repo.actions, isEmpty);
      await press(tester, 'expiry-picker-project-p2');
      expect(picker, findsNothing);
      expect(find.byType(BranchExpiryCountPage), findsOneWidget);
      expect(find.text('Evening count · Back store'), findsOneWidget);
      expect(repo.actions, isEmpty);
    },
  );
  testWidgets(
    'closing projects or cancelling new-project entry does not create anything',
    (tester) async {
      final repo = projects.ProjectFake();
      await open(tester, repo);
      await press(tester, 'expiry-picker-new');
      expect(
        find.byKey(const ValueKey('expiry-new-project-name')),
        findsOneWidget,
      );
      await tester.tap(find.text('Back to projects'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('expiry-picker-project-p1')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(repo.actions, isEmpty);
      expect(find.byType(BranchExpiryCountPage), findsNothing);
    },
  );
  testWidgets(
    'an empty branch starts directly with a name field and opens its newly created project',
    (tester) async {
      final repo = fixture.ExpiryFake()
        ..projects.clear()
        ..entries.clear();
      await open(tester, repo);
      expect(find.text('Choose a project'), findsNothing);
      expect(
        find.byKey(const ValueKey('expiry-new-project-name')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('expiry-picker-create')),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const ValueKey('expiry-new-project-name')),
        '  Front shelves  ',
      );
      await press(tester, 'expiry-picker-create');
      expect(repo.actions, ['create_project']);
      expect(repo.payloads.single['name'], 'Front shelves');
      expect(find.byType(BranchExpiryCountPage), findsOneWidget);
      expect(find.text('Front shelves'), findsOneWidget);
    },
  );
  testWidgets(
    'creation failure retains the entered name and requires a fresh check before retry',
    (tester) async {
      final repo = fixture.ExpiryFake()..failCreates = 1;
      await open(tester, repo);
      await press(tester, 'expiry-picker-new');
      await tester.enterText(
        find.byKey(const ValueKey('expiry-new-project-name')),
        'Retry this project',
      );
      await press(tester, 'expiry-picker-create');
      expect(picker, findsOneWidget);
      expect(find.textContaining('Could not create'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('expiry-new-project-name')),
            )
            .controller!
            .text,
        'Retry this project',
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('expiry-picker-create')),
            )
            .onPressed,
        isNull,
      );
      await press(tester, 'expiry-picker-refresh');
      await press(tester, 'expiry-picker-new');
      await press(tester, 'expiry-picker-create');
      expect(repo.actions, ['create_project']);
      expect(find.byType(BranchExpiryCountPage), findsOneWidget);
    },
  );
  testWidgets(
    'delete is confirmed inside the chooser; Undo restores the same project without changing filters or opening scanning',
    (tester) async {
      final repo = projects.ProjectFake();
      await open(tester, repo);
      await press(tester, 'expiry-picker-delete-p1');
      expect(find.textContaining('and its 1 product?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete project'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete_project']);
      expect(
        find.byKey(const ValueKey('expiry-picker-project-p1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('expiry-picker-project-p2')),
        findsOneWidget,
      );
      expect(find.byType(BranchExpiryCountPage), findsNothing);
      await press(tester, 'expiry-picker-undo');
      expect(repo.actions, ['delete_project', 'restore_project']);
      expect(
        find.byKey(const ValueKey('expiry-picker-project-p1')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Close projects'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byType(DropdownButtonFormField<String>),
            )
            .initialValue,
        isNull,
      );
    },
  );
  testWidgets(
    'deleting the last project shows the creation field, while Undo returns to the restored project list',
    (tester) async {
      final repo = projects.ProjectFake()
        ..projects.removeWhere((p) => p['id'] == 'p2')
        ..entries.removeWhere((e) => e.sessionId == 'p2');
      await open(tester, repo);
      await press(tester, 'expiry-picker-delete-p1');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete project'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('expiry-new-project-name')),
        findsOneWidget,
      );
      expect(repo.actions, ['delete_project']);
      await press(tester, 'expiry-picker-undo');
      expect(
        find.byKey(const ValueKey('expiry-new-project-name')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('expiry-picker-project-p1')),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'failed project deletion is explained in the chooser and cannot be blindly repeated',
    (tester) async {
      final repo = projects.ProjectFake()..failAction = 'delete_project';
      await open(tester, repo);
      await press(tester, 'expiry-picker-delete-p1');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete project'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: picker,
          matching: find.textContaining('changed on another device'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('expiry-picker-delete-p1')),
            )
            .onPressed,
        isNull,
      );
      await press(tester, 'expiry-picker-refresh');
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('expiry-picker-delete-p1')),
            )
            .onPressed,
        isNotNull,
      );
      expect(repo.actions, isEmpty);
    },
  );
  testWidgets(
    'a saved project with a failed read is recovered from the list without creating it twice',
    (tester) async {
      final repo = CreationReadFailure();
      await open(tester, repo);
      await press(tester, 'expiry-picker-new');
      await tester.enterText(
        find.byKey(const ValueKey('expiry-new-project-name')),
        'Already saved',
      );
      await press(tester, 'expiry-picker-create');
      expect(repo.actions, ['create_project']);
      expect(
        find.descendant(
          of: picker,
          matching: find.textContaining('Project created.'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('expiry-picker-create')),
            )
            .onPressed,
        isNull,
      );
      await press(tester, 'expiry-picker-refresh');
      final id =
          '${repo.projects.singleWhere((p) => p['name'] == 'Already saved')['id']}';
      await press(tester, 'expiry-picker-project-$id');
      expect(repo.actions, ['create_project']);
      expect(find.byType(BranchExpiryCountPage), findsOneWidget);
      expect(find.text('Already saved'), findsOneWidget);
    },
  );

  testWidgets(
    'cancelling project deletion stays in the chooser and never opens the scanner',
    (tester) async {
      final repo = projects.ProjectFake();
      await open(tester, repo);
      await press(tester, 'expiry-picker-delete-p1');
      await tester.tap(find.widgetWithText(TextButton, 'Cancel').last);
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(repo.projects.length, 2);
      expect(picker, findsOneWidget);
      expect(find.byType(BranchExpiryCountPage), findsNothing);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('expiry-picker-project-p1')),
            )
            .onTap,
        isNotNull,
      );
    },
  );

  testWidgets(
    'non-open projects remain visible and deletable but cannot open scanning',
    (tester) async {
      final repo = projects.ProjectFake();
      repo.projects.first['status'] = 'closed';
      await open(tester, repo);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('expiry-picker-project-p1')),
            )
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('expiry-picker-delete-p1')),
            )
            .onPressed,
        isNotNull,
      );
      expect(find.textContaining('Read only'), findsOneWidget);
    },
  );
  for (final size in [const Size(1440, 1000), const Size(390, 844)]) {
    testWidgets('project chooser fits ${size.width.toInt()}px', (tester) async {
      await open(tester, projects.ProjectFake(), size: size);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile(
          'goldens/branch_near_expiry_project_picker_${size.width.toInt()}.png',
        ),
      );
      await press(tester, 'expiry-picker-new');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }
}
