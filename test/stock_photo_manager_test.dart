// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:daily_order/data/datasources/remote/stock_product_image_service.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/stock_photo_manager.dart';
import 'package:daily_order/presentation/inventory_dashboard/widgets/stock_product_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Picker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    for (final i in allowMultiple ? [1, 2, 3, 4] : [5])
      PlatformFile(
        name: '$i.png',
        size: i == 4 ? 10485761 : 1,
        bytes: Uint8List.fromList([i]),
      ),
  ]);
}

String url(int i) =>
    'https://rzvxjkbraufqbfhvftcy.supabase.co/storage/v1/object/sign/stock-product-images/QA/${i.toString() * 64}.png?token=test';
Map<String, dynamic> response(List<int> items, {String outcome = 'ok'}) => {
  'sku': 'QA',
  'images': items.map(url).toList(),
  'outcome': outcome,
  'status': items.isEmpty ? 'not_found' : 'found',
};

Future<void> fixture(int i) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final accent = [
    Colors.blue,
    Colors.teal,
    Colors.deepOrange,
    Colors.purple,
    Colors.amber,
    Colors.cyan,
  ][i];
  final paint = Paint();
  void rect(double x, double y, double w, double h, Color c, [double r = 0]) =>
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
        paint..color = c,
      );
  rect(62, 418, 236, 16, const Color(0x11000000), 8);
  rect(110, 48, 140, 66, const Color(0xFF23385B), 9);
  for (int n = 0; n < 20; n++) {
    rect(116 + n * 6.5, 54, 2, 45, Colors.white24);
  }
  rect(76, 108, 208, 310, const Color(0xFFDFE4EB), 40);
  rect(84, 110, 190, 301, Colors.white, 36);
  rect(76, 172, 208, 190, accent);
  rect(98, 218, 104, 12, Colors.white);
  rect(98, 242, 160, 8, Colors.white70);
  rect(98, 258, 144, 8, Colors.white70);
  rect(98, 318, 70, 6, Colors.white60);
  final picture = recorder.endRecording();
  final bitmap = await picture.toImage(360, 500);
  picture.dispose();
  PaintingBinding.instance.imageCache.putIfAbsent(
    NetworkImage(
      url(i),
      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
    ),
    () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: bitmap))),
  );
}

