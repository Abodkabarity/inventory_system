import 'package:supabase_flutter/supabase_flutter.dart';

import 'entities.dart';
import 'batch_pick.dart';
import 'picking_live.dart';
import 'transfer_export.dart';

abstract class MobileOrderRepository {
  Future<List<TransferExportRow>> fetchTransferExport({
    required String branch,
    required DateTime date,
    required PickCategory category,
  });
  Stream<PickingLiveUpdate> watchBranches(DateTime date);
  Future<void> setBranchPresence(
    String? branch,
    DateTime date,
    String pickerName,
  );
  Future<CategoryLease> acquireCategory({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  });
  Future<CategoryLease> renewCategory();
  Future<void> releaseCategory();
  Future<void> reconcileBatch({
    required String lineId,
    required int revision,
    required String transferReference,
    required String ledgerHash,
  });
  Future<BatchWorkspace> batchAction({
    required String action,
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
    required String itemCode,
    num? qty,
    int revision = 0,
    String? barcode,
    bool returned = false,
    List<BatchAllocation>? missingBatches,
  });
  Future<Map<String, BatchPick>> loadBatchPicks({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required String pickerName,
  });
  Session? get currentSession;

  Future<void> ensureAllowedUser();

  Future<void> signIn({required String email, required String password});

  Future<void> signOut();

  Future<List<BranchOption>> fetchBranchesForDate(DateTime date);

  Future<List<String>> loadPickerNames(DateTime date);

  Future<void> savePickerName(DateTime date, String name);

  Future<List<MobileOrderItem>> fetchBranchOrder({
    required String branch,
    required DateTime date,
  });

  Future<Map<String, PickedItem>> loadPicked({
    required String branch,
    required DateTime date,
    required PickCategory category,
  });

  Future<void> savePicked({
    required String branch,
    required DateTime date,
    required PickCategory category,
    required Map<String, PickedItem> picked,
  });

  Future<void> submitPickedItems({
    required String branch,
    required DateTime date,
    required String pickerName,
    required PickCategory category,
    required List<MobileOrderItem> items,
    required Map<String, PickedItem> picked,
  });
}
