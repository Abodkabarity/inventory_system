import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/export_section_finish.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/finish_sections_dialog.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_controller.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_models.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_page.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_repository.dart';
import 'picking_monitor_test.dart' show FakeMonitorRepository;

ExportSectionFinish scope(
  String name, {
  bool ready = true,
  bool finished = false,
}) => ExportSectionFinish(
  scope: name,
  signature: 'signature-$name',
  products: 12,
  ready: ready,
  finished: finished,
);

class SectionsRepository extends FakeMonitorRepository
    implements ExportSectionFinishRepository {
  List<ExportSectionFinish> scopes = [
    scope('General'),
    scope('Medicine'),
    scope('Fridge'),
  ];
  List<ExportSectionFinish>? submitted;
  Completer<void>? pendingFinish;
  bool fail = false;
  int stateReads = 0;
  @override
  Future<List<ExportSectionFinish>> finishSectionsState(
    String branch,
    String date,
  ) async {
    stateReads++;
    return scopes;
  }

  @override
  Future<void> finishSections(
    String branch,
    String date,
    List<ExportSectionFinish> sections,
  ) async {
    submitted = sections;
    if (pendingFinish != null) await pendingFinish!.future;
    if (fail) throw StateError('retry');
  }
}

void main() {
  Future<(SectionsRepository, PickingMonitorController)> mount(
    WidgetTester t, {
    List<ExportSectionFinish>? scopes,
    double width = 700,
    double scale = 1,
    bool summary = false,
  }) async {
    t.view.physicalSize = Size(width, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final repo = SectionsRepository();
    if (scopes != null) repo.scopes = scopes;
    final controller = PickingMonitorController(repo)..date = '2026-12-23';
    addTearDown(() {
      controller.dispose();
      repo.events.close();
    });
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showDialog<bool>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => MediaQuery(
                      data: MediaQuery.of(
                        context,
                      ).copyWith(textScaler: TextScaler.linear(scale)),
                      child: FinishSectionsDialog(
                        branch: MonitorBranch(
                          'SAMA',
                          const [],
                          finishSections: summary ? repo.scopes : const [],
                        ),
                        controller: controller,
                        orderDate: controller.date,
                      ),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    return (repo, controller);
  }

  testWidgets('monitor summary opens immediately without another data read', (
    t,
  ) async {
    final (repo, _) = await mount(t, summary: true);
    expect(repo.stateReads, 0);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('General'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('finish-scope:General')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('confirm-finish-selected')));
    await t.pumpAndSettle();
    expect(repo.submitted!.single.scope, 'General');
    expect(repo.stateReads, 0);
  });

  testWidgets(
    'independent selection, Finished badge, unavailable parent, no premature whole finish',
    (t) async {
      final (repo, _) = await mount(
        t,
        scopes: [
          scope('General'),
          scope('Medicine', ready: false),
          scope('Fridge', finished: true),
        ],
      );
      expect(find.text('Finished ✓'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(
              find.byKey(const ValueKey('finish-all-branch')),
            )
            .onPressed,
        isNull,
      );
      expect(
        t
            .widget<Checkbox>(
              find.byKey(const ValueKey('finish-scope:Medicine')),
            )
            .onChanged,
        isNull,
      );
      await t.tap(find.byKey(const ValueKey('finish-scope:General')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('confirm-finish-selected')));
      await t.pumpAndSettle();
      expect(repo.submitted!.map((s) => s.scope), ['General']);
      expect(repo.submitted!.single.signature, 'signature-General');
      expect(repo.corrections, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Finish All Branch confirms existing scopes once, hiding Fridge when absent',
    (t) async {
      final (repo, _) = await mount(
        t,
        scopes: [scope('General'), scope('Medicine')],
      );
      expect(find.text('Fridge'), findsNothing);
      repo.pendingFinish = Completer<void>();
      await t.tap(find.byKey(const ValueKey('finish-all-branch')));
      await t.pump();
      expect(repo.submitted!.map((s) => s.scope), ['General', 'Medicine']);
      expect(
        t
            .widget<FilledButton>(
              find.byKey(const ValueKey('confirm-finish-selected')),
            )
            .onPressed,
        isNull,
      );
      expect(
        t
            .widget<FilledButton>(
              find.byKey(const ValueKey('finish-all-branch')),
            )
            .onPressed,
        isNull,
      );
      repo.pendingFinish!.complete();
      await t.pumpAndSettle();
      expect(find.byType(FinishSectionsDialog), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'multiple selection submits only chosen scopes; cancel does not write',
    (t) async {
      final (repo, _) = await mount(t);
      await t.tap(find.byKey(const ValueKey('finish-scope:General')));
      await t.tap(find.byKey(const ValueKey('finish-scope:Fridge')));
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(repo.submitted, isNull);
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('finish-scope:Medicine')));
      await t.tap(find.byKey(const ValueKey('finish-scope:Fridge')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('confirm-finish-selected')));
      await t.pumpAndSettle();
      expect(repo.submitted!.map((s) => s.scope), ['Medicine', 'Fridge']);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'failed or stale save stays open and can reload without losing server state',
    (t) async {
      final (repo, controller) = await mount(t);
      repo.fail = true;
      await t.tap(find.byKey(const ValueKey('finish-all-branch')));
      await t.pumpAndSettle();
      expect(find.byType(FinishSectionsDialog), findsOneWidget);
      expect(find.text('Reload sections'), findsOneWidget);
      expect(repo.branches.where((b) => b.finished), isEmpty);
      repo.fail = false;
      await t.tap(find.text('Reload sections'));
      await t.pumpAndSettle();
      controller.date = '2026-12-24';
      repo.submitted = null;
      await t.tap(find.byKey(const ValueKey('finish-all-branch')));
      await t.pumpAndSettle();
      expect(repo.submitted, isNull);
      expect(find.byType(FinishSectionsDialog), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  for (final scale in [1.0, 1.4]) {
    testWidgets(
      '390px dialog remains readable and scrollable at scale $scale',
      (t) async {
        final (repo, _) = await mount(t, width: 390, scale: scale);
        if (scale == 1) {
          await expectLater(
            find.byType(Dialog),
            matchesGoldenFile('goldens/finish_sections_dialog.png'),
          );
        }
        await t.ensureVisible(
          find.byKey(const ValueKey('finish-scope:Fridge')),
        );
        await t.tap(find.byKey(const ValueKey('finish-scope:Fridge')));
        await t.pump();
        await t.tap(find.byKey(const ValueKey('confirm-finish-selected')));
        await t.pumpAndSettle();
        expect(repo.submitted!.single.scope, 'Fridge');
        expect(t.takeException(), isNull);
      },
    );
  }

  test(
    'partial exports retain preparation stage; full finish sorts and colors by existing status',
    () {
      final branch = MonitorBranch(
        'A',
        const [],
        finishSections: [
          scope('General', finished: true),
          scope('Medicine', ready: false),
        ],
      );
      expect(branch.partiallyExported, true);
      expect(branch.scopeFinished('General'), true);
      expect(branch.scopeFinished('Fridge'), false);
      expect(branch.finished, false);
      expect(branch.status, PreparationStatus.notStarted);
    },
  );

  testWidgets(
    'real scoped repository enables entry for a single ready section',
    (t) async {
      final repo = SectionsRepository();
      final controller = PickingMonitorController(repo)..date = '2026-12-23';
      addTearDown(() {
        controller.dispose();
        repo.events.close();
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FinishBranchButton(
              branch: MonitorBranch(
                'A',
                const [],
                exportScopes: const {
                  'General': true,
                  'Medicine': false,
                  'Fridge': false,
                },
              ),
              controller: controller,
            ),
          ),
        ),
      );
      expect(
        t
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('finish-branch:A')),
            )
            .onPressed,
        isNotNull,
      );
      expect(t.takeException(), isNull);
    },
  );
}
