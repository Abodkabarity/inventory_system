@TestOn('browser')
library;

import 'dart:async';

import 'package:daily_order/domain/repositories/inventory_repository.dart';
import 'package:daily_order/presentation/inventory_dashboard/bloc/inventory_bloc.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/inventory_branch_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _branch = 'Fixture East';
const _date = '2026-12-16';

class _Repository implements InventoryRepository {
  final requests = <(String, String)>[];
  final results = <Completer<void>>[];

  @override
  Future<void> submitBranchOrder({
    required String runDate,
    required String branch,
  }) {
    requests.add((runDate, branch));
    final result = Completer<void>();
    results.add(result);
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('PT409 is visible and a retry can complete the selected branch', (
    tester,
  ) async {
    final repo = _Repository();
    final bloc = InventoryBloc(repo)..runDate = _date;
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: const InventoryBranchGrid(
              branches: [_branch, 'Fixture West'],
              submitted: [],
              submittedBranchTimes: {},
              submitEndHours: {},
              editsCount: {},
              runDate: _date,
              additionalTodayBranchCount: {},
              selectedBranch: null,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text(_branch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit Order'));
    await tester.pump();
    expect(repo.requests, [(_date, _branch)]);
    expect(find.text('Submitting...'), findsOneWidget);

    const rejection =
        'Saved changes have changed. Review them again before submitting.';
    repo.results.single.completeError(
      const PostgrestException(message: rejection, code: 'PT409'),
    );
    await tester.pumpAndSettle();
    expect(find.text(rejection), findsOneWidget);
    expect(find.text('Submitting...'), findsNothing);
    expect(bloc.state.submittedBranches, isEmpty);

    await tester.tap(find.text('Submit Order'));
    await tester.pump();
    expect(repo.requests, [(_date, _branch), (_date, _branch)]);
    repo.results.last.complete();
    await tester.pumpAndSettle();
    expect(find.text('Submit Branch Order?'), findsNothing);
    expect(bloc.state.submittedBranches, [_branch]);
  });
}
