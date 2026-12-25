import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';
import 'blind_verification_test.dart' show Gateway;

class DelayedMetadataGateway extends Gateway {
  bool delayDirectory = false, delayHeartbeat = false;
  final entered = Completer<void>(), release = Completer<void>();
  // Releasing the offline preparer can change readiness at the same line version.
  @override
  String get preparationVersion => 'lines:${preparedQty ?? countLimit}';
  void directory(bool complete) {
    branches = [
      {
        'branch': 'SAMA',
        'sections': [
          {
            'category': 'General',
            'phase': 'working',
            'verifier': '1025',
            'preparation_complete': complete,
            'preparation_version': preparationVersion,
          },
        ],
      },
    ];
  }

  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> params) async {
    if ((delayDirectory && name == 'mobile_verify_directory') ||
        (delayHeartbeat && params['p_action'] == 'heartbeat')) {
      calls.add({'name': name, ...params});
      final snapshot = jsonDecode(
        jsonEncode(
          name == 'mobile_verify_directory'
              ? {'movement_date': '2026-12-10', 'branches': branches}
              : {'phase': 'working', ...comparison},
        ),
      );
      entered.complete();
      await release.future;
      return snapshot;
    }
    return super.rpc(name, params);
  }
}

class UploadedMetadataGateway extends DelayedMetadataGateway {
  bool uploaded = false;
  @override
  String get preparationVersion => '${super.preparationVersion}:$uploaded';
  @override
  Map<String, dynamic> get comparison => {
    ...super.comparison,
    if (!preparationComplete)
      'prepared_counts': uploaded ? {'P1': preparedQty} : <String, num>{},
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<VerificationController> early(DelayedMetadataGateway g) async {
    final c = VerificationController(g, '2026-12-10');
    await c.start();
    await c.acquire('SAMA', 'General', '1025');
    addTearDown(() {
      c.dispose();
      g.events.close();
    });
    return c;
  }

  Future<void> rejectsLower(VerificationController c) async {
    var warnings = 0;
    expect(
      await c.record(
        c.products.first,
        '0001',
        1,
        reviewShort: (r) async {
          warnings++;
          expect(r.expected, 2);
          expect(r.total, 1);
          return true;
        },
      ),
      false,
    );
    expect(warnings, 1);
    expect(c.counts, isEmpty);
  }

  test(
    'older directory cannot hide completed preparation learned from heartbeat',
    () async {
      final g = DelayedMetadataGateway()
        ..preparationComplete = false
        ..preparedQty = 2
        ..countLimit = 4;
      g.directory(false);
      final c = await early(g);
      g.delayDirectory = true;
      final old = c.refresh();
      await g.entered.future;
      g.preparationComplete = true;
      await c.heartbeat();
      expect(c.preparationComplete, true);
      g.release.complete();
      await old;
      expect(c.preparationComplete, true);
      expect(c.workspace!['prepared_counts']['P1'], 2);
      final before = g.calls.length;
      g.offline = true;
      await rejectsLower(c);
      expect(g.calls.length, before);
    },
  );
  test(
    'older heartbeat cannot clear final preparation learned from directory',
    () async {
      final g = DelayedMetadataGateway()
        ..preparationComplete = false
        ..preparedQty = 2
        ..countLimit = 4;
      g.directory(false);
      final c = await early(g);
      g.delayHeartbeat = true;
      final old = c.heartbeat();
      await g.entered.future;
      g.preparationComplete = true;
      g.directory(true);
      await c.refresh();
      expect(c.preparationComplete, true);
      g.release.complete();
      await old;
      expect(c.preparationComplete, true);
      expect(c.workspace!['prepared_counts']['P1'], 2);
      await rejectsLower(c);
    },
  );
  test(
    'same-claim resume adopts completed metadata before a count can save',
    () async {
      final g = DelayedMetadataGateway()
        ..preparationComplete = false
        ..preparedQty = 2
        ..countLimit = 4;
      final c = await early(g);
      final token = c.claim;
      g.preparationComplete = true;
      await c.resumeClaim();
      expect(c.claim, token);
      expect(c.preparationComplete, true);
      await rejectsLower(c);
    },
  );
  test(
    'reopening preparation keeps an already uploaded product reference protected',
    () async {
      final g = DelayedMetadataGateway()
        ..preparationComplete = false
        ..preparedQty = 2
        ..countLimit = 4;
      final c = await early(g);
      g.preparationComplete = true;
      await c.heartbeat();
      expect(c.preparationComplete, true);
      g.preparationComplete = false;
      g.directory(false);
      await c.refresh();
      expect(c.preparationComplete, false);
      expect(
        await c.record(
          c.products.first,
          '0001',
          1,
          reviewShort: (_) async => false,
        ),
        false,
      );
      expect(c.counts, isEmpty);
      expect(
        await c.record(
          c.products.first,
          '0001',
          2,
          reviewShort: (_) async => false,
        ),
        true,
      );
      g.preparationComplete = true;
      await c.heartbeat();
      var warnings = 0;
      expect(
        await c.record(
          c.products.first,
          '0001',
          1,
          replace: true,
          reviewShort: (_) async {
            warnings++;
            return false;
          },
        ),
        false,
      );
      expect(warnings, 1);
      expect(c.quantity('P1'), 2);
    },
  );
  test(
    'an old ready heartbeat cannot undo a newer server early-finish refusal',
    () async {
      final g = DelayedMetadataGateway()
        ..preparedQty = 2
        ..countLimit = 4;
      final c = await early(g);
      g.delayHeartbeat = true;
      final old = c.heartbeat();
      await g.entered.future;
      g.rejectEarlyFinish = true;
      await expectLater(c.synchronize(), throwsA(isA<PostgrestException>()));
      expect(c.preparationComplete, false);
      g.release.complete();
      await old;
      expect(c.preparationComplete, false);
      expect(c.uncertain, false);
    },
  );
  test(
    'uploaded product checks lower and higher quantities before the whole section completes',
    () async {
      final g = UploadedMetadataGateway()
        ..preparationComplete = false
        ..preparedQty = 100
        ..countLimit = 100;
      final c = await early(g);
      g.uploaded = true;
      g.directory(false);
      await c.refresh();
      expect(c.preparationComplete, false);
      expect(c.workspace!['prepared_counts'], {'P1': 100});
      final before = g.calls.length;
      g.offline = true;
      var warned = 0;
      expect(
        await c.record(
          c.products.first,
          '0001',
          3,
          reviewShort: (r) async {
            warned++;
            expect(r.expected, 100);
            return true;
          },
        ),
        false,
      );
      expect(warned, 1);
      expect(c.counts, isEmpty);
      expect(
        await c.record(
          c.products.first,
          '0001',
          100,
          reviewShort: (_) async => false,
        ),
        true,
      );
      expect(
        await c.record(
          c.products.first,
          '0001',
          3,
          replace: true,
          reviewShort: (_) async => false,
        ),
        false,
      );
      expect(c.quantity('P1'), 100);
      expect(g.calls.length, before);
      final unuploaded = c.products[1];
      await expectLater(
        c.record(
          unuploaded,
          '0002',
          3,
          reviewShort: (_) async {
            fail('No quantity comparison before preparation upload.');
          },
        ),
        throwsA(
          isA<VerificationCountError>().having(
            (e) => e.message,
            'message',
            VerificationController.productNotUploaded,
          ),
        ),
      );
      expect(c.counts.any((r) => r['item_code'] == 'P2'), false);
    },
  );
}