Future<void> _capture(WidgetTester tester, String filename) async {
  if (!const bool.fromEnvironment('CAPTURE_GALLERY')) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('outputs/overview_product_gallery/$filename.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    final fonts =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final font = File('$fonts/${entry.value}');
      if (await font.exists()) {
        final loader = FontLoader(entry.key)
          ..addFont(
            Future.value(ByteData.sublistView(await font.readAsBytes())),
          );
        await loader.load();
      }
    }
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('rejects foreign SKUs and stale cache responses after edits', () async {
    final old = Completer<Map<String, dynamic>>();
    final started = Completer<void>();
    final service = StockProductImageService(
      lookup: (_) {
        started.complete();
        return old.future;
      },
      transport: (sku, action, order, target, bytes) async => response([2, 1]),
    );
    final read = service.gallery('QA');
    await started.future;
    await expectLater(
      service.manage('QA', PhotoAction.delete, [
        url(1).replaceFirst('/QA/', '/B/'),
      ], 0),
      throwsStateError,
    );
    await service.manage('QA', PhotoAction.primary, [url(1), url(2)], 1);
    old.complete(response([1, 2]));
    expect(await read, [url(2), url(1)]);
    expect(await service.resolve('QA'), url(2));
  });
  test(
    'Supabase wire format isolates replace headers from add and primary',
    () async {
      final calls = <http.Request>[];
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          calls.add(request);
          return http.Response(
            jsonEncode(response([1, 2])),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final service = StockProductImageService.forClient(client);
      final photos = [url(1), url(2)];
      final bytes = Uint8List.fromList([255, 216, 255, 0]);
      await service.manage('QA', PhotoAction.replace, photos, 1, bytes: bytes);
      await service.manage('QA', PhotoAction.add, photos, 0, bytes: bytes);
      await service.manage('QA', PhotoAction.primary, photos, 1);
      expect(calls.length, 3);
      expect(calls.first.url.path, '/functions/v1/stock-product-gallery');
      expect(calls.first.headers['x-replace-image'], '2' * 64);
      expect(
        calls.first.headers['x-gallery-order'],
        ['1' * 64, '2' * 64].join(','),
      );
      expect(calls.first.headers['content-type'], 'application/octet-stream');
      expect(calls.first.bodyBytes, bytes);
      expect(calls[1].headers['x-replace-image'], isNull);
      expect(calls.last.headers['x-replace-image'], isNull);
      expect(jsonDecode(calls.last.body), {
        'sku': 'QA',
        'action': 'primary',
        'target': '2' * 64,
        'expected': ['1' * 64, '2' * 64],
      });
    },
  );

  for (final narrow in [false, true]) {
    testWidgets('Inventory gallery from product header, narrow=$narrow', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = narrow
          ? const Size(360, 740)
          : const Size(1100, 720);
      addTearDown(tester.view.reset);
      FilePicker.platform = _Picker();
      final items = <int>[];
      final service = StockProductImageService(
        lookup: (_) async => response(items),
        transport: (sku, action, order, target, bytes) async {
          expect(sku, 'QA');
          if (target != null) {
            expect(order, items.map((i) => i.toString() * 64));
          }
          final index = target == null ? -1 : order.indexOf(target);
          switch (action) {
            case PhotoAction.refresh:
              break;
            case PhotoAction.add:
              items.add(bytes!.single);
            case PhotoAction.replace:
              items[index] = bytes!.single;
            case PhotoAction.primary:
              items.insert(0, items.removeAt(index));
            case PhotoAction.delete:
              items.removeAt(index);
          }
          return response(items);
        },
      );
      await tester.runAsync(() async {
        for (int i = 1; i <= 5; i++) {
          await fixture(i);
        }
      });
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('capture'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(
                ctx,
              ).copyWith(textScaler: TextScaler.linear(narrow ? 1.35 : 1)),
              child: child!,
            ),
            home: Scaffold(
              backgroundColor: const Color(0xFF243E63),
              body: Center(
                child: StockPhotoAccess(
                  service: service,
                  name: 'Daily vitamin tablets · 60 count',
                  child: StockProductImage(
                    sku: 'QA',
                    resolve: service.resolve,
                    resolveGallery: service.gallery,
                    uploadImage: service.addImage,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(find.text('Add photos'));
      await tap(find.text('Add photos').last);
      expect(items, [1, 2, 3]);
      expect(find.textContaining('1 failed'), findsOneWidget);
      await tap(find.byKey(const ValueKey('photo-1')));
      if (!narrow) await _capture(tester, 'secondary');
      await tap(find.text('Set as primary'));
      expect(items, [2, 1, 3]);
      if (narrow) {
        await tester.drag(find.text('Photo 1 of 3'), const Offset(0, 450));
        await tester.pumpAndSettle();
      }
      await _capture(tester, narrow ? 'mobile' : 'desktop');
      await tap(find.text('Replace photo'));
      expect(items, [5, 1, 3]);
      await tap(find.text('Delete'));
      await tap(find.text('Cancel'));
      expect(items, [5, 1, 3]);
      await tap(find.text('Delete'));
      await tap(find.text('Delete photo'));
      expect(items, [1, 3]);
      await tap(find.byTooltip('Close photos'));
      await tap(find.byKey(const ValueKey('enlarge-product-image')));
      expect(find.text('Photo 1 of 2'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tap(find.text('Delete'));
        await tap(find.text('Delete photo'));
      }
      expect(items, isEmpty);
      await tap(find.byTooltip('Close photos'));
      expect(find.text('Add photos'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
