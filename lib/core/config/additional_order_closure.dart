/// Temporary Store closure notice. Reopening requires restoring branch limits.
abstract final class AdditionalOrderClosure {
  static const title = 'Store Closed';
  static const closedDays = ['Wednesday', 'Thursday'];
  static const reopeningDate = 'Friday, 4 December 2026';
  static const message =
      'The Store is closed on Wednesday and Thursday. '
      'Additional orders will reopen on Friday, '
      '4 December 2026.';

  static bool isClosed(Object? limit) =>
      (limit is num ? limit : num.tryParse('$limit')) == 0;
}

class AdditionalOrdersClosedException implements Exception {
  const AdditionalOrdersClosedException();

  @override
  String toString() => AdditionalOrderClosure.message;
}
