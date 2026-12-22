import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_order_picking/updates/android_updates.dart';
import 'package:mobile_order_picking/updates/update_checkpoint.dart';
import 'package:shared_preferences/shared_preferences.dart';

const installedDevice = UpdateDevice('example.store', '1.0.14', 15, 36, [
  'x86_64',
]);
final digest = List.filled(64, 'a').join();
final signer = List.filled(64, 'b').join();

Map<String, dynamic> metadata({
  int code = 16,
  int minimum = 1,
  bool force = false,
}) => {
  'version_code': code,
  'version_name': '1.0.15',
  'minimum_supported_version_code': minimum,
  'apk_file_size': 70000000,
  'apk_sha256': digest,
  'signer_sha256': signer,
  'apk_storage_path': 'example.store/$code/$digest.apk',
  'release_notes': 'Release notes',
  'force_update': force,
};

class FakeUpdateSource implements UpdateSource {
  @override
  String? account = 'employee';
  @override
  bool get signedIn => account != null;
  @override
  Stream<void> get sessionChanges => const Stream.empty();
  @override
  Uri get origin => Uri.parse('https://example.invalid');
  Future<AndroidRelease?> Function()? next;
  AndroidRelease? available;
  int checks = 0, urls = 0;
  @override
  Future<AndroidRelease?> latest(UpdateDevice device) async {
    checks++;
    return next == null ? available : next!();
  }

  @override
  Future<Uri> downloadUrl(AndroidRelease release) async {
    urls++;
    return origin.resolve(
      '/storage/v1/object/sign/app-updates/${release.path}?token=test',
    );
  }
}

class FakeUpdatePlatform implements UpdatePlatform {
  Object? fault;
  bool allowed = true, expireFirst = false;
  int downloads = 0, installs = 0, permissions = 0, cancellations = 0;
  int deviceReads = 0;
  String status = 'idle';
  Completer<void>? pause;
  @override
  Future<UpdateDevice> device() async {
    deviceReads++;
    return deviceInfo;
  }

  final deviceInfo = installedDevice;
  @override
  Future<void> download(AndroidRelease release, Uri url, Uri origin) async {
    downloads++;
    if (expireFirst && downloads == 1) {
      throw PlatformException(code: 'url_expired');
    }
    if (fault != null) throw fault!;
    await pause?.future;
  }

  @override
  Future<int> progress() async => 40000;
  @override
  Future<void> cancel() async {
    cancellations++;
    pause?.completeError(PlatformException(code: 'cancelled'));
  }

  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> permission() async {
    permissions++;
  }

  @override
  Future<void> install(AndroidRelease release) async {
    installs++;
  }

  @override
  Future<String> installState() async => status;
}

