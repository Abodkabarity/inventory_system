@TestOn('browser')
library;

import 'dart:convert';
import 'dart:ui_web' as ui_web;
import 'package:daily_order/presentation/orders/widgets/branch_stock_check_page.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LedgerPicker extends FilePicker {
  LedgerPicker(String csv) : bytes = Uint8List.fromList(utf8.encode(csv));
  final Uint8List bytes;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    PlatformFile(name: 'ledger.csv', size: bytes.length, bytes: bytes),
  ]);
}

Map<String, dynamic> task(
  String id, {
  num? system,
  num actual = 7,
  bool submitted = false,
}) => {
  'id': id,
  'batch_id': 'batch',
  'title': 'Mobile actual check',
  'source': 'inventory',
  'branch_name': 'SAMA',
  'item_code': id,
  'item_name': 'Product $id',
  'system_qty': system,
  'actual_qty': actual,
  'status': submitted ? 'submitted' : 'pending',
  'sent_at': '2026-12-01T08:00:00Z',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var rows = <Map<String, dynamic>>[];
  final writes = <String, Map<String, dynamic>>{};
  late FilePicker previousPicker;
  setUpAll(() async {
    FilePicker.platform = LedgerPicker('');
    ui_web.TestEnvironment.setUp(
      const ui_web.TestEnvironment(
        ignorePlatformMessages: true,
        forceTestFonts: false,
        disableFontFallbacks: true,
        keepSemanticsDisabledOnUpdate: true,
        defaultToTestUrlStrategy: true,
      ),
    );
    final fontBytes = await http.get(Uri.base.resolve('/canvaskit/roboto.ttf'));
    final font = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(fontBytes.bodyBytes)));
    await font.load();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://test.supabase.co',
      anonKey: 'test',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        Object result = [];
        if (request.url.path.endsWith('/stock_check_tasks')) {
          if (request.method == 'PATCH') {
            final id = request.url.queryParameters['id']!.replaceFirst(
              'eq.',
              '',
            );
            final payload = Map<String, dynamic>.from(jsonDecode(request.body));
            writes[id] = payload;
            rows.firstWhere((row) => row['id'] == id).addAll(payload);
          } else {
            result = rows;
          }
        }
        return http.Response(
          jsonEncode(result),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());
  setUp(() {
    previousPicker = FilePicker.platform;
    writes.clear();
  });
  tearDown(() {
    FilePicker.platform = previousPicker;
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: BranchStockCheckPage(branchName: 'SAMA')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mobile actual check').first);
    await tester.pumpAndSettle();
    expect(find.text('Import STK Ledger'), findsOneWidget);
  }

  Future<void> waitFor(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
    }
    expect(
      condition(),
      true,
      reason: 'Import did not reach the expected stage',
    );
  }

  Future<void> finish(WidgetTester tester) async {
    await waitFor(
      tester,
      () => find.text('Import STK Ledger').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), null);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets(
    'mobile Actual alone never prompts or blocks matched/missing System Qty; Actual including zero is preserved',
    (tester) async {
      rows = [task('A'), task('B', actual: 0), task('C', actual: 2)];
      FilePicker.platform = LedgerPicker(
        'Branch,Item Code,Item Name,Actual Qty\r\nSAMA,A,Product A,9\r\nSAMA,B,Product B,5\r\nOther,C,Product C,99\r\n',
      );
      await open(tester);
      await tester.tap(find.text('Import STK Ledger'));
      await waitFor(
        tester,
        () =>
            writes.length == 3 ||
            find.text('System Qty already entered').evaluate().isNotEmpty,
      );
      expect(find.text('System Qty already entered'), findsNothing);
      expect(writes['A']?['system_qty'], 9);
      expect(writes['B']?['system_qty'], 5);
      expect(writes['C']?['system_qty'], 0);
      expect(writes['A']?['actual_qty'], 7);
      expect(writes['B']?['actual_qty'], 0);
      expect(writes['C']?['actual_qty'], 2);
      expect(writes.values.any((write) => write.containsKey('status')), false);
      await finish(tester);
    },
  );

  testWidgets(
    'fill empty only protects existing System zero and missing-file System but fills Actual-only rows',
    (tester) async {
      rows = [task('A', system: 0), task('B'), task('C', system: 6)];
      FilePicker.platform = LedgerPicker(
        'Branch,Item Code,Item Name,Actual Qty\r\nSAMA,A,Product A,9\r\nSAMA,B,Product B,5\r\n',
      );
      await open(tester);
      await tester.tap(find.text('Import STK Ledger'));
      await waitFor(
        tester,
        () => find.text('System Qty already entered').evaluate().isNotEmpty,
      );
      expect(
        find.textContaining('2 item(s) already have System Qty'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Actual Qty entered in the app stays unchanged.'),
        findsOneWidget,
      );
      final red = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Overwrite existing'),
      );
      expect(red.style!.foregroundColor!.resolve({}), Colors.white);
      await tester.tap(find.text('Fill empty only'));
      await waitFor(tester, () => writes.containsKey('B'));
      expect(writes.keys, ['B']);
      expect(writes['B']?['system_qty'], 5);
      expect(writes['B']?['actual_qty'], 7);
      expect(rows[0]['system_qty'], 0);
      expect(rows[2]['system_qty'], 6);
      await finish(tester);
    },
  );

  testWidgets(
    'overwrite needs a second confirmation, both red buttons are white, and only System Qty changes',
    (tester) async {
      rows = [task('A', system: 0)];
      FilePicker.platform = LedgerPicker(
        'Branch,Item Code,Item Name,Actual Qty\r\nSAMA,A,Product A,9\r\n',
      );
      await open(tester);
      await tester.tap(find.text('Import STK Ledger'));
      await waitFor(
        tester,
        () => find.text('Overwrite existing').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Overwrite existing'));
      // The import indicator keeps animating behind this confirmation dialog.
      await tester.pump(const Duration(milliseconds: 350));
      expect(writes, isEmpty);
      final red = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Confirm overwrite'),
      );
      expect(red.style!.foregroundColor!.resolve({}), Colors.white);
      await tester.tap(find.text('Confirm overwrite'));
      await waitFor(tester, () => writes.containsKey('A'));
      expect(writes['A']?['system_qty'], 9);
      expect(writes['A']?['actual_qty'], 7);
      await finish(tester);
    },
  );

  testWidgets(
    'submitted rows remain protected and cancelling leaves all quantities unchanged',
    (tester) async {
      rows = [task('A', submitted: true)];
      FilePicker.platform = LedgerPicker(
        'Branch,Item Code,Item Name,Actual Qty\r\nSAMA,A,Product A,9\r\n',
      );
      await open(tester);
      await tester.tap(find.text('Import STK Ledger'));
      await waitFor(
        tester,
        () => find.text('System Qty already entered').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Cancel import'));
      await finish(tester);
      expect(writes, isEmpty);
      expect(rows.single['system_qty'], null);
      expect(rows.single['actual_qty'], 7);
      expect(rows.single['status'], 'submitted');
    },
  );
}
