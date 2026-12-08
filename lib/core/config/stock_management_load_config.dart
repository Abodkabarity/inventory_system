import 'data_batch_config.dart';

/// Shared bulk-loading policy for Overview, MRN, MRN CD and Near Expiry.
abstract final class StockManagementLoadConfig {
  static const batchSize = DataBatchConfig.batchSize;
}
