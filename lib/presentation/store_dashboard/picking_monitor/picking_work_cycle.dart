import 'package:intl/intl.dart';

/// Order dates name the closing day: 27 Nov 21:00–28 Nov 21:00 is order 28 Nov.
/// Dubai has a fixed UTC+4 offset. Device timezone must not select another cycle.
class PickingWorkCycle {
  final DateTime startUtc, endUtc;
  final String orderDate;
  const PickingWorkCycle._(this.startUtc, this.endUtc, this.orderDate);
  factory PickingWorkCycle.at(DateTime instant) {
    final local = instant.toUtc().add(const Duration(hours: 4));
    final day = DateTime.utc(local.year, local.month, local.day);
    final closingDay = local.hour >= 21
        ? day.add(const Duration(days: 1))
        : day;
    return PickingWorkCycle.forOrderDate(
      DateFormat('yyyy-MM-dd').format(closingDay),
    );
  }
  factory PickingWorkCycle.forOrderDate(String date) {
    final day = DateTime.parse('${date}T00:00:00Z');
    final end = DateTime.utc(day.year, day.month, day.day, 17);
    return PickingWorkCycle._(end.subtract(const Duration(days: 1)), end, date);
  }
  String get label =>
      '${DateFormat('dd MMM').format(startUtc.add(const Duration(hours: 4)))} 9 PM – '
      '${DateFormat('dd MMM').format(endUtc.add(const Duration(hours: 4)))} 9 PM · UAE';
}
