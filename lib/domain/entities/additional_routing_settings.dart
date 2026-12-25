import 'dart:convert';

enum AdditionalRoutingMode { approval, direct, windows, closed }

class AdditionalTimeWindow {
  const AdditionalTimeWindow(this.start, this.end);
  final int start;
  final int end;
  Map<String, dynamic> toJson() => {'start': start, 'end': end};
}

class AdditionalDayRule {
  AdditionalDayRule(
    this.day,
    this.mode, [
    List<AdditionalTimeWindow> windows = const [],
    List<AdditionalTimeWindow> closedWindows = const [],
    this.closedMessage = '',
  ]) : windows = List.unmodifiable(windows),
       closedWindows = List.unmodifiable(closedWindows);

  final int day;
  final AdditionalRoutingMode mode;
  final List<AdditionalTimeWindow> windows;
  final List<AdditionalTimeWindow> closedWindows;
  final String closedMessage;
  bool get hasClosures =>
      mode == AdditionalRoutingMode.closed || closedWindows.isNotEmpty;
  String? closureAt(int minute) =>
      mode == AdditionalRoutingMode.closed ||
          closedWindows.any((w) => minute >= w.start && minute < w.end)
      ? closedMessage.trim()
      : null;
  static const names = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  String get name => names[day - 1];
  bool directAt(int minute) =>
      closureAt(minute) == null &&
      (mode == AdditionalRoutingMode.direct ||
          mode == AdditionalRoutingMode.windows &&
              windows.any((w) => minute >= w.start && minute < w.end));

  String get summary => switch (mode) {
    AdditionalRoutingMode.approval => 'Inventory approval all day',
    AdditionalRoutingMode.direct => 'Direct to Store all day',
    AdditionalRoutingMode.closed => 'Closed all day',
    AdditionalRoutingMode.windows => 'Direct to Store during selected hours',
  };

  String? get error {
    if (day < 1 || day > 7) return 'Choose a valid day.';
    if (mode != AdditionalRoutingMode.windows && windows.isNotEmpty) {
      return 'Remove time windows from the all-day rule.';
    }
    if (mode == AdditionalRoutingMode.windows && windows.isEmpty) {
      return 'Add at least one direct-to-Store period.';
    }
    if (mode == AdditionalRoutingMode.closed && closedWindows.isNotEmpty) {
      return 'A closed day does not need closing hours.';
    }
    if (hasClosures &&
        (closedMessage.trim().isEmpty ||
            closedMessage.trim().runes.length > 240)) {
      return 'Enter a branch message of 1 to 240 characters.';
    }
    return _windowError(windows) ?? _windowError(closedWindows);
  }

  static String? _windowError(List<AdditionalTimeWindow> periods) {
    if (periods.length > 8) return 'Use up to 8 periods of each type.';
    final sorted = [...periods]..sort((a, b) => a.start.compareTo(b.start));
    for (var i = 0; i < sorted.length; i++) {
      final w = sorted[i];
      if (w.start < 0 || w.end > 1440 || w.start >= w.end) {
        return 'End time must be after start time. Split overnight periods across two days.';
      }
      if (i > 0 && w.start < sorted[i - 1].end) {
        return 'Time windows must not overlap.';
      }
    }
    return null;
  }

  AdditionalDayRule forDay(int value) =>
      AdditionalDayRule(value, mode, windows, closedWindows, closedMessage);
  Map<String, dynamic> toJson() => {
    'day': day,
    'mode': mode.name,
    'windows': windows.map((w) => w.toJson()).toList(),
    'closed_windows': closedWindows.map((w) => w.toJson()).toList(),
    'closed_message': hasClosures ? closedMessage.trim() : '',
  };
  static List<AdditionalTimeWindow> _parseWindows(Object? raw) =>
      (raw as List? ?? const [])
          .map((w) => AdditionalTimeWindow(w['start'] as int, w['end'] as int))
          .toList();
  factory AdditionalDayRule.fromJson(Map<String, dynamic> json) =>
      AdditionalDayRule(
        json['day'] as int,
        AdditionalRoutingMode.values.byName(json['mode'] as String),
        _parseWindows(json['windows']),
        _parseWindows(json['closed_windows']),
        json['closed_message'] as String? ?? '',
      );
}

