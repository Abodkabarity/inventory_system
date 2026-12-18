import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/supabase_config.dart';
import 'store_app_release_bridge_stub.dart'
    if (dart.library.js_interop) 'store_app_release_bridge_web.dart'
    as browser;

const storeReleaseAdministrator = '94c7aa76-bc23-40e4-8c9a-f2cb9636c821';
const _package = 'com.alainpharmacy.mobile_order_picking';
const _bucket = 'app-updates';
const _ink = Color(0xff172d47);
const _muted = Color(0xff53677e);
const _accent = Color(0xff08688b);

class StoreAppReleaseAccess extends StatelessWidget {
  const StoreAppReleaseAccess({super.key, required this.builder, this.client});
  final WidgetBuilder builder;

  @visibleForTesting
  final SupabaseClient? client;

  SupabaseClient? _webClient() {
    if (!kIsWeb) return null;
    try {
      return Supabase.instance.client;
    } on AssertionError {
      // Isolated widget tests can render before Supabase initializes.
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final supabase = client ?? _webClient();
    if (supabase == null) return const SizedBox.shrink();
    return StreamBuilder<AuthState>(
      stream: supabase.auth.onAuthStateChange,
      builder: (context, _) {
        if (supabase.auth.currentUser?.id != storeReleaseAdministrator) {
          return const SizedBox.shrink();
        }
        return builder(context);
      },
    );
  }
}

class _ReleaseError implements Exception {
  const _ReleaseError(this.message);
  final String message;
}

class StoreAppReleasePage extends StatefulWidget {
  const StoreAppReleasePage({super.key, required this.client});
  final SupabaseClient client;

  @override
  State<StoreAppReleasePage> createState() => _StoreAppReleasePageState();
}

class _StoreAppReleasePageState extends State<StoreAppReleasePage> {
  late final StreamSubscription<AuthState> _authChanges;
  final _notes = TextEditingController();
  List<Map<String, dynamic>>? _history;
  Map<String, dynamic>? _apk;
  Uint8List? _bytes;
  String? _fileName;
  String? _error;
  String? _success;
  String? _step;
  bool _loading = true;
  bool _allowed = false;
  bool _required = false;
  bool _notesLocked = false;
  double? _progress;

  SupabaseClient get _client => widget.client;
  bool get _busy => _step != null;
  bool get _sameAccount =>
      _client.auth.currentUser?.id == storeReleaseAdministrator;

