import 'dart:async';
import 'dart:io';
import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:daily_order/domain/entities/branch_expiry_duplicate_draft.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_confirmation_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'branch_near_expiry_test.dart' as fixture;

class ReviewFake extends fixture.ExpiryFake {
  String? failAction;
  Completer<void>? gate;
  bool changeBeforeFailure = false,
      failReadAfterSave = false,
      _failNextRead = false;
  bool changeAfterReview = false;
  String? failReadAfterAction;
  @override
  Future<BranchExpirySnapshot> load(String branch, {DateTime? month}) async {
    if (_failNextRead) {
      _failNextRead = false;
      throw StateError('Could not load the latest entries.');
    }
    final original = await super.load(branch, month: month);
    return BranchExpirySnapshot({
      'backend_ready': true,
      'excel_import_ready': true,
      'month': original.month.toIso8601String(),
      'revision': revision,
      'total': entries.length,
      'confirmed_at': confirmed ? '2026-11-03T11:40:00Z' : null,
      'unresolved_duplicates': original.groups
          .where((g) => g.duplicate && !reviewed.contains(g.key))
          .length,
      'reviewed_keys': reviewed.toList(),
      'projects': projects,
    }, List.of(entries));
  }

  @override
  Future<void> mutate(
    String branch,
    int revision,
    String action,
    Map<String, dynamic> payload,
  ) async {
    if (action == 'import_excel' && gate != null) await gate!.future;
    if (action == failAction) {
      failAction = null;
      if (changeBeforeFailure) {
        entries[0] = BranchExpiryEntry({...entries[0].data, 'quantity': 9});
        this.revision++;
      }
      throw StateError(
        'These entries changed on another device. Reload current entries.',
      );
    }
    await super.mutate(branch, revision, action, payload);
    if (action == 'review' && changeAfterReview) {
      changeAfterReview = false;
      entries[0] = BranchExpiryEntry({...entries[0].data, 'quantity': 9});
      this.revision++;
    }
    if ((action == 'import_excel' && failReadAfterSave) ||
        action == failReadAfterAction) {
      failReadAfterSave = false;
      failReadAfterAction = null;
      _failNextRead = true;
    }
  }
}

ReviewFake repository({
  bool twoGroups = false,
  bool identical = false,
}) => ReviewFake()
  ..excelImportReady = true
  ..entries = [
    BranchExpiryEntry(fixture.expiryEntry('1', 'p1', 'duplicate', qty: 1)),
    BranchExpiryEntry(
      fixture.expiryEntry('2', 'p2', 'duplicate', qty: identical ? 1 : 2),
    ),
    if (twoGroups) ...[
      BranchExpiryEntry({
        ...fixture.expiryEntry('3', 'p1', 'later', qty: 4, code: '18-01-00081'),
        'expiry_date': '2027-04-01',
      }),
      BranchExpiryEntry({
        ...fixture.expiryEntry('4', 'p2', 'later', qty: 5, code: '18-01-00081'),
        'expiry_date': '2027-04-01',
      }),
    ],
  ];

Finder get review => find.byType(BranchExpiryConfirmationReview);
ReviewFake mixedUnits({bool twoGroups = false}) {
  final repo = repository(twoGroups: twoGroups);
  repo.products[0] = BranchExpiryProduct({
    'item_code': repo.entries.first.itemCode,
    'item_name': repo.entries.first.itemName,
    'unit': 'BOX',
    'subunit': 'STRIP',
    'subunit_count': 3,
  });
  repo.entries.add(
    BranchExpiryEntry(
      fixture.expiryEntry('strip-1', 'p1', 'strip', qty: 2, unit: 'STRIP'),
    ),
  );
  return repo;
}

