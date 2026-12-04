/// Zero is a valid limit and prevents sending Additional requests.
abstract final class AdditionalOrderLimit {
  static const zeroLimitMessage = 'Maximum additional requests allowed: 0';

  static bool isZero(Object? limit) =>
      (limit is num ? limit : num.tryParse('$limit')) == 0;
}

class AdditionalOrderLimitException implements Exception {
  const AdditionalOrderLimitException();

  @override
  String toString() => AdditionalOrderLimit.zeroLimitMessage;
}