  @override
  void initState() {
    super.initState();
    _authChanges = _client.auth.onAuthStateChange.listen((_) {
      if (!_sameAccount && mounted) {
        setState(() {
          _allowed = false;
          _apk = null;
          _bytes = null;
          _fileName = null;
          _notes.clear();
          _history = null;
        });
      }
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _authChanges.cancel();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final allowed =
          _sameAccount &&
          await _client.rpc<bool>('can_manage_store_app_updates');
      if (!mounted) return;
      _allowed = allowed && _sameAccount;
      if (_allowed) {
        final rows = await _client
            .from('app_versions')
            .select(
              'version_code,version_name,release_status,force_update,published_at,apk_sha256,minimum_supported_version_code',
            )
            .eq('application_id', _package)
            .eq('platform', 'android')
            .order('version_code', ascending: false)
            .limit(30);
        if (mounted && _sameAccount) _history = rows;
      }
    } catch (_) {
      _error = 'Could not load releases. Refresh and try again.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String? _decode(String json) {
    final result = jsonDecode(json) as Map<String, dynamic>;
    if (result['ok'] != true) throw _ReleaseError(result['message'] as String);
    return result['value'] as String?;
  }

  void _ensureAccount() {
    if (!mounted || !_sameAccount || !_allowed) {
      throw const _ReleaseError(
        'Sign in with the release administrator account.',
      );
    }
  }

  Future<Map<String, dynamic>?> _find(int code) async => _client
      .from('app_versions')
      .select(
        'version_code,release_status,force_update,release_notes,apk_sha256,apk_storage_path',
      )
      .eq('application_id', _package)
      .eq('platform', 'android')
      .eq('version_code', code)
      .maybeSingle();

  Future<void> _choose() => _selectApk(() async {
    final selection = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['apk'],
      withData: true,
    );
    if (selection == null) return null;
    final file = selection.files.single;
    return (name: file.name, bytes: file.bytes);
  });

  void _onApkDrop(String name, Uint8List? bytes, String? error) {
    if (!mounted || _busy || !_allowed || !_sameAccount) return;
    if (error != null) {
      setState(() {
        _success = null;
        _error = error;
      });
      return;
    }
    unawaited(_selectApk(() async => (name: name, bytes: bytes)));
  }

  Future<void> _selectApk(
    Future<({String name, Uint8List? bytes})?> Function() loadFile,
  ) async {
    if (_busy || !_allowed) return;
    setState(() {
      _step = 'Checking APK';
      _error = null;
      _success = null;
    });
    try {
      final file = await loadFile();
      if (file == null) return;
      _ensureAccount();
      final data = file.bytes;
      if (data == null || !file.name.toLowerCase().endsWith('.apk')) {
        throw const _ReleaseError('Choose a signed .apk file.');
      }
      final inspected =
          jsonDecode(_decode(await browser.inspectReleaseApk(data))!)
              as Map<String, dynamic>;
      _ensureAccount();
      final code = inspected['version_code'] as int;
      final existing = await _find(code);
      _ensureAccount();
      if (existing != null &&
          (existing['release_status'] != 'draft' ||
              existing['apk_sha256'] != inspected['apk_sha256'])) {
        throw const _ReleaseError(
          'This version code already exists. Build a higher version.',
        );
      }
      if ((_history ?? const <Map<String, dynamic>>[]).any(
        (entry) =>
            entry['release_status'] != 'draft' &&
            (entry['version_code'] as int) >= code,
      )) {
        throw const _ReleaseError('Build an APK with a higher version code.');
      }
      setState(() {
        _apk = inspected;
        _bytes = data;
        _fileName = file.name;
        _notesLocked = existing != null;
        if (existing != null) {
          _required = existing['force_update'] as bool;
          _notes.text = existing['release_notes'] as String;
        }
      });
    } on _ReleaseError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not inspect the APK. Try again.');
      }
    } finally {
      if (mounted) setState(() => _step = null);
    }
  }

  Future<void> _setPolicy(int code, bool required) async {
    _ensureAccount();
    await _client.rpc<dynamic>(
      'set_store_app_update_policy',
      params: {'p_code': code, 'p_required': required},
    );
  }

  Future<void> _policy(Map<String, dynamic> row, bool required) async {
    if (_busy) return;
    final confirmed = await _confirm(
      required ? 'Require this update?' : 'Make this update optional?',
      required
          ? 'Signed-in staff on compatible older versions must install this update.'
          : 'Signed-in staff on supported versions can choose Later.',
      required ? 'Make required' : 'Make optional',
    );
    if (!mounted || !confirmed || _busy) return;
    setState(() {
      _step = 'Saving update policy';
      _error = null;
      _success = null;
    });
    try {
      await _setPolicy(row['version_code'] as int, required);
      await _load();
      if (mounted && _error == null) _success = 'Update policy saved.';
    } catch (_) {
      if (mounted) _error = 'Could not save the policy. Refresh and try again.';
    } finally {
      if (mounted) setState(() => _step = null);
    }
  }

  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Colors.white,
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<String> _signedUrl(String path) =>
      _client.storage.from(_bucket).createSignedUrl(path, 900);

