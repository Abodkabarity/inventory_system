import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/data/mobile_order_local_data_source.dart';
import 'package:mobile_order_picking/data/mobile_order_remote_data_source.dart';
import 'package:mobile_order_picking/data/mobile_order_repository_impl.dart';
import 'package:mobile_order_picking/domain/entities.dart';
import 'package:mobile_order_picking/presentation/widgets/scanner_camera_error.dart';
import 'batch_pick_dialog_test.dart' show item;

class OrderRemote extends MobileOrderRemoteDataSource {
  OrderRemote()
    : super(SupabaseClient('https://example.supabase.co', 'test-key'));
  Object? error;
  @override
  Future<List<MobileOrderItem>> fetchBranchOrder({
    required String branch,
    required DateTime date,
  }) async {
    if (error != null) throw error!;
    return [item];
  }
}

class OrderCache extends MobileOrderLocalDataSource {
  bool failSave = false;
  int cacheReads = 0;
  @override
  Future<void> saveOrder({
    required String branch,
    required DateTime date,
    required List<MobileOrderItem> items,
  }) async {
    if (failSave) throw Exception('Storage full');
  }

  @override
  Future<List<MobileOrderItem>> loadOrder({
    required String branch,
    required DateTime date,
  }) async {
    cacheReads++;
    return [];
  }
}

void main() {
  test(
    'disk cache failure cannot replace a successful fresh order with stale or empty data',
    () async {
      final remote = OrderRemote();
      final local = OrderCache()..failSave = true;
      final repository = MobileOrderRepositoryImpl(remote, local);
      final rows = await repository.fetchBranchOrder(
        branch: 'TEST',
        date: item.movementDate,
      );
      expect(rows, [item]);
      expect(local.cacheReads, 0);
      await remote.client.dispose();
    },
  );
  test(
    'server authorization errors never fall back to cached orders',
    () async {
      final remote = OrderRemote()
        ..error = const PostgrestException(
          message: 'Access denied',
          code: '42501',
        );
      final local = OrderCache();
      final repository = MobileOrderRepositoryImpl(remote, local);
      await expectLater(
        repository.fetchBranchOrder(branch: 'TEST', date: item.movementDate),
        throwsA(isA<PostgrestException>()),
      );
      expect(local.cacheReads, 0);
      await remote.client.dispose();
    },
  );
  for (final code in [
    MobileScannerErrorCode.permissionDenied,
    MobileScannerErrorCode.genericError,
    MobileScannerErrorCode.unsupported,
  ]) {
    testWidgets(
      'camera $code shows actionable message, retry, and no technical exception',
      (tester) async {
        var retries = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: Colors.black,
              body: ScannerCameraError(code: code, onRetry: () => retries++),
            ),
          ),
        );
        await tester.tap(find.text('Retry camera'));
        expect(retries, 1);
        expect(find.textContaining('null object'), findsNothing);
        expect(find.textContaining('Barcode unreadable'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
