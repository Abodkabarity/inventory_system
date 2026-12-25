class AdditionalDateClosure {
  const AdditionalDateClosure({
    required this.id,
    required this.firstDay,
    required this.lastDay,
    required this.message,
  });

  final String id;
  final DateTime firstDay;
  final DateTime lastDay;
  final String message;

  factory AdditionalDateClosure.fromJson(Map<String, dynamic> data) =>
      AdditionalDateClosure(
        id: data['id'] as String,
        firstDay: parseOrderDay(data['first_day']),
        lastDay: parseOrderDay(data['last_day']),
        message: data['message'] as String,
      );
}

class AdditionalDateClosures {
  const AdditionalDateClosures(this.currentOrderDay, this.closures);

  final DateTime currentOrderDay;
  final List<AdditionalDateClosure> closures;

  factory AdditionalDateClosures.fromJson(Map<String, dynamic> data) =>
      AdditionalDateClosures(
        parseOrderDay(data['current_order_day']),
        List.unmodifiable(
          (data['closures'] as List).map(
            (item) => AdditionalDateClosure.fromJson(
              Map<String, dynamic>.from(item as Map),
            ),
          ),
        ),
      );
}

DateTime orderDayDate(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

DateTime parseOrderDay(Object? value) {
  final raw = value as String;
  final parsed = orderDayDate(DateTime.parse(raw));
  if (orderDayKey(parsed) != raw) {
    throw const FormatException('Invalid order day');
  }
  return parsed;
}

String orderDayKey(DateTime date) =>
    orderDayDate(date).toIso8601String().split('T').first;
