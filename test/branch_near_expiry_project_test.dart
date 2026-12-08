import 'dart:async';
import 'dart:io';
import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'branch_near_expiry_test.dart' as fixture;

class ProjectFake extends fixture.ExpiryFake {
  bool ready = true, failNextRead = false, failReadAfterDelete = false;
  String? failAction;
  Completer<void>? gate;
  Map<String, dynamic>? undo;
  Map<String, dynamic>? removedProject;
  List<BranchExpiryEntry> removedRows = [];
  ProjectFake() {
    for (final project in projects) {
      project['updated_at'] = '2026-11-03T10:00:00Z';
    }
  }
  @override
  Future<BranchExpirySnapshot> load(String branch, {DateTime? month}) async {
    if (failNextRead) {
      failNextRead = false;
      throw StateError('Could not load latest project details.');
    }
    final base = await super.load(branch, month: month);
    return BranchExpirySnapshot({
      'backend_ready': true,
      'project_delete_ready': ready,
      'project_undo': confirmed ? null : undo,
      'month': base.month.toIso8601String(),
      'revision': revision,
      'total': entries.length,
      'unresolved_duplicates': base.groups
          .where((g) => g.duplicate && !g.reviewed)
          .length,
      'projects': projects.map(Map<String, dynamic>.from).toList(),
      'reviewed_keys': reviewed.toList(),
      'confirmed_at': confirmed ? '2026-11-03T11:40:00Z' : null,
    }, List.of(entries));
  }

  @override
  Future<void> mutate(
    String branch,
    int expected,
    String action,
    Map<String, dynamic> payload,
  ) async {
    if (action != 'delete_project' && action != 'restore_project') {
      return super.mutate(branch, expected, action, payload);
    }
    if (gate != null) await gate!.future;
    if (action == failAction) {
      failAction = null;
      throw StateError(
        'This project changed on another device. Refresh before deleting it.',
      );
    }
    expect(confirmed, isFalse);
    expect(expected, revision);
    actions.add(action);
    payloads.add(Map.of(payload));
    revision++;
    if (action == 'delete_project') {
      final p = projects.firstWhere((p) => p['id'] == payload['id']);
      expect(payload['expected_updated_at'], p['updated_at']);
      removedProject = Map.of(p);
      removedRows = entries.where((e) => e.sessionId == p['id']).toList();
      undo = {
        'id': 'removal-$revision',
        'project_id': p['id'],
        'name': p['name'],
        'product_count': removedRows.map((e) => e.itemCode).toSet().length,
      };
      projects.removeWhere((project) => project['id'] == p['id']);
      entries = entries.where((e) => e.sessionId != p['id']).toList();
      if (failReadAfterDelete) {
        failReadAfterDelete = false;
        failNextRead = true;
      }
    } else {
      expect(payload['archive_id'], undo!['id']);
      projects.add(removedProject!);
      entries = [...entries, ...removedRows];
      undo = null;
    }
  }
}

Future<void> selectProject(WidgetTester tester, ProjectFake repo) async {
  final dropdown = find.byType(DropdownButtonFormField<String>);
  await Scrollable.ensureVisible(tester.element(dropdown), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text('${repo.projects.first['name']}').last);
  await tester.pumpAndSettle();
}

Finder get delete => find.byKey(const ValueKey('expiry-delete-project'));
Finder get restore => find.byKey(const ValueKey('expiry-undo-project'));
Future<void> askDelete(WidgetTester tester) async {
  await tester.ensureVisible(delete);
  await tester.pumpAndSettle();
  await tester.tap(delete);
  await tester.pumpAndSettle();
}

Future<void> approveDelete(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Delete project'));
  await tester.pumpAndSettle();
}

