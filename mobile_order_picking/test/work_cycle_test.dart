import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/core/date_utils_uae.dart';

void main() {
  test(
    'Dubai 9 PM boundary, midnight and year rollover keep one order date per cycle',
    () {
      DateTime at(String s) => operationalDateUae(at: DateTime.parse(s));
      expect(ymd(at('2026-11-27T16:59:59Z')), '2026-11-27');
      expect(ymd(at('2026-11-27T17:00:00Z')), '2026-11-28');
      expect(ymd(at('2026-11-27T20:00:00Z')), '2026-11-28');
      expect(ymd(at('2026-11-28T04:00:00Z')), '2026-11-28');
      expect(ymd(at('2026-11-28T17:00:00Z')), '2026-11-29');
      expect(ymd(at('2026-12-31T21:00:00+04:00')), '2027-01-01');
      expect(
        workCycleLabel(DateTime(2026, 11, 28)),
        '27 Nov 9 PM – 28 Nov 9 PM · UAE',
      );
    },
  );
}
