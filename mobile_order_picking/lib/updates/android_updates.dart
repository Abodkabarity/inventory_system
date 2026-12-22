import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

@immutable
class UpdateDevice {
  const UpdateDevice(this.id, this.name, this.code, this.sdk, this.abis);
  final String id, name;
  final int code, sdk;
  final List<String> abis;
}

@immutable
class AndroidRelease {
  AndroidRelease.fromJson(Map<String, dynamic> json, UpdateDevice device)
    : code = json['version_code'] as int,
      name = json['version_name'] as String,
      minimum = json['minimum_supported_version_code'] as int,
      size = json['apk_file_size'] as int,
      digest = json['apk_sha256'] as String,
      signer = json['signer_sha256'] as String,
      path = json['apk_storage_path'] as String,
      notes = json['release_notes'] as String,
      forced = json['force_update'] as bool {
    final hash = RegExp(r'^[0-9a-f]{64}$');
    if (code <= device.code ||
        code > 2100000000 ||
        minimum < 1 ||
        minimum > code ||
        size < 1 ||
        size > 209715200 ||
        name.trim().isEmpty ||
        name.length > 80 ||
        notes.length > 4000 ||
        !hash.hasMatch(digest) ||
        !hash.hasMatch(signer) ||
        path != '${device.id}/$code/$digest.apk') {
      throw const FormatException('Invalid Android release metadata');
    }
  }

  final int code, minimum, size;
  final String name, digest, signer, path, notes;
  final bool forced;
  bool requiredFor(UpdateDevice device) => forced || device.code < minimum;
  Map<String, Object> get native => {
    'code': code,
    'size': size,
    'digest': digest,
    'signer': signer,
  };
}

abstract interface class UpdateSource {
  bool get signedIn;
  String? get account;
  Stream<void> get sessionChanges;
  Future<AndroidRelease?> latest(UpdateDevice device);
  Future<Uri> downloadUrl(AndroidRelease release);
  Uri get origin;
}

class SupabaseUpdateSource implements UpdateSource {
  SupabaseUpdateSource(this.client, String url) : origin = Uri.parse(url);
  final SupabaseClient client;
  @override
  final Uri origin;
  @override
  String? get account => client.auth.currentSession?.user.id;
  @override
  bool get signedIn => account != null;
  @override
  Stream<void> get sessionChanges => client.auth.onAuthStateChange.map((_) {});

  Future<void> _ensureSession() async {
    final session = client.auth.currentSession;
    if (session == null) throw const UpdateProblem('sign_in');
    if (session.isExpired) await client.auth.refreshSession();
  }

  @override
  Future<AndroidRelease?> latest(UpdateDevice device) async {
    await _ensureSession();
    final match = await client
        .from('app_versions')
        .select(
          'version_code,version_name,minimum_supported_version_code,'
          'apk_file_size,apk_sha256,signer_sha256,apk_storage_path,release_notes,force_update',
        )
        .eq('application_id', device.id)
        .eq('platform', 'android')
        .eq('is_active', true)
        .gt('version_code', device.code)
        .lte('min_sdk', device.sdk)
        .or('max_sdk.is.null,max_sdk.gte.${device.sdk}')
        .overlaps('abis', device.abis)
        .order('version_code', ascending: false)
        .limit(1)
        .maybeSingle();
    return match == null ? null : AndroidRelease.fromJson(match, device);
  }

  @override
  Future<Uri> downloadUrl(AndroidRelease release) async {
    await _ensureSession();
    final url = await client.storage
        .from('app-updates')
        .createSignedUrl(release.path, 900);
    final uri = Uri.parse(url);
    if (uri.scheme != 'https' ||
        uri.origin != origin.origin ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.path != '/storage/v1/object/sign/app-updates/${release.path}' ||
        !uri.queryParameters.containsKey('token')) {
      throw const UpdateProblem('url');
    }
    return uri;
  }
}

abstract interface class UpdatePlatform {
  Future<UpdateDevice> device();
  Future<void> download(AndroidRelease release, Uri url, Uri origin);
  Future<int> progress();
  Future<void> cancel();
  Future<bool> canInstall();
  Future<void> permission();
  Future<void> install(AndroidRelease release);
  Future<String> installState();
}

class AndroidUpdatePlatform implements UpdatePlatform {
  static const _channel = MethodChannel('store_picking/android_updates');
  @override
  Future<UpdateDevice> device() async {
    final result = (await _channel.invokeMapMethod<String, dynamic>('device'))!;
    return UpdateDevice(
      result['id'] as String,
      result['name'] as String,
      result['code'] as int,
      result['sdk'] as int,
      List<String>.from(result['abis'] as List),
    );
  }