void main() {
  late SharedPreferences prefs;
  late FakeUpdateSource source;
  late FakeUpdatePlatform platform;
  late AndroidUpdates updates;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    source = FakeUpdateSource();
    platform = FakeUpdatePlatform();
    now = DateTime.utc(2026, 12, 18);
    updates = AndroidUpdates(source, platform, prefs, clock: () => now);
    addTearDown(updates.dispose);
  });

  test('installed and older versions cannot create update metadata', () {
    for (final code in [14, 15]) {
      expect(
        () => AndroidRelease.fromJson(metadata(code: code), installedDevice),
        throwsFormatException,
      );
    }
    for (final partial in [
      {'minimum_supported_version_code': 99},
      {'apk_storage_path': '../different.apk'},
      {'apk_sha256': 'malformed'},
      {'apk_file_size': 0},
    ]) {
      expect(
        () => AndroidRelease.fromJson({
          ...metadata(),
          ...partial,
        }, installedDevice),
        throwsFormatException,
      );
    }
  });

  test('no update, foreground cooldown and manual override', () async {
    await updates.check();
    await updates.check();
    expect(source.checks, 1);
    expect(updates.release, isNull);
    await updates.check(manual: true);
    expect(source.checks, 2);
    expect(updates.message, contains('compatible update'));
    now = now.add(const Duration(minutes: 16));
    await updates.check();
    expect(source.checks, 3);
  });

  test('signed out performs no release request', () async {
    source.account = null;
    await updates.check(manual: true);
    expect(source.checks, 0);
    expect(updates.message, contains('Sign in'));
  });

  test('reopening checks the installed version before sign-in', () async {
    source.account = null;
    platform.status = 'installed';
    await updates.resumed();
    expect(platform.deviceReads, 1);
    expect(updates.device?.code, installedDevice.code);
    expect(source.checks, 0);
  });

  test(
    'parallel checks coalesce and a stale account response is discarded',
    () async {
      final answer = Completer<AndroidRelease?>();
      source.next = () => answer.future;
      final first = updates.check();
      await Future<void>.delayed(Duration.zero);
      await updates.check(manual: true);
      expect(source.checks, 1);
      source.account = null;
      await updates.check();
      answer.complete(AndroidRelease.fromJson(metadata(), installedDevice));
      await first;
      expect(updates.release, isNull);
    },
  );

  test(
    'postponement survives manager recreation and manual check overrides it',
    () async {
      source.available = AndroidRelease.fromJson(metadata(), installedDevice);
      await updates.check();
      await updates.later();
      final reopened = AndroidUpdates(
        source,
        platform,
        prefs,
        clock: () => now,
      );
      addTearDown(reopened.dispose);
      await reopened.check();
      expect(reopened.release, isNull);
      await reopened.check(manual: true);
      expect(reopened.release?.code, 16);
    },
  );

  test(
    'mandatory policy overrides postpone and supports minimum or force',
    () async {
      for (final value in [metadata(minimum: 16), metadata(force: true)]) {
        source.available = AndroidRelease.fromJson(value, installedDevice);
        await updates.check(manual: true);
        expect(updates.requiredNow, isTrue);
        await updates.later();
        expect(updates.release?.code, 16);
      }
    },
  );

  test(
    'expired URL gets one renewal and no install runs without consent',
    () async {
      source.available = AndroidRelease.fromJson(metadata(), installedDevice);
      platform.expireFirst = true;
      await updates.check();
      await updates.download();
      expect(source.urls, 2);
      expect(updates.ready, isTrue);
      expect(platform.installs, 0);
      await updates.install();
      expect(platform.installs, 1);
      expect(updates.message, contains('Confirm the update'));
    },
  );

  test(
    'download cancellation offers resume and prevents parallel requests',
    () async {
      source.available = AndroidRelease.fromJson(metadata(), installedDevice);
      platform.pause = Completer<void>();
      await updates.check();
      final ongoing = updates.download();
      await Future<void>.delayed(Duration.zero);
      await updates.download();
      expect(platform.downloads, 1);
      await updates.cancelDownload();
      await ongoing;
      expect(platform.cancellations, 1);
      expect(updates.message, contains('paused'));
      expect(updates.ready, isFalse);
      platform.pause = null;
      await updates.download();
      expect(updates.ready, isTrue);
    },
  );

  test(
    'unknown source permission denial then grant and installer cancellation',
    () async {
      source.available = AndroidRelease.fromJson(metadata(), installedDevice);
      platform.allowed = false;
      await updates.check();
      await updates.download();
      await updates.install();
      expect(platform.permissions, 1);
      expect(platform.installs, 0);
      platform.allowed = true;
      await updates.resumed();
      await updates.install();
      expect(platform.installs, 1);
      platform.status = 'install_cancelled';
      await updates.resumed();
      expect(updates.message, contains('cancelled'));
    },
  );

  test(
    'release deactivated between check and download is never used',
    () async {
      source.available = AndroidRelease.fromJson(
        metadata(force: true),
        installedDevice,
      );
      await updates.check();
      source.available = null;
      await updates.download();
      expect(platform.downloads, 0);
      expect(updates.requiredNow, isFalse);
      expect(updates.message, contains('changed'));
    },
  );

  for (final reason in [
    'network',
    'space',
    'checksum',
    'apk',
    'package',
    'signature',
    'compatibility',
    'interrupted',
  ]) {
    test(
      'mandatory download $reason failure leaves recovery available',
      () async {
        source.available = AndroidRelease.fromJson(
          metadata(force: true),
          installedDevice,
        );
        platform.fault = PlatformException(code: reason);
        await updates.check();
        await updates.download();
        expect(updates.requiredNow, isFalse);
        expect(updates.message, isNotEmpty);
        expect(updates.ready, isFalse);
        expect(platform.installs, 0);
        await updates.later();
        expect(updates.release, isNull);
      },
    );
  }

  test('a failed foreground policy check permits offline use', () async {
    source.available = AndroidRelease.fromJson(
      metadata(force: true),
      installedDevice,
    );
    await updates.check();
    source.next = () async => throw TimeoutException('Network down');
    now = now.add(const Duration(minutes: 20));
    await updates.check();
    expect(updates.requiredNow, isFalse);
  });

  testWidgets(
    'mandatory dialog is single, readable, and back cannot dismiss it',
    (tester) async {
      source.available = AndroidRelease.fromJson(
        metadata(force: true),
        installedDevice,
      );
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: UpdateCheckpoint(
            updates: updates,
            child: const Scaffold(body: Text('Workspace')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('New update available'), findsOneWidget);
      expect(find.text('Later'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('New update available'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
