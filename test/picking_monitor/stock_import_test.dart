import 'dart:async';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/picking_monitor_repository.dart';
import 'package:daily_order/presentation/store_dashboard/picking_monitor/stock_import_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Repository implements StockImportRepository {
  final actions = <String>[];
  final requests = <String>[];
  bool loseReply = false;
  late Map<String, dynamic> receipt;
  @override
  Future<Map<String, dynamic>> stockRequest(Map<String, dynamic> p) async {
    actions.add(p['p_action'] as String);
    if (actions.last == 'preview') {
      return {
        'day': '2026-12-17',
        'server_time': '2026-12-17T11:20:00Z',
        'revision': 'r1',
      };
    }
    requests.add(p['p_request_id'] as String);
    if (actions.last == 'status') return receipt;
    receipt = {
      'committed': true,
      'request_id': p['p_request_id'],
      'report_date': p['p_date'],
      'source_sha256': p['p_source_hash'],
      'rows': p['p_expected_rows'],
    };
    if (loseReply) throw TimeoutException('lost reply');
    return receipt;
  }
}

Future<void> _open(
  WidgetTester tester,
  _Repository repo, {
  String date = '2026-12-17',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<bool>(
              context: context,
              builder: (_) => StockImportDialog(
                repository: repo,
                choose: () async => {
                  'name': 'store.xlsx',
                  'fileTime': '${date}T10:10:00Z',
                  'products': 7234,
                  'count': 11270,
                  'batches': 9816,
                  'hash': 'a' * 64,
                  'rows': '[]',
                  'totals': ['1', '0', '0', '1'],
                },
              ),
            ),
            child: const Text('Show'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Show'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choose file'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Date and row count are automatic, no employee input; successful receipt closes dialog',
    (tester) async {
      final repo = _Repository();
      await _open(tester, repo);
      expect(find.text('11,270'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(repo.actions, ['preview']);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['preview', 'publish']);
      expect(find.byType(StockImportDialog), findsNothing);
    },
  );
  testWidgets('Stale file cannot be submitted and cancel has no writes', (
    tester,
  ) async {
    final repo = _Repository();
    await _open(tester, repo, date: '2026-12-16');
    expect(find.textContaining('fresh Main Virtual'), findsOneWidget);
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.actions, ['preview']);
  });
  testWidgets(
    'Lost response checks immutable receipt instead of republishing',
    (tester) async {
      final repo = _Repository()..loseReply = true;
      await _open(tester, repo);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(repo.actions, ['preview', 'publish', 'status']);
      expect(repo.requests.toSet(), hasLength(1));
      expect(find.byType(StockImportDialog), findsNothing);
    },
  );
  testWidgets('All shortages visible with import shortcut on compact screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(350, 580);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rows = stockShortages(
      const PostgrestException(
        message: 'Export stopped',
        code: 'PT409',
        details:
            '{"stock_shortages":[{"code":"P01","name":"First","required":4,"available":3,"short":1},{"code":"P02","name":"Second","required":2,"available":0,"short":2}]}',
      ),
    );
    expect(rows, hasLength(2));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: StockShortageDialog(rows: rows, canImport: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('First'), findsOneWidget);
    expect(find.textContaining('Second'), findsOneWidget);
    expect(find.text('Import latest stock'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
