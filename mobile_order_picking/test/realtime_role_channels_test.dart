import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mobile_order_picking/data/mobile_order_remote_data_source.dart';
import 'package:mobile_order_picking/verification/verification_controller.dart';

class RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'preparation and verification share one socket without closing each other, retries recover',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sockets = <WebSocket>[];
        bool stopping = false;
        var rejectFirst = true, prepareJoins = 0;
        final topics = <String>[];
        final requests = server.listen((request) async {
          if (!WebSocketTransformer.isUpgradeRequest(request)) {
            request.response.statusCode = 404;
            await request.response.close();
            return;
          }
          final ws = await WebSocketTransformer.upgrade(request);
          sockets.add(ws);
          ws.listen((raw) {
            if (stopping) return;
            final decoded = jsonDecode(raw as String);
            final msg = decoded is List
                ? {
                    'join_ref': decoded[0],
                    'ref': decoded[1],
                    'topic': decoded[2],
                    'event': decoded[3],
                    'payload': decoded[4],
                  }
                : Map<String, dynamic>.from(decoded as Map);
            final topic = msg['topic'] as String, event = msg['event'];
            if (event == 'access_token') return;
            Map<String, dynamic> response = {};
            String status = 'ok';
            if (event == 'phx_join') {
              topics.add(topic);
              if (topic.startsWith('realtime:mobile-pick-live:')) {
                prepareJoins++;
                if (rejectFirst) {
                  rejectFirst = false;
                  status = 'error';
                  response = {'reason': 'temporary join failure'};
                }
              }
              if (status == 'ok') {
                final filters =
                    (msg['payload']['config']['postgres_changes'] as List? ??
                    []);
                response = {
                  'postgres_changes': [
                    for (var i = 0; i < filters.length; i++)
                      {
                        ...Map<String, dynamic>.from(filters[i] as Map),
                        'id': i + 1,
                      },
                  ],
                };
              }
            }
            final reply = {
              'topic': topic,
              'event': 'phx_reply',
              'ref': msg['ref'],
              'join_ref': msg['join_ref'],
              'payload': {'status': status, 'response': response},
            };
            ws.add(
              jsonEncode(
                decoded is List
                    ? [
                        reply['join_ref'],
                        reply['ref'],
                        reply['topic'],
                        reply['event'],
                        reply['payload'],
                      ]
                    : reply,
              ),
            );
          });
        });
        final client = SupabaseClient(
          'http://127.0.0.1:${server.port}',
          'test-key',
        );
        final payload = base64Url
            .encode(
              utf8.encode(
                jsonEncode({
                  'sub': 'local-test',
                  'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                }),
              ),
            )
            .replaceAll('=', '');
        await client.auth.recoverSession(
          jsonEncode({
            'access_token': 'eyJhbGciOiJIUzI1NiJ9.$payload.local-test',
            'token_type': 'bearer',
            'expires_in': 3600,
            'refresh_token': 'local-test',
            'user': {
              'id': 'local-test',
              'app_metadata': {},
              'user_metadata': {},
              'aud': 'authenticated',
              'created_at': '2026-12-11',
            },
          }),
        );
        final remote = MobileOrderRemoteDataSource(client);
        final states = <bool?>[];
        final ready = Completer<void>();
        final preparer = remote.watchBranches(DateTime(2026, 12, 11)).listen((
          e,
        ) {
          if (e.connected != null) states.add(e.connected);
          if (e.connected == true && !ready.isCompleted) ready.complete();
        });
        try {
          await ready.future.timeout(const Duration(seconds: 12));
          expect(states, contains(false));
          expect(states.last, true);
          expect(prepareJoins, greaterThanOrEqualTo(2));
          final checkpoint = states.length;
          final verifier = SupabaseVerificationGateway(client);
          // Local fake Auth is sent only to this loopback server. Both subscriptions
          // use their production role topics, filters and actual SDK implementation.
          final stream = verifier.watch('2026-12-11');
          final verified = Completer<void>();
          final sub = stream.listen((_) {
            if (!verified.isCompleted) verified.complete();
          });
          await verified.future.timeout(const Duration(seconds: 5));
          expect(topics, contains('realtime:mobile-verify-live:2026-12-11'));
          expect(states.skip(checkpoint).contains(false), isFalse);
          await sub.cancel();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(states.last, true);
        } finally {
          stopping = true;
          await preparer.cancel();
          await client.dispose();
          for (final ws in sockets) {
            await ws.close();
          }
          await requests.cancel();
          await server.close(force: true);
        }
      }, RealHttp());
    },
  );
}