Finder get confirm => find.byKey(const ValueKey('expiry-review-confirm'));
Future<void> open(
  WidgetTester tester,
  ReviewFake repo, {
  Size size = const Size(1920, 1080),
  DateTime? month,
}) async {
  await fixture.openPage(tester, repo, size: size, initialMonth: month);
  final button = find.byKey(
    ValueKey(month == null ? 'expiry-confirm' : 'expiry-review-duplicates'),
  );
  await Scrollable.ensureVisible(tester.element(button), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> submitReview(WidgetTester tester) async {
  await tester.tap(confirm);
  // Historical Save review has no locking step or second confirmation.
  if (tester.widget<BranchExpiryConfirmationReview>(review).lockMonth) {
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expiry-review-final-confirm')));
  }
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
    'final prompt warns about unresolved duplicates; Back to review performs no writes and preserves decisions',
    (tester) async {
      final repo = repository(twoGroups: true);
      await open(tester, repo);
      await press(tester, 'expiry-review-delete-1');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      final prompt = find.byKey(const ValueKey('expiry-review-final-prompt'));
      expect(prompt, findsOneWidget);
      expect(find.text('Duplicates are still present'), findsOneWidget);
      expect(find.textContaining('1 duplicate group remains'), findsOneWidget);
      expect(
        find.textContaining('stay separate in the Inventory report'),
        findsOneWidget,
      );
      expect(find.text('Confirm with duplicates'), findsOneWidget);
      expect(tester.widget<AlertDialog>(prompt).backgroundColor, Colors.white);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('expiry-review-final-confirm')),
            )
            .style!
            .foregroundColor!
            .resolve({}),
        Colors.white,
      );
      expect(repo.actions, isEmpty);
      await tester.tap(find.byKey(const ValueKey('expiry-review-back')));
      await tester.pumpAndSettle();
      expect(prompt, findsNothing);
      expect(review, findsOneWidget);
      expect(repo.actions, isEmpty);
      expect(repo.confirmed, isFalse);
      expect(repo.entries.map((e) => e.quantity), [1, 2, 4, 5]);
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-1')),
        findsNothing,
      );
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'review', 'confirm']);
      expect(repo.entries.map((e) => e.quantity), [2, 4, 5]);
    },
  );

  testWidgets(
    'explicit merge uses normal final confirmation; no write until accepted',
    (tester) async {
      final repo = repository();
      await open(tester, repo);
      await press(tester, 'expiry-review-merge-all');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('Confirm this month?'), findsOneWidget);
      expect(find.text('Confirm with duplicates'), findsNothing);
      expect(find.text('Confirm month'), findsNWidgets(2));
      expect(repo.actions, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('expiry-review-final-confirm')),
      );
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'confirm']);
      expect(repo.entries.single.quantity, 3);
    },
  );

  for (final size in [const Size(1920, 1080), const Size(390, 844)]) {
    testWidgets('duplicate final prompt fits ${size.width.toInt()}px', (
      tester,
    ) async {
      final repo = repository();
      await open(tester, repo, size: size);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('expiry-review-final-confirm')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('expiry-review-back')).hitTestable(),
        findsOneWidget,
      );
      expect(repo.actions, isEmpty);
      expect(tester.takeException(), null);
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile(
          'goldens/branch_near_expiry_final_prompt_${size.width.toInt()}.png',
        ),
      );
    });
  }

  testWidgets(
    'Confirm opens all duplicates without writing; cancel discards delete and merge decisions',
    (tester) async {
      final repo = repository(twoGroups: true);
      await open(tester, repo);
      expect(review, findsOneWidget);
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-2')),
        findsOneWidget,
      );
      expect(repo.actions, isEmpty);
      await press(tester, 'expiry-review-delete-2');
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-2')),
        findsNothing,
      );
      await press(tester, 'expiry-review-undo');
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-2')),
        findsOneWidget,
      );
      await press(tester, 'expiry-review-merge-all');
      expect(repo.actions, isEmpty);
      expect(find.textContaining('2 quantities to update'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(repo.entries.map((e) => e.quantity), [1, 2, 4, 5]);
      expect(repo.confirmed, isFalse);
    },
  );

  testWidgets(
    'remove identical keeps one copy and leaves differing quantities for manual review',
    (tester) async {
      final repo = repository(identical: true)
        ..entries.add(
          BranchExpiryEntry(
            fixture.expiryEntry('3', 'p2', 'duplicate', qty: 4),
          ),
        );
      await open(tester, repo);
      await press(tester, 'expiry-review-remove-identical');
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-2')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-3')),
        findsOneWidget,
      );
      expect(repo.actions, isEmpty);
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'review', 'confirm']);
      expect(repo.entries.map((e) => e.quantity), [1, 4]);
      expect((repo.payloads.first['changes'] as List).single['id'], '2');
      expect(repo.confirmed, isTrue);
      expect(review, findsNothing);
      expect(find.text('Confirmed · read only'), findsOneWidget);
      expect(find.byTooltip('Edit entry'), findsNothing);
    },
  );

  testWidgets(
    'delete beside a quantity removes only that source row on final confirmation',
    (tester) async {
      final repo = repository(twoGroups: true);
      await open(tester, repo);
      await press(tester, 'expiry-review-delete-1');
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'review', 'confirm']);
      final change = (repo.payloads.first['changes'] as List).single as Map;
      expect(change['id'], '1');
      expect(change['action'], 'delete');
      expect(change['expected_quantity'], 1);
      expect(change.containsKey('expected_updated_at'), isTrue);
      expect(repo.entries.map((e) => e.id), ['2', '3', '4']);
      expect(repo.entries.map((e) => e.quantity), [2, 4, 5]);
    },
  );

  testWidgets(
    'merge per product and merge all preview totals and save them in one guarded change batch',
    (tester) async {
      final repo = repository(twoGroups: true);
      await open(tester, repo);
      await press(tester, 'expiry-review-merge-1');
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('expiry-review-total-1')),
            )
            .data,
        '3 BOX',
      );
      expect(repo.actions, isEmpty);
      await press(tester, 'expiry-review-merge-all');
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('expiry-review-total-3')),
            )
            .data,
        '9 BOX',
      );
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'confirm']);
      expect(repo.entries.map((e) => e.quantity), [3, 9]);
      final changes = repo.payloads.first['changes'] as List;
      expect(changes.where((c) => c['action'] == 'update').length, 2);
      expect(changes.where((c) => c['action'] == 'delete').length, 2);
      expect(repo.payloads.first['source'], 'duplicate_confirmation_review');
      expect(repo.confirmed, isTrue);
    },
  );

  testWidgets(
    'keeping differing quantities unchanged requires final Confirm before review and lock',
    (tester) async {
      final repo = repository();
      await open(tester, repo);
      expect(repo.actions, isEmpty);
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['review', 'confirm']);
      expect(repo.entries.map((e) => e.quantity), [1, 2]);
      expect(repo.confirmed, isTrue);
    },
  );

  testWidgets(
    'failed stale write stops confirmation and requires fresh review, never repeats the old merge',
    (tester) async {
      final repo = repository()
        ..failAction = 'import_excel'
        ..changeBeforeFailure = true;
      await open(tester, repo);
      await press(tester, 'expiry-review-merge-all');
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, isEmpty);
      expect(repo.confirmed, isFalse);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(find.textContaining('changed on another device'), findsOneWidget);
      await tester.tap(find.text('Reload current entries'));
      await tester.pumpAndSettle();
      await press(tester, 'expiry-review-merge-all');
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('expiry-review-total-1')),
            )
            .data,
        '11 BOX',
      );
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'confirm']);
      expect(repo.entries.single.quantity, 11);
    },
  );

  testWidgets(
    'saved merge with failed read is not resent; reloading shows saved values before locking',
    (tester) async {
      final repo = repository()..failReadAfterSave = true;
      await open(tester, repo);
      await press(tester, 'expiry-review-merge-all');
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      expect(repo.confirmed, isFalse);
      expect(find.textContaining('Your changes were saved'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.text('Reload current entries'));
      await tester.pumpAndSettle();
      expect(find.text('No duplicate entries to review'), findsOneWidget);
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'confirm']);
      expect(repo.entries.single.quantity, 3);
    },
  );

  testWidgets(
    'failed final lock leaves month open and requires reload rather than blind retry',
    (tester) async {
      final repo = repository()..failAction = 'confirm';
      await open(tester, repo);
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['review']);
      expect(repo.confirmed, isFalse);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.text('Reload current entries'));
      await tester.pumpAndSettle();
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['review', 'confirm']);
      expect(repo.confirmed, isTrue);
    },
  );

  testWidgets('saving disables all actions and Escape until the final result', (
    tester,
  ) async {
    final repo = repository()..gate = Completer<void>();
    await open(tester, repo);
    await press(tester, 'expiry-review-merge-all');
    await submitReview(tester);
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('expiry-review-merge-all')),
          )
          .onPressed,
      isNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(review, findsOneWidget);
    expect(repo.actions, isEmpty);
    repo.gate!.complete();
    await tester.pumpAndSettle();
    expect(repo.actions, ['import_excel', 'confirm']);
  });

  testWidgets(
    'historical trial saves reviewed edits but never confirms or locks a historical month',
    (tester) async {
      final repo = repository();
      await open(tester, repo, month: DateTime(2026, 10));
      expect(find.text('Save review'), findsOneWidget);
      await press(tester, 'expiry-review-merge-all');
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel']);
      expect(repo.confirmed, isFalse);
      expect(repo.payloads.single['month'], '2026-10-01');
    },
  );

  test(
    'draft never merges different months, batches or units, and exact removal preserves different quantities',
    () async {
      final repo = repository(identical: true);
      repo.entries.addAll([
        BranchExpiryEntry({
          ...fixture.expiryEntry('3', 'p2', 'duplicate', qty: 5),
          'batch_number': 'OTHER',
        }),
        BranchExpiryEntry({
          ...fixture.expiryEntry('4', 'p2', 'strip', qty: 4, unit: 'STRIP'),
        }),
        BranchExpiryEntry({
          ...fixture.expiryEntry('5', 'p2', 'later', qty: 6),
          'expiry_date': '2027-03-01',
        }),
      ]);
      final draft = BranchExpiryDuplicateDraft(await repo.load('fixture'));
      draft.removeIdentical();
      expect(draft.entries.map((e) => e.id), ['1', '3', '4', '5']);
      draft.undo();
      draft.merge();
      expect(draft.entries.map((e) => e.quantity), [2, 5, 4, 6]);
      expect(repo.entries.map((e) => e.quantity), [1, 1, 5, 4, 6]);
      expect(draft.batches(4).every((b) => b.length <= 4), isTrue);
    },
  );

  testWidgets('a source change after recording review stops the final lock', (
    tester,
  ) async {
    final repo = repository()..changeAfterReview = true;
    await open(tester, repo);
    await submitReview(tester);
    await tester.pumpAndSettle();
    expect(repo.actions, ['review']);
    expect(repo.confirmed, isFalse);
    expect(
      find.textContaining('Entries changed on another device'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
  });

  testWidgets(
    'a confirmed month with a failed read is shown as confirmed and never resent',
    (tester) async {
      final repo = repository()..failReadAfterAction = 'confirm';
      await open(tester, repo);
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.confirmed, isTrue);
      expect(find.textContaining('The month was confirmed'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.text('Reload current entries'));
      await tester.pumpAndSettle();
      expect(review, findsNothing);
      expect(repo.actions, ['review', 'confirm']);
    },
  );

  testWidgets(
    'an empty draft explains why Confirm is disabled and Undo restores the removed row',
    (tester) async {
      final repo = repository();
      await open(tester, repo);
      await press(tester, 'expiry-review-delete-1');
      await press(tester, 'expiry-review-delete-2');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(
        find.textContaining('An empty month cannot be confirmed'),
        findsOneWidget,
      );
      await press(tester, 'expiry-review-undo');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      expect(repo.actions, isEmpty);
    },
  );

  testWidgets(
    'the confirmation header updates authoritative branch 71 formatting when metadata arrives',
    (tester) async {
      final previous = StoreBranchIdentityRegistry.groups.value;
      addTearDown(() => StoreBranchIdentityRegistry.groups.value = previous);
      StoreBranchIdentityRegistry.groups.value = {};
      await open(tester, repository());
      StoreBranchIdentityRegistry.groups.value = {'ASHAREJ BRANCH': '71'};
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: review,
          matching: find.textContaining('71 Asharej Branch'),
        ),
        findsOneWidget,
      );
    },
  );

  test(
    'large reviews keep each merge together inside the shared 4,000-row limit',
    () async {
      final repo = repository()
        ..entries = [
          for (var i = 0; i < 4400; i++)
            BranchExpiryEntry({
              ...fixture.expiryEntry('$i', 'p1', i < 2200 ? 'a' : 'b'),
              'expiry_date': i < 2200 ? '2027-03-01' : '2027-04-01',
            }),
        ];
      final draft = BranchExpiryDuplicateDraft(await repo.load('fixture'))
        ..merge();
      final batches = draft.batches(4000);
      expect(batches.map((b) => b.length), [2200, 2200]);
      for (final batch in batches) {
        expect(batch.where((c) => c['action'] == 'update').length, 1);
        expect(batch.where((c) => c['action'] == 'delete').length, 2199);
      }
    },
  );

  test(
    'content comparison accepts numeric serialization changes but detects project and quantity changes',
    () async {
      final row = (await repository().load('fixture')).entries.first;
      final original = BranchExpiryDuplicateDraft.fingerprint([row]);
      expect(
        BranchExpiryDuplicateDraft.fingerprint([
          BranchExpiryEntry({...row.data, 'quantity': 1.0}),
        ]),
        original,
      );
      expect(
        BranchExpiryDuplicateDraft.fingerprint([
          BranchExpiryEntry({...row.data, 'project_name': 'Another project'}),
        ]),
        isNot(original),
      );
      expect(
        BranchExpiryDuplicateDraft.fingerprint([
          BranchExpiryEntry({...row.data, 'quantity': 2}),
        ]),
        isNot(original),
      );
    },
  );

  testWidgets(
    'mixed units appear as one BOX quantity per project beside the product name with icon-only removal',
    (tester) async {
      final repo = mixedUnits();
      await open(tester, repo);
      final firstQuantity = find.byKey(
        const ValueKey('expiry-review-quantity-1'),
      );
      expect(tester.widget<SelectableText>(firstQuantity).data, '1.667 BOX');
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('expiry-review-quantity-2')),
            )
            .data,
        '2 BOX',
      );
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('expiry-review-total-1')),
            )
            .data,
        '3.667 BOX',
      );
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-strip-1')),
        findsNothing,
      );
      expect(
        find.descendant(of: review, matching: find.textContaining('STRIP')),
        findsNothing,
      );
      final name = find.descendant(
        of: review,
        matching: find.text(repo.entries.first.itemName),
      );
      expect(
        tester.getRect(firstQuantity).left,
        greaterThan(tester.getRect(name).right),
      );
      final remove = tester.widget<IconButton>(
        find.byKey(const ValueKey('expiry-review-delete-1')),
      );
      expect((remove.icon as Icon).icon, Icons.delete_outline);
      expect(remove.tooltip, contains('1.667 BOX'));
      expect(repo.actions, isEmpty);
      expect(repo.entries.map((e) => e.quantity), [1, 2, 2]);
    },
  );

  testWidgets(
    'explicit mixed-unit Merge saves one BOX row; Undo restores original projects and units',
    (tester) async {
      final repo = mixedUnits();
      await open(tester, repo);
      await press(tester, 'expiry-review-merge-all');
      expect(repo.actions, isEmpty);
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-2')),
        findsNothing,
      );
      expect(
        find.descendant(of: review, matching: find.text('3.667 BOX')),
        findsNWidgets(2),
      );
      await press(tester, 'expiry-review-undo');
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: review, matching: find.text('1.667 BOX')),
        findsOneWidget,
      );
      await press(tester, 'expiry-review-merge-all');
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'confirm']);
      expect(repo.entries.length, 1);
      expect(repo.entries.single.unit, 'BOX');
      expect(repo.entries.single.quantity, closeTo(3 + 2 / 3, .000001));
      final changes = repo.payloads.first['changes'] as List;
      expect(
        changes
            .where((c) => c['action'] == 'delete')
            .map((c) => c['id'])
            .toSet(),
        {'2', 'strip-1'},
      );
    },
  );

  test(
    'mixed-unit explicit merge stays atomic across the batch limit and never guesses missing conversion',
    () async {
      final repo = mixedUnits();
      final draft = BranchExpiryDuplicateDraft(await repo.load('fixture'));
      draft.merge(products: repo.products);
      expect(draft.entries.single.quantity, closeTo(3 + 2 / 3, .000001));
      expect(() => draft.batches(2), throwsStateError);
      expect(draft.batches(3).single.length, 3);
      final invalid = BranchExpiryDuplicateDraft(await repo.load('fixture'));
      invalid.merge(
        products: [
          BranchExpiryProduct({
            'item_code': repo.entries.first.itemCode,
            'unit': 'BOX',
            'subunit': 'STRIP',
            'subunit_count': 0,
          }),
        ],
      );
      expect(invalid.entries.map((e) => e.quantity), [3, 2]);
      expect(invalid.entries.map((e) => e.unit), ['BOX', 'STRIP']);
    },
  );

  testWidgets(
    'removing a displayed project BOX quantity removes all its units only for that product and expiry, and Undo restores them',
    (tester) async {
      final repo = mixedUnits();
      await open(tester, repo);
      await press(tester, 'expiry-review-delete-1');
      expect(
        find.byKey(const ValueKey('expiry-review-quantity-1')),
        findsNothing,
      );
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('expiry-review-total-1')),
            )
            .data,
        '2 BOX',
      );
      expect(repo.actions, isEmpty);
      await press(tester, 'expiry-review-undo');
      expect(
        find.descendant(of: review, matching: find.text('1.667 BOX')),
        findsOneWidget,
      );
      await press(tester, 'expiry-review-delete-1');
      await submitReview(tester);
      await tester.pumpAndSettle();
      expect(repo.actions, ['import_excel', 'confirm']);
      final changes = repo.payloads.first['changes'] as List;
      expect(changes.map((c) => c['id']).toSet(), {'1', 'strip-1'});
      expect(changes.every((c) => c['action'] == 'delete'), isTrue);
      expect(repo.entries.single.id, '2');
      expect(repo.entries.single.quantity, 2);
      expect(repo.entries.single.unit, 'BOX');
    },
  );

  testWidgets(
    'missing catalogue conversion never invents BOX quantities or displays STRIP amounts',
    (tester) async {
      final repo = mixedUnits();
      repo.products[0] = BranchExpiryProduct({
        'item_code': repo.entries.first.itemCode,
        'unit': 'BOX',
        'subunit': 'STRIP',
        'subunit_count': 0,
      });
      await open(tester, repo);
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(const ValueKey('expiry-review-total-1')),
            )
            .data,
        'BOX conversion unavailable',
      );
      expect(
        find.descendant(of: review, matching: find.textContaining('STRIP')),
        findsNothing,
      );
      expect(
        find.descendant(of: review, matching: find.text('2 BOX')),
        findsOneWidget,
      );
      expect(repo.actions, isEmpty);
    },
  );

  for (final size in [const Size(1920, 1080), const Size(390, 844)]) {
    testWidgets(
      'review comparison fits ${size.width.toInt()}px and uses three quarters of desktop width',
      (tester) async {
        await open(tester, mixedUnits(twoGroups: true), size: size);
        final surface = find.byKey(
          const ValueKey('expiry-confirm-review-surface'),
        );
        final rect = tester.getRect(surface);
        expect(
          rect.width,
          closeTo(size.width >= 1000 ? size.width * .75 : size.width - 32, 1),
        );
        expect(rect.height, lessThan(size.height));
        if (size.width >= 1000) {
          expect(
            tester
                .getSize(find.byKey(const ValueKey('expiry-review-project-1')))
                .height,
            lessThanOrEqualTo(56),
          );
          expect(
            tester
                .getSize(find.byKey(const ValueKey('expiry-review-product-1')))
                .height,
            lessThanOrEqualTo(120),
          );
        }
        expect(confirm.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(Overlay).first,
          matchesGoldenFile(
            'goldens/branch_near_expiry_confirmation_review_${size.width.toInt()}.png',
          ),
        );
      },
    );
  }
}
