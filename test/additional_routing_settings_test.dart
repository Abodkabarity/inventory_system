import 'dart:convert';
import 'package:daily_order/domain/entities/additional_routing_settings.dart';
import 'package:daily_order/data/repositories/additional_routing_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> routingFixture({int revision = 1}) => {
  'revision': revision,
  'timezone': 'Asia/Dubai',
  'updated_at': '2026-12-24T08:00:00Z',
  'updated_by_name': null,
  'schedule': List.generate(
    7,
    (i) => {
      'day': i + 1,
      'mode': i == 5
          ? 'direct'
          : i == 6
          ? 'approval'
          : 'windows',
      'windows': i < 5
          ? [
              {'start': 1020, 'end': 1200},
            ]
          : [],
    },
  ),
};

void main() {
  test('cycle merges across midnight and keeps distinct closing messages', () {
    final settings = AdditionalRoutingSettings.fromJson(routingFixture())
        .withWeekdayCycle()
        .withDay(
          AdditionalDayRule(7, AdditionalRoutingMode.approval, const [], const [
            AdditionalTimeWindow(1380, 1440),
          ], 'Sunday closure'),
        )
        .withDay(
          AdditionalDayRule(
            1,
            AdditionalRoutingMode.windows,
            const [AdditionalTimeWindow(1020, 1260)],
            const [AdditionalTimeWindow(0, 60)],
            'Monday closure',
          ),
        );
    final monday = settings.cyclePeriods(1);
    expect(monday.map((p) => (p.start, p.end, p.outcome, p.message)), [
      (-180, -60, AdditionalCycleOutcome.approval, null),
      (-60, 0, AdditionalCycleOutcome.closed, 'Sunday closure'),
      (0, 60, AdditionalCycleOutcome.closed, 'Monday closure'),
      (60, 1020, AdditionalCycleOutcome.approval, null),
      (1020, 1260, AdditionalCycleOutcome.direct, null),
    ]);
    expect(settings.cyclePeriods(2).map((p) => (p.start, p.end)), [
      (-180, 1020),
      (1020, 1260),
    ]);
  });

  test('default schedule matches all minutes of the week in UAE time', () {
    final settings = AdditionalRoutingSettings.fromJson(routingFixture());
    for (var day = 1; day <= 7; day++) {
      for (var minute = 0; minute < 1440; minute++) {
        final instant = DateTime.utc(
          2026,
          12,
          21,
        ).add(Duration(days: day - 1, minutes: minute - 240));
        expect(
          settings.directAt(instant),
          day == 6 || (day <= 5 && minute >= 1020 && minute < 1200),
          reason: '$day/$minute',
        );
      }
    }
  });
  test('NON FORMULARY always needs approval', () {
    final settings = AdditionalRoutingSettings.fromJson(routingFixture());
    expect(
      settings.directAt(
        DateTime.parse('2026-12-26T18:00:00+04:00'),
        nonFormulary: true,
      ),
      isFalse,
    );
  });
  test('custom Sunday windows, end exclusivity and midnight', () {
    final settings = AdditionalRoutingSettings.fromJson(routingFixture())
        .withDay(
          AdditionalDayRule(7, AdditionalRoutingMode.windows, const [
            AdditionalTimeWindow(0, 120),
            AdditionalTimeWindow(1200, 1440),
          ]),
        );
    expect(
      settings.directAt(DateTime.parse('2026-12-27T00:00:00+04:00')),
      isTrue,
    );
    expect(
      settings.directAt(DateTime.parse('2026-12-27T01:59:59+04:00')),
      isTrue,
    );
    expect(
      settings.directAt(DateTime.parse('2026-12-27T02:00:00+04:00')),
      isFalse,
    );
    expect(
      settings.directAt(DateTime.parse('2026-12-27T23:59:59+04:00')),
      isTrue,
    );
    expect(
      settings.directAt(DateTime.parse('2026-12-28T00:00:00+04:00')),
      isFalse,
    );
  });
  test('rejects overlapping, overnight, empty and out-of-range windows', () {
    for (final windows in <List<AdditionalTimeWindow>>[
      [],
      [
        const AdditionalTimeWindow(60, 180),
        const AdditionalTimeWindow(120, 240),
      ],
      [const AdditionalTimeWindow(1200, 60)],
      [const AdditionalTimeWindow(60, 60)],
      [const AdditionalTimeWindow(-1, 120)],
      [const AdditionalTimeWindow(0, 1441)],
      List.generate(9, (i) => AdditionalTimeWindow(i * 2, i * 2 + 1)),
    ]) {
      expect(
        AdditionalDayRule(1, AdditionalRoutingMode.windows, windows).error,
        isNotNull,
      );
    }
    expect(
      AdditionalDayRule(1, AdditionalRoutingMode.windows, const [
        AdditionalTimeWindow(60, 120),
        AdditionalTimeWindow(120, 180),
      ]).error,
      isNull,
    );
  });
  test('invalid server responses never become default settings', () {
    final missing = routingFixture();
    (missing['schedule'] as List).removeLast();
    expect(
      () => AdditionalRoutingSettings.fromJson(missing),
      throwsFormatException,
    );
    expect(
      () => AdditionalRoutingSettings.fromJson({
        ...routingFixture(),
        'timezone': 'UTC',
      }),
      throwsFormatException,
    );
    final duplicate = routingFixture();
    duplicate['schedule'][6]['day'] = 6;
    expect(
      () => AdditionalRoutingSettings.fromJson(duplicate),
      throwsFormatException,
    );
  });
  test('editing a copied day does not mutate the saved schedule', () {
    final original = AdditionalRoutingSettings.fromJson(routingFixture());
    final edited = original.withDay(original.days[5].forDay(7));
    expect(original.days[6].mode, AdditionalRoutingMode.approval);
    expect(edited.days[6].mode, AdditionalRoutingMode.direct);
    expect(edited.sameSchedule(original), isFalse);
    expect(() => original.days.clear(), throwsUnsupportedError);
  });
  test(
    'repository uses exact read/save RPC and carries expected revision',
    () async {
      final calls = <http.Request>[];
      final client = SupabaseClient(
        'https://routing.invalid',
        'test-key',
        httpClient: MockClient((request) async {
          calls.add(request);
          return http.Response(
            jsonEncode(routingFixture(revision: calls.length)),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final repo = SupabaseAdditionalRoutingRepository(client);
      final first = await repo.load();
      final next = await repo.save(first);
      expect(calls.map((r) => r.url.path), [
        '/rest/v1/rpc/get_additional_routing_settings',
        '/rest/v1/rpc/save_additional_routing_settings',
      ]);
      final body = jsonDecode(calls.last.body);
      expect(body['p_expected_revision'], 1);
      expect(body['p_schedule'], first.schedule);
      expect(next.revision, 2);
    },
  );
  test(
    'repository preserves a server conflict and never retries a write',
    () async {
      var calls = 0;
      final client = SupabaseClient(
        'https://routing.invalid',
        'test-key',
        httpClient: MockClient((request) async {
          calls++;
          return http.Response(
            jsonEncode({'code': 'PT409', 'message': 'Schedule changed'}),
            409,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      await expectLater(
        SupabaseAdditionalRoutingRepository(
          client,
        ).save(AdditionalRoutingSettings.fromJson(routingFixture())),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', 'PT409'),
        ),
      );
      expect(calls, 1);
    },
  );
}