String minuteLabel(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

enum AdditionalCycleOutcome { approval, direct, closed }

class AdditionalCyclePeriod {
  const AdditionalCyclePeriod(this.start, this.end, this.outcome, this.message);

  // Negative minutes represent the previous evening in this order cycle.
  final int start, end;
  final AdditionalCycleOutcome outcome;
  final String? message;
}

class AdditionalRoutingSettings {
  AdditionalRoutingSettings({
    required this.revision,
    required List<AdditionalDayRule> days,
    this.updatedAt,
    this.updatedBy,
  }) : days = List.unmodifiable(days);
  final int revision;
  final List<AdditionalDayRule> days;
  final DateTime? updatedAt;
  final String? updatedBy;
  String? get error {
    if (days.length != 7 || days.map((d) => d.day).toSet().length != 7) {
      return 'The schedule must include all seven days.';
    }
    for (final day in days) {
      if (day.error != null) return '${day.name}: ${day.error}';
    }
    return null;
  }

  List<Map<String, dynamic>> get schedule =>
      days.map((d) => d.toJson()).toList();
  bool sameSchedule(AdditionalRoutingSettings other) =>
      jsonEncode(schedule) == jsonEncode(other.schedule);
  AdditionalRoutingSettings withDay(AdditionalDayRule day) =>
      AdditionalRoutingSettings(
        revision: revision,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        days: days.map((d) => d.day == day.day ? day : d).toList(),
      );
  static const cycleStart = 21 * 60;
  static const storeStart = 17 * 60;
  static const _dayLength = 24 * 60;

  AdditionalRoutingSettings withWeekdayCycle() {
    var result = this;
    for (final day in days) {
      if (day.day > DateTime.friday ||
          day.mode == AdditionalRoutingMode.closed) {
        continue;
      }
      result = result.withDay(
        AdditionalDayRule(
          day.day,
          AdditionalRoutingMode.windows,
          const [AdditionalTimeWindow(storeStart, cycleStart)],
          day.closedWindows,
          day.closedMessage,
        ),
      );
    }
    return result;
  }

  /// Returns actual outcomes for the 9 PM to 9 PM cycle that ends on [day].
  /// A matching outcome on either side of midnight is shown as one period.
  List<AdditionalCyclePeriod> cyclePeriods(int day) {
    final previous = days.firstWhere(
      (rule) => rule.day == (day == 1 ? 7 : day - 1),
    );
    final current = days.firstWhere((rule) => rule.day == day);
    final periods = <AdditionalCyclePeriod>[];
    for (final (rule, offset, start, end) in [
      (previous, -_dayLength, cycleStart, _dayLength),
      (current, 0, 0, cycleStart),
    ]) {
      final boundaries = {start, end};
      for (final window in [...rule.windows, ...rule.closedWindows]) {
        if (window.start > start && window.start < end) {
          boundaries.add(window.start);
        }
        if (window.end > start && window.end < end) boundaries.add(window.end);
      }
      final minutes = boundaries.toList()..sort();
      for (var i = 0; i < minutes.length - 1; i++) {
        final minute = minutes[i];
        final message = rule.closureAt(minute);
        final outcome = message != null
            ? AdditionalCycleOutcome.closed
            : rule.directAt(minute)
            ? AdditionalCycleOutcome.direct
            : AdditionalCycleOutcome.approval;
        final next = AdditionalCyclePeriod(
          minute + offset,
          minutes[i + 1] + offset,
          outcome,
          message,
        );
        if (periods.isNotEmpty &&
            periods.last.outcome == next.outcome &&
            periods.last.message == next.message) {
          final last = periods.removeLast();
          periods.add(
            AdditionalCyclePeriod(last.start, next.end, outcome, message),
          );
        } else {
          periods.add(next);
        }
      }
    }
    return List.unmodifiable(periods);
  }

  bool directAt(DateTime instant, {bool nonFormulary = false}) {
    if (nonFormulary) return false;
    final dubai = instant.toUtc().add(const Duration(hours: 4));
    return days
        .firstWhere((d) => d.day == dubai.weekday)
        .directAt(dubai.hour * 60 + dubai.minute);
  }

  factory AdditionalRoutingSettings.fromJson(Map<String, dynamic> json) {
    if (json['timezone'] != 'Asia/Dubai') {
      throw const FormatException('Unsupported schedule timezone');
    }
    final result = AdditionalRoutingSettings(
      revision: json['revision'] as int,
      days:
          (json['schedule'] as List)
              .map(
                (d) => AdditionalDayRule.fromJson(Map<String, dynamic>.from(d)),
              )
              .toList()
            ..sort((a, b) => a.day.compareTo(b.day)),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? ''),
      updatedBy: json['updated_by_name'] as String?,
    );
    if (result.error != null) throw FormatException(result.error!);
    return result;
  }
}
