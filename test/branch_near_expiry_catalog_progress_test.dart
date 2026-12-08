import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:daily_order/data/repositories/branch_near_expiry_repository.dart';
import 'package:daily_order/domain/entities/branch_near_expiry.dart';
import 'package:daily_order/presentation/branch_near_expiry/branch_expiry_catalog_loading.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'branch_near_expiry_test.dart' as fixture;

http.Response json(Object value, {int status = 200}) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);
Map<String, Object> item(int i) => {
  'item_code': 'P$i',
  'item_name': 'Product $i',
  'status': 'active',
  'is_block': 'unchecked',
  'unit': 'BOX',
};
SupabaseClient clientFor(
  Future<http.Response> Function(http.Request) handler,
) => SupabaseClient(
  'https://test.supabase.co',
  'anon-test',
  httpClient: MockClient((request) async {
    final response = await handler(request);
    return http.Response.bytes(
      response.bodyBytes,
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }),
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

class LoadingFake extends fixture.ExpiryFake {
  final result = Completer<List<BranchExpiryProduct>>();
  void Function(BranchExpiryCatalogProgress)? progress;
  @override
  Future<List<BranchExpiryProduct>> catalog({
    void Function(BranchExpiryCatalogProgress)? onProgress,
  }) {
    progress = onProgress;
    onProgress?.call(
      const BranchExpiryCatalogProgress(loaded: 4000, total: 10000),
    );
    return result.future;
  }
}

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? 'C:/flutter';
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'Ahem': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final file = File(
        '$root/bin/cache/artifacts/material_fonts/${entry.value}',
      );
      if (file.existsSync()) {
        await (FontLoader(
          entry.key,
        )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });
  test(
    'catalogue percentage uses actual total and reaches 100 only after verification; cache avoids another download',
    () async {
      final offsets = <int>[];
      var metadataReads = 0;
      final states = <BranchExpiryCatalogProgress>[];
      final client = clientFor((request) async {
        if (request.url.path.endsWith('branch_near_expiry_catalog_info')) {
          metadataReads++;
          expect(states.where((s) => s.verified), isEmpty);
          return json({'revision': 'v1', 'total': 5001});
        }
        final offset = jsonDecode(request.body)['p_offset'] as int;
        expect(jsonDecode(request.body)['p_limit'], 4000);
        offsets.add(offset);
        return json([
          for (var i = offset; i < (offset + 4000).clamp(0, 5001); i++) item(i),
        ]);
      });
      addTearDown(client.dispose);
      final repo = SupabaseBranchNearExpiryRepository(client);
      expect(await repo.catalog(onProgress: states.add), hasLength(5001));
      expect(offsets, [0, 4000]);
      expect(metadataReads, 2);
      expect(
        states.map((s) => s.percent),
        containsAllInOrder([0, 79, 99, 99, 100]),
      );
      expect(states.where((s) => s.verified), hasLength(1));
      states.clear();
      expect(await repo.catalog(onProgress: states.add), hasLength(5001));
      expect(metadataReads, 3);
      expect(offsets, [0, 4000]);
      expect(states.last.percent, 100);
    },
  );

  test(
    'an incomplete download cannot publish 100 or become a complete cache',
    () async {
      final states = <BranchExpiryCatalogProgress>[];
      final client = clientFor((request) async {
        if (request.url.path.endsWith('branch_near_expiry_catalog_info')) {
          return json({'revision': 'v1', 'total': 6000});
        }
        final offset = jsonDecode(request.body)['p_offset'] as int;
        return json([
          for (var i = offset; i < (offset + 4000).clamp(0, 5001); i++) item(i),
        ]);
      });
      addTearDown(client.dispose);
      await expectLater(
        SupabaseBranchNearExpiryRepository(
          client,
        ).catalog(onProgress: states.add),
        throwsStateError,
      );
      expect(states.any((s) => s.verified || s.percent == 100), isFalse);
    },
  );

  test(
    'catalogue revision change restarts the download and concurrent callers share it',
    () async {
      final gate = Completer<void>();
      var reads = 0, batches = 0;
      final firstStates = <BranchExpiryCatalogProgress>[],
          secondStates = <BranchExpiryCatalogProgress>[];
      final client = clientFor((request) async {
        if (request.url.path.endsWith('branch_near_expiry_catalog_info')) {
          reads++;
          if (reads == 1) await gate.future;
          return json({'revision': reads == 1 ? 'v1' : 'v2', 'total': 2});
        }
        batches++;
        return json([item(0), item(1)]);
      });
      addTearDown(client.dispose);
      final repo = SupabaseBranchNearExpiryRepository(client);
      final one = repo.catalog(onProgress: firstStates.add);
      final two = repo.catalog(onProgress: secondStates.add);
      gate.complete();
      await Future.wait([one, two]);
      expect(reads, 4);
      expect(batches, 2);
      expect(firstStates.last.verified, isTrue);
      expect(secondStates.last.verified, isTrue);
      expect(firstStates.where((s) => s.verified), hasLength(1));
    },
  );

  test(
    'permission failures do not fall back to another catalogue path',
    () async {
      var calls = 0;
      final client = clientFor((request) async {
        calls++;
        return json({'code': '42501', 'message': 'Not allowed'}, status: 403);
      });
      addTearDown(client.dispose);
      await expectLater(
        SupabaseBranchNearExpiryRepository(client).catalog(),
        throwsA(isA<PostgrestException>()),
      );
      expect(calls, 1);
    },
  );

  for (final size in [const Size(1440, 1000), const Size(390, 844)]) {
    testWidgets(
      'initial product loading stays at the viewport center at ${size.width.toInt()}px',
      (tester) async {
        final repo = LoadingFake();
        await fixture.openPage(tester, repo, size: size, showBack: true);
        final loader = find.byKey(const ValueKey('expiry-page-loading'));
        final viewport = tester.getRect(
          find.byKey(const ValueKey('expiry-golden')),
        );
        final bounds = tester.getRect(loader);
        expect(bounds.center.dx, closeTo(viewport.center.dx, 1));
        expect(bounds.center.dy, closeTo(viewport.center.dy, 1));
        expect(bounds.width, lessThanOrEqualTo(560));
        expect(bounds.height, lessThan(100));
        expect(find.text('40%'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byKey(const ValueKey('expiry-golden')),
          matchesGoldenFile(
            'goldens/branch_near_expiry_loading_center_${size.width.toInt()}.png',
          ),
        );
        repo.progress!(
          const BranchExpiryCatalogProgress(loaded: 8000, total: 10000),
        );
        await tester.pumpAndSettle();
        expect(find.text('80%'), findsOneWidget);
        expect(
          tester.getRect(loader).center.dy,
          closeTo(viewport.center.dy, 1),
        );
        repo.result.complete(repo.products);
        await tester.pumpAndSettle();
        expect(loader, findsNothing);
      },
    );
  }

  testWidgets(
    'scan form shows real percentage and count until products finish loading',
    (tester) async {
      final repo = LoadingFake()..entries.clear();
      await fixture.openPage(tester, repo);
      await fixture.startNearCheck(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BranchExpiryCatalogLoading), findsOneWidget);
      expect(find.text('40%'), findsOneWidget);
      expect(find.textContaining('4,000 / 10,000'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .4,
      );
      repo.progress!(
        const BranchExpiryCatalogProgress(loaded: 8000, total: 10000),
      );
      await tester.pump();
      expect(find.text('80%'), findsOneWidget);
      repo.result.complete(repo.products);
      await tester.pumpAndSettle();
      expect(find.byType(BranchExpiryCatalogLoading), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('expiry-scan-product')),
            )
            .enabled,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
