import 'package:intl/intl.dart';

DateTime nowUae() {
  return DateTime.now().toUtc().add(const Duration(hours: 4));
}

DateTime todayUae() {
  final now = nowUae();
  return DateTime(now.year, now.month, now.day);
}

DateTime operationalDateUae({DateTime? at}) {
  final now = at == null ? nowUae() : at.toUtc().add(const Duration(hours: 4));
  final today = DateTime(now.year, now.month, now.day);
  if (now.hour >= 21) {
    return today.add(const Duration(days: 1));
  }
  return today;
}

String workCycleLabel(DateTime orderDate) {
  final close = DateTime(orderDate.year, orderDate.month, orderDate.day);
  final start = close.subtract(const Duration(days: 1));
  return '${DateFormat('dd MMM').format(start)} 9 PM – ${DateFormat('dd MMM').format(close)} 9 PM · UAE';
}

String ymd(DateTime date) {
  return DateFormat('yyyy-MM-dd').format(date);
}

String displayDate(DateTime date) {
  return DateFormat('dd-MM-yyyy').format(date);
}
