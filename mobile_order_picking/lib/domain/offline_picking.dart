import 'entities.dart';
import 'batch_pick.dart';

abstract interface class OfflinePicking {
  bool get offlineReady;
  num? offlineLimit(String itemCode);
  List<BatchAllocation> offlineBatchPlan(String itemCode);
  Future<Map<String, dynamic>?> resumeOffline();
  Future<void> prepareOffline(List<MobileOrderItem> items);
}