  Future<void> _publish() async {
    final apk = _apk;
    final bytes = _bytes;
    if (_busy || apk == null || bytes == null) return;
    final code = apk['version_code'] as int;
    final name = apk['version_name'] as String;
    final digest = apk['apk_sha256'] as String;
    final required = _required;
    final confirmed = await _confirm(
      'Publish $name?',
      required
          ? 'Signed-in staff on compatible older versions must install this update.'
          : 'Signed-in staff on supported versions can install now or choose Later.',
      'Upload and publish',
    );
    if (!mounted || !confirmed || _busy || _apk != apk) return;
    setState(() {
      _step = 'Preparing upload';
      _progress = null;
      _error = null;
      _success = null;
    });
    final path = '$_package/$code/$digest.apk';
    final config = {
      'origin': Uri.parse(SupabaseConfig.supabaseUrl).origin,
      'path': path,
      'size': apk['apk_file_size'],
      'digest': digest,
    };
    try {
      _ensureAccount();
      final previous = await _find(code);
      final matching = previous?['apk_sha256'] == digest;
      if (previous?['release_status'] == 'published' && matching) {
        await _load();
        if (mounted) {
          setState(() => _clearSelection('This update is already published.'));
        }
        return;
      }
      if (previous == null) {
        await _client.rpc<dynamic>(
          'manage_app_update',
          params: {
            'p_action': 'draft',
            'p_code': code,
            'p_release': {
              ...apk,
              'release_notes': _notes.text.trim(),
              'minimum_supported_version_code': 1,
              'force_update': required,
            },
          },
        );
      } else {
        if (!matching || previous['release_status'] != 'draft') {
          throw const _ReleaseError('This version code is already in use.');
        }
        await _setPolicy(code, required);
      }

      if (mounted) _notesLocked = true;

      // An interruption can leave a fully uploaded draft ready to verify.
      String? signed;
      if (previous != null) {
        try {
          signed = await _signedUrl(path);
        } on StorageException catch (error) {
          if (!{'400', '404'}.contains(error.statusCode)) rethrow;
        }
      }
      _ensureAccount();
      if (signed == null) {
        setState(() => _step = 'Uploading APK');
        var lastPercent = -1;
        _decode(
          await browser.uploadReleaseApk(
            bytes,
            jsonEncode({
              ...config,
              'token': _client.auth.currentSession!.accessToken,
              'key': SupabaseConfig.anonKey,
            }),
            (sent) {
              final percent = (100 * sent / bytes.length).floor();
              if (!mounted || lastPercent == percent) return;
              lastPercent = percent;
              setState(() => _progress = sent / bytes.length);
            },
          ),
        );
        signed = await _signedUrl(path);
      }

      _ensureAccount();
      setState(() {
        _step = 'Verifying uploaded APK';
        _progress = null;
      });
      _decode(await browser.verifyStoredReleaseApk(jsonEncode(config), signed));
      _ensureAccount();
      setState(() => _step = 'Publishing update');
      await _client.rpc<dynamic>(
        'manage_app_update',
        params: {'p_action': 'publish', 'p_code': code},
      );
      await _load();
      if (mounted) {
        setState(() => _clearSelection('Version $name is now published.'));
      }
    } on _ReleaseError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not complete publishing. Retry with the same APK.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _step = null;
          _progress = null;
        });
      }
    }
  }

  void _clearSelection(String message) {
    _success = message;
    _apk = null;
    _bytes = null;
    _fileName = null;
    _notes.clear();
    _required = false;
    _notesLocked = false;
  }

  Widget _policySelector() => SegmentedButton<bool>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(
        value: false,
        label: Text('Optional'),
        icon: Icon(Icons.schedule_outlined),
      ),
      ButtonSegment(
        value: true,
        label: Text('Required'),
        icon: Icon(Icons.lock_outline_rounded),
      ),
    ],
    selected: {_required},
    onSelectionChanged: _busy || _fileName == null
        ? null
        : (value) => setState(() => _required = value.single),
  );

  Widget _form() {
    final info = _apk;
    final details = info == null
        ? null
        : [
            'Version ${info['version_name'] as String}',
            'Build ${info['version_code']}',
            '${((info['apk_file_size'] as int) / 1048576).toStringAsFixed(1)} MB',
          ].join(' Â· ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Publish an update',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        const SizedBox(height: 16),
        TweenAnimationBuilder<double>(
          tween: Tween(end: info == null ? 0 : 1),
          duration: const Duration(milliseconds: 180),
          builder: (context, progress, child) => DecoratedBox(
            decoration: BoxDecoration(
              color: Color.lerp(
                const Color(0xffedf5fa),
                const Color(0xffe6f5ef),
                progress,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: child,
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      info == null
                          ? Icons.insert_drive_file_outlined
                          : Icons.verified_outlined,
                      color: info == null ? _accent : const Color(0xff127450),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _fileName ?? 'Signed Android APK',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                    ),
                  ],
                ),
                if (details != null) ...[
                  const SizedBox(height: 6),
                  Text(details, style: const TextStyle(color: _muted)),
                ],
                if (kIsWeb) ...[
                  const SizedBox(height: 12),
                  browser.releaseApkDropZone(!_busy, _onApkDrop),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _choose,
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: Text(info == null ? 'Choose APK' : 'Change APK'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Update policy',
          style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
        ),
        const SizedBox(height: 8),
        _policySelector(),
        const SizedBox(height: 8),
        Text(
          _required ? 'Older versions must update.' : 'Staff can choose Later.',
          style: const TextStyle(color: _muted),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _notes,
          enabled: !_busy && info != null,
          readOnly: _notesLocked,
          maxLength: 4000,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Release notes',
            hintText: 'What changed in this version?',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        if (_busy) ...[
          Text(
            _step!,
            style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          const SizedBox(height: 14),
        ],
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: _accent,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 50),
          ),
          onPressed: _busy || info == null ? null : _publish,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('Upload and publish'),
        ),
      ],
    );
  }

  Widget _releaseRow(Map<String, dynamic> row, bool live) {
    final required = row['force_update'] as bool,
        status = row['release_status'] as String;
    final published = DateTime.tryParse(row['published_at'] as String? ?? '');
    final summary = [
      if (live)
        'Live'
      else if (status == 'published')
        'Published'
      else if (status == 'draft')
        'Draft'
      else
        'Disabled',
      'Build ${row['version_code']}',
      required ? 'Required' : 'Optional',
      if (published != null)
        DateFormat('dd MMM yyyy').format(published.toLocal()),
    ].join(' Â· ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        'Version ${row['version_name'] as String}',
        style: const TextStyle(fontWeight: FontWeight.w800, color: _ink),
      ),
      subtitle: Text(summary, style: const TextStyle(color: _muted)),
      leading: Icon(
        live ? Icons.check_circle_rounded : Icons.android_rounded,
        color: live ? const Color(0xff127450) : _accent,
      ),
      trailing: live
          ? PopupMenuButton<bool>(
              enabled: !_busy,
              tooltip: 'Change update policy',
              onSelected: (value) => _policy(row, value),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: !required,
                  child: Text(required ? 'Make optional' : 'Make required'),
                ),
              ],
            )
          : null,
    );
  }

  Widget _releases({required bool latest}) {
    final history = _history ?? const <Map<String, dynamic>>[];
    final live = history
        .where((entry) => entry['release_status'] == 'published')
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (latest) ...[
          const Text(
            'Latest published release',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xffeaf6f0),
              borderRadius: BorderRadius.circular(14),
            ),
            child: live == null
                ? const ListTile(title: Text('No release published'))
                : _releaseRow(live, true),
          ),
        ] else ...[
          const Text(
            'Release history',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          if (history.length <= (live == null ? 0 : 1))
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'No previous releases.',
                style: TextStyle(color: _muted),
              ),
            ),
          for (final row in history)
            if (!identical(row, live)) ...[
              _releaseRow(row, false),
              const Divider(height: 1),
            ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xfff4f7fb),
    child: LayoutBuilder(
      builder: (context, size) {
        final compact = size.maxWidth < 620;
        final gutter = compact ? 16.0 : 32.0;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1160),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 20),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Store Picking / Android',
                                style: TextStyle(
                                  color: _accent,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Semantics(
                                header: true,
                                child: Text(
                                  'App updates',
                                  style: TextStyle(
                                    fontSize: compact ? 26 : 32,
                                    height: 1.15,
                                    fontWeight: FontWeight.w800,
                                    color: _ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton.outlined(
                          onPressed: _loading || _busy ? null : _load,
                          tooltip: 'Refresh releases',
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_loading && _history == null)
                    const Center(child: CircularProgressIndicator())
                  else if (!_allowed || !_sameAccount)
                    Text(
                      _error ??
                          'This page is restricted to the release administrator.',
                    )
                  else ...[
                    if (_error != null || _success != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _error ?? _success!,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: _error == null
                                  ? const Color(0xff127450)
                                  : const Color(0xffac2224),
                            ),
                          ),
                        ),
                      ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: const Color(0xffdce5ed)),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(compact ? 16 : 26),
                        child: LayoutBuilder(
                          builder: (_, inner) {
                            if (inner.maxWidth < 760) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _releases(latest: true),
                                  const Divider(height: 36),
                                  _form(),
                                  const Divider(height: 36),
                                  _releases(latest: false),
                                ],
                              );
                            }
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(flex: 6, child: _form()),
                                const SizedBox(width: 32),
                                Expanded(
                                  flex: 5,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _releases(latest: true),
                                      const SizedBox(height: 24),
                                      _releases(latest: false),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