Future<void> refreshProject(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('expiry-project-refresh'));
  await Scrollable.ensureVisible(tester.element(button), alignment: .5);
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
    'Delete project only appears for a selected project and Cancel changes nothing',
    (tester) async {
      final repo = ProjectFake();
      await fixture.openPage(tester, repo);
      expect(delete, findsNothing);
      expect(
        find.text('To delete a project, select it here first.'),
        findsOneWidget,
      );
      await selectProject(tester, repo);
      expect(delete, findsOneWidget);
      expect(
        find.text(
          'Click Delete project to remove this project and its products.',
        ),
        findsOneWidget,
      );
      await askDelete(tester);
      expect(find.textContaining('and its 1 product?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(repo.projects.length, 2);
      expect(repo.entries.length, 3);
    },
  );

  testWidgets(
    'deletion counts the whole project despite search, removes all units and dates, and Undo restores exact rows',
    (tester) async {
      final repo = ProjectFake();
      repo.entries.addAll([
        BranchExpiryEntry(
          fixture.expiryEntry('4', 'p1', 'strip', unit: 'TABLET', qty: 3),
        ),
        BranchExpiryEntry({
          ...fixture.expiryEntry('5', 'p1', 'later', code: 'OTHER', qty: 7),
          'expiry_date': '2027-04-01',
        }),
      ]);
      final original = {for (final e in repo.entries) e.id: e.data};
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      final search = find.widgetWithText(
        TextField,
        'Search product, barcode or project',
      );
      await tester.enterText(search, 'Not in this project');
      await tester.pumpAndSettle();
      await askDelete(tester);
      expect(find.textContaining('and its 2 products?'), findsOneWidget);
      await approveDelete(tester);
      expect(repo.actions, ['delete_project']);
      expect(repo.payloads.single['id'], 'p1');
      expect(repo.entries.every((e) => e.sessionId == 'p2'), isTrue);
      expect(repo.projects.map((p) => p['id']), ['p2']);
      expect(delete, findsNothing);
      expect(restore, findsOneWidget);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete_project', 'restore_project']);
      expect({for (final e in repo.entries) e.id: e.data}, original);
      expect(repo.projects.length, 2);
      expect(restore, findsNothing);
    },
  );

  testWidgets(
    'empty projects can be deleted and restored without changing another project',
    (tester) async {
      final repo = ProjectFake()
        ..entries.removeWhere((e) => e.sessionId == 'p1');
      final original = repo.entries.toList();
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      await askDelete(tester);
      expect(find.textContaining('and its 0 products?'), findsOneWidget);
      await approveDelete(tester);
      expect(repo.entries, original);
      expect(restore, findsOneWidget);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(repo.entries, original);
      expect(repo.projects.length, 2);
    },
  );

  testWidgets(
    'Undo survives opening a fresh page, and confirmed months show neither delete nor Undo',
    (tester) async {
      final repo = ProjectFake();
      await repo.mutate('fixture', 1, 'delete_project', {
        'id': 'p1',
        'expected_updated_at': repo.projects.first['updated_at'],
      });
      await fixture.openPage(tester, repo);
      expect(restore, findsOneWidget);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(repo.projects.any((p) => p['id'] == 'p1'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      repo.confirmed = true;
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      expect(delete, findsNothing);
      expect(restore, findsNothing);
      expect(
        find.byKey(const ValueKey('expiry-project-delete-hint')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'an unavailable server capability never exposes an unsafe fallback deletion',
    (tester) async {
      final repo = ProjectFake()..ready = false;
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      expect(delete, findsNothing);
      expect(repo.actions, isEmpty);
    },
  );

  testWidgets(
    'failed deletion retains the project and requires refresh before another attempt',
    (tester) async {
      final repo = ProjectFake()..failAction = 'delete_project';
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      await askDelete(tester);
      await approveDelete(tester);
      expect(repo.actions, isEmpty);
      expect(repo.projects.length, 2);
      expect(tester.widget<OutlinedButton>(delete).onPressed, isNull);
      expect(find.textContaining('changed on another device'), findsOneWidget);
      await refreshProject(tester);
      expect(tester.widget<OutlinedButton>(delete).onPressed, isNotNull);
      await askDelete(tester);
      await approveDelete(tester);
      expect(repo.actions, ['delete_project']);
    },
  );

  testWidgets(
    'successful deletion with a failed read is never resent and reload recovers Undo',
    (tester) async {
      final repo = ProjectFake()..failReadAfterDelete = true;
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      await askDelete(tester);
      await approveDelete(tester);
      expect(repo.actions, ['delete_project']);
      expect(find.textContaining('The project was deleted'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(delete).onPressed, isNull);
      await refreshProject(tester);
      expect(restore, findsOneWidget);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete_project', 'restore_project']);
    },
  );

  testWidgets('historical trial deletes and restores only the selected month', (
    tester,
  ) async {
    final repo = ProjectFake();
    await fixture.openPage(tester, repo, initialMonth: DateTime(2026, 10));
    await selectProject(tester, repo);
    await askDelete(tester);
    await approveDelete(tester);
    expect(repo.payloads.single['month'], '2026-10-01');
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(repo.payloads.last['month'], '2026-10-01');
    expect(repo.confirmed, isFalse);
  });

  testWidgets(
    'Undo failures retain the deleted state until a fresh guarded retry',
    (tester) async {
      final repo = ProjectFake();
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      await askDelete(tester);
      await approveDelete(tester);
      repo.failAction = 'restore_project';
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete_project']);
      expect(repo.projects.any((p) => p['id'] == 'p1'), isFalse);
      expect(tester.widget<TextButton>(restore).onPressed, isNull);
      await refreshProject(tester);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete_project', 'restore_project']);
    },
  );

  testWidgets(
    'in-flight deletion disables the selector and prevents a second operation',
    (tester) async {
      final repo = ProjectFake()..gate = Completer<void>();
      await fixture.openPage(tester, repo);
      await selectProject(tester, repo);
      await askDelete(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete project'));
      await tester.pump();
      expect(tester.widget<OutlinedButton>(delete).onPressed, isNull);
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byType(DropdownButtonFormField<String>),
            )
            .onChanged,
        isNull,
      );
      expect(repo.actions, isEmpty);
      repo.gate!.complete();
      await tester.pumpAndSettle();
      expect(repo.actions, ['delete_project']);
    },
  );

  for (final size in [const Size(1440, 1000), const Size(390, 844)]) {
    testWidgets(
      'project controls and explicit confirmation fit ${size.width.toInt()}px',
      (tester) async {
        final repo = ProjectFake();
        await fixture.openPage(tester, repo, size: size);
        await selectProject(tester, repo);
        expect(delete.hitTestable(), findsOneWidget);
        await askDelete(tester);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(Overlay).first,
          matchesGoldenFile(
            'goldens/branch_near_expiry_delete_project_${size.width.toInt()}.png',
          ),
        );
        await approveDelete(tester);
        expect(restore, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