  @override
  Future<void> download(AndroidRelease release, Uri url, Uri origin) =>
      _channel.invokeMethod('download', {
        ...release.native,
        'url': url.toString(),
        'storageOrigin': origin.origin,
      });
  @override
  Future<int> progress() async =>
      (await _channel.invokeMethod<int>('progress')) ?? 0;
  @override
  Future<void> cancel() => _channel.invokeMethod('cancel');
  @override
  Future<bool> canInstall() async =>
      (await _channel.invokeMethod<bool>('canInstall')) ?? false;
  @override
  Future<void> permission() => _channel.invokeMethod('permission');
  @override
  Future<void> install(AndroidRelease release) =>
      _channel.invokeMethod('install', release.native);
  @override
  Future<String> installState() async =>
      (await _channel.invokeMethod<String>('installState')) ?? 'idle';
}

class UpdateProblem implements Exception {
  const UpdateProblem(this.code);
  final String code;
}

class AndroidUpdates extends ChangeNotifier {
  AndroidUpdates(
    this.source,
    this.platform,
    this.prefs, {
    this.cooldown = const Duration(minutes: 15),
    this.postpone = const Duration(hours: 12),
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final UpdateSource source;
  final UpdatePlatform platform;
  final SharedPreferences prefs;
  final Duration cooldown, postpone;
  final DateTime Function() clock;
  UpdateDevice? device;
  AndroidRelease? release;
  DateTime? _lastCheck;
  bool checking = false, downloading = false, installing = false;
  bool ready = false, permissionRequired = false, useOffline = false;
  bool _disposed = false;
  int progress = 0;
  String? message;
  String? _readyDigest;
  String? _account;
  String? _observedInstallState;
  int _generation = 0;
  Timer? _progressTimer;

  bool get requiredNow =>
      release != null &&
      device != null &&
      release!.requiredFor(device!) &&
      !useOffline;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> check({bool manual = false}) async {
    final account = source.account;
    if (account != _account) {
      _account = account;
      _generation++;
      _lastCheck = null;
      release = null;
      message = null;
      ready = false;
      useOffline = false;
      if (downloading) unawaited(platform.cancel().catchError((Object _) {}));
      _changed();
    }
    if (_disposed || checking || downloading || installing) return;
    if (!source.signedIn) {
      if (manual) {
        message = 'Sign in to check for updates.';
        _changed();
      }
      return;
    }
    final now = clock();
    if (!manual &&
        _lastCheck != null &&
        now.difference(_lastCheck!) < cooldown) {
      return;
    }
    final generation = _generation;
    _lastCheck = now;
    checking = true;
    _changed();
    try {
      final current =
          device ?? await platform.device().timeout(const Duration(seconds: 5));
      final latest = await source
          .latest(current)
          .timeout(const Duration(seconds: 10));
      if (_disposed || generation != _generation) return;
      device = current;
      useOffline = false;
      if (latest == null) {
        release = null;
        message = manual ? 'No compatible update is available.' : null;
        return;
      }
      if (!manual &&
          !latest.requiredFor(current) &&
          now.millisecondsSinceEpoch <
              (prefs.getInt(_snoozeKey(latest)) ?? 0)) {
        return;
      }
      release = latest;
      ready = _readyDigest == latest.digest;
      message = null;
    } catch (error) {
      if (generation != _generation || _disposed) return;
      // An online policy that can no longer be verified cannot prevent offline work.
      useOffline = true;
      if (manual || release != null) message = _error(error);
    } finally {
      checking = false;
      _changed();
      if (!_disposed && generation != _generation && source.signedIn) {
        unawaited(check());
      }
    }
  }

  String _snoozeKey(AndroidRelease value) => 'app-update-snooze-${value.code}';

  Future<void> later() async {
    final current = release;
    if (current == null || requiredNow || downloading || installing) return;
    release = null;
    _changed();
    if (!useOffline) {
      await prefs.setInt(
        _snoozeKey(current),
        clock().add(postpone).millisecondsSinceEpoch,
      );
    }
  }

  Future<void> download() async {
    final current = release;
    if (current == null ||
        downloading ||
        installing ||
        checking ||
        device == null) {
      return;
    }
    final generation = _generation;
    downloading = true;
    ready = false;
    useOffline = false;
    message = null;
    progress = 0;
    _changed();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 350), (
      _,
    ) async {
      try {
        final bytes = await platform.progress();
        if (downloading && generation == _generation) {
          progress = bytes.clamp(0, current.size);
          _changed();
        }
      } catch (_) {
        /* Download completion reports the actual error. */
      }
    });
    try {
      await _fresh(current);
      for (var attempt = 0; attempt < 2; attempt++) {
        final url = await source
            .downloadUrl(current)
            .timeout(const Duration(seconds: 15));
        if (generation != _generation || _disposed) return;
        try {
          await platform.download(current, url, source.origin);
          break;
        } on PlatformException catch (error) {
          if (error.code != 'url_expired' || attempt != 0) rethrow;
        }
      }
      if (generation != _generation || _disposed) return;
      _readyDigest = current.digest;
      ready = true;
      progress = current.size;
      permissionRequired = !await platform.canInstall();
      if (permissionRequired) {
        message = 'Allow Store Picking to install apps in Android settings.';
      }
    } catch (error) {
      if (generation != _generation || _disposed) return;
      message = _error(error);
      // Failure recovery allows local work and rechecks the server on return.
      if (_code(error) != 'cancelled') {
        useOffline = true;
        _lastCheck = null;
      }
    } finally {
      _progressTimer?.cancel();
      downloading = false;
      _changed();
    }
  }

