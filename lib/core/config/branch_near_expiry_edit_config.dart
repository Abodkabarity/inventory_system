import 'package:flutter/foundation.dart';

/// Temporary local testing switch. Restore false after the branch review trial.
/// Confirmed months stay locked; creation/confirmation remain current-month only.
abstract final class BranchNearExpiryEditConfig {
  static const allowHistoricalEditing =
      kDebugMode &&
      bool.fromEnvironment(
        'BRANCH_NEAR_EXPIRY_EDIT_HISTORY',
        defaultValue: true,
      );
}