  Future<void> _fresh(AndroidRelease current) async {
    final latest = await source
        .latest(device!)
        .timeout(const Duration(seconds: 10));
    if (latest == null ||
        latest.code != current.code ||
        latest.digest != current.digest) {
      throw const UpdateProblem('changed');
    }
  }

  Future<void> cancelDownload() async {
    try {
      await platform.cancel();
    } catch (error) {
      message = _error(error);
      _changed();
    }
  }

  Future<void> install() async {
    final current = release;
    if (!ready || current == null || downloading || installing || checking) {
      return;
    }
    final generation = _generation;
    installing = true;
    message = null;
    _changed();
    try {
      await _fresh(current);
      if (generation != _generation || _disposed) return;
      permissionRequired = !await platform.canInstall();
      if (permissionRequired) {
        await platform.permission();
      } else {
        _observedInstallState = null;
        await platform.install(current);
        message =
            'Confirm the update in Android. Reopen Store Picking when installation finishes.';
      }
    } catch (error) {
      if (generation != _generation || _disposed) return;
      message = _error(error);
      if (const {
        'size',
        'checksum',
        'apk',
        'signature',
        'package',
        'version',
        'compatibility',
      }.contains(_code(error))) {
        ready = false;
        _readyDigest = null;
      }
      useOffline = true;
      _lastCheck = null;
    } finally {
      installing = false;
      _changed();
    }
  }

  Future<void> resumed() async {
    try {
      device = await platform.device().timeout(const Duration(seconds: 5));
      if (ready && !installing) {
        permissionRequired = !await platform.canInstall();
      }
      final status = await platform.installState();
      if (_observedInstallState != status) {
        _observedInstallState = status;
        if (status == 'install_cancelled' || status == 'install_failed') {
          message = _error(UpdateProblem(status));
          useOffline = true;
        }
      }
    } catch (_) {
      /* Ordinary startup and offline work stay available. */
    }
    _changed();
    await check();
  }

  void consumeMessage() {
    message = null;
  }

  static String _code(Object e) => switch (e) {
    UpdateProblem() => e.code,
    PlatformException() => e.code,
    _ => 'network',
  };
  static String _error(Object e) => switch (_code(e)) {
    'sign_in' => 'Sign in to check for updates.',
    'space' => 'There is not enough device storage. Free some space and retry.',
    'cancelled' => 'Download paused. You can resume it.',
    'interrupted' ||
    'range' => 'The download was interrupted. Retry to download the update.',
    'url_expired' => 'The download link expired. Retry to request a new link.',
    'permission' => 'Allow Store Picking to install apps in Android settings.',
    'changed' =>
      'This release has changed. Close this message and check again.',
    'package' || 'signature' =>
      'This APK does not match Store Picking. Contact your administrator.',
    'version' || 'compatibility' =>
      'This APK cannot update this device. Contact your administrator.',
    'apk' ||
    'size' ||
    'checksum' => 'The APK did not pass verification. Download it again.',
    'install_cancelled' => 'Installation was cancelled. You can try again.',
    'install_failed' => 'Android could not install the update. Try again.',
    'release' ||
    'url' => 'The update configuration is invalid. Contact your administrator.',
    _ =>
      'The update service is unavailable. Check your connection and try again.',
  };

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _progressTimer?.cancel();
    super.dispose();
  }
}
