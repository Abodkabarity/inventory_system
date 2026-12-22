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

part 'store_app_release_visuals.dart';

const storeReleaseAdministrator = '94c7aa76-bc23-40e4-8c9a-f2cb9636c821';
const _defaultPackage = 'com.alainpharmacy.mobile_order_picking';
const _bucket = 'app-updates';
const _ink = Color(0xff091f43);
const _muted = Color(0xff53677e);
const _accent = Color(0xff009fd0);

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
  String _package = _defaultPackage;
  List<Map<String, dynamic>> _applications = [];
  int _loadVersion = 0;
  Map<String, dynamic>? get _application => _applications
      .where((app) => app['application_id'] == _package)
      .firstOrNull;
  String get _applicationName =>
      _application?['display_name'] as String? ?? 'Store Picking';
  List<Map<String, dynamic>>? _history;
  Map<String, dynamic>? _apk;
  Uint8List? _bytes;
  String? _fileName;
  String? _error;
  String? _success;
  String? _step;
  bool _loading = true;
  bool _allowed = false;
  bool _required = true;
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
          _applications = [];
          _loadVersion++;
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
    final request = ++_loadVersion;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final allowed =
          _sameAccount &&
          await _client.rpc<bool>('can_manage_store_app_updates');
      if (!mounted || request != _loadVersion) return;
      _allowed = allowed && _sameAccount;
      if (_allowed) {
        final applications = await _client
            .from('app_update_applications')
            .select()
            .order('display_name');
        if (!mounted || request != _loadVersion || !_sameAccount) return;
        _applications = applications;
        if (_application == null && applications.isNotEmpty) {
          _package = applications.first['application_id'] as String;
        }
        final rows = await _client
            .from('app_versions')
            .select(
              'version_code,version_name,release_status,force_update,published_at,apk_sha256,minimum_supported_version_code',
            )
            .eq('application_id', _package)
            .eq('platform', 'android')
            .order('version_code', ascending: false)
            .limit(30);
        if (mounted && request == _loadVersion && _sameAccount) _history = rows;
      }
    } catch (_) {
      _error = 'Could not load releases. Refresh and try again.';
    } finally {
      if (mounted && request == _loadVersion) setState(() => _loading = false);
    }
  }

  void _selectApplication(String? id) {
    if (id == null || id == _package || _busy || _loading) return;
    setState(() {
      _package = id;
      _history = null;
      _clearSelection('');
      _success = null;
    });
    unawaited(_load());
  }

  Future<void> _addApplication() async {
    if (_busy || _loading) return;
    setState(() {
      _step = 'Reading application';
      _error = null;
      _success = null;
    });
    ({String name, Uint8List? bytes})? selected;
    bool registered = false;
    try {
      final files = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['apk'],
        withData: true,
      );
      if (files == null) return;
      _ensureAccount();
      final file = files.files.single;
      final bytes = file.bytes;
      if (bytes == null) throw const _ReleaseError('Could not read this APK.');
      final metadata =
          jsonDecode(_decode(await browser.inspectReleaseApk(bytes))!)
              as Map<String, dynamic>;
      _ensureAccount();
      final id = metadata['application_id'] as String;
      if (_applications.any((app) => app['application_id'] == id)) {
        throw const _ReleaseError(
          'This application is already registered. Select it from the list.',
        );
      }
      final controller = TextEditingController(
        text: id.split('.').last.replaceAll('_', ' '),
      );
      if (!mounted) return;
      final name = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Add application'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(id, style: const TextStyle(color: _muted)),
                const SizedBox(height: 16),
                TextField(
                  controller: controller,
                  maxLength: 80,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Application name',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                if (controller.text.trim().isNotEmpty) {
                  Navigator.pop(dialog, controller.text.trim());
                }
              },
              child: const Text('Add application'),
            ),
          ],
        ),
      );
      Future<void>.delayed(
        const Duration(milliseconds: 400),
        controller.dispose,
      );
      if (!mounted || name == null) return;
      _ensureAccount();
      await _client.rpc<dynamic>(
        'register_update_application',
        params: {
          'p_application': id,
          'p_name': name,
          'p_signer': metadata['signer_sha256'],
          'p_signing_key': metadata['signing_key_sha256'],
        },
      );
      _ensureAccount();
      setState(() {
        _package = id;
        _history = null;
        _clearSelection('');
      });
      await _load();
      selected = (name: file.name, bytes: bytes);
      registered = true;
    } on _ReleaseError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _error = 'Could not add this application. Refresh and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _step = null);
    }
    if (mounted && registered && selected != null) {
      await _selectApk(() async => selected);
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
      if (_application == null) {
        throw const _ReleaseError('Select an application first.');
      }
      final data = file.bytes;
      if (data == null || !file.name.toLowerCase().endsWith('.apk')) {
        throw const _ReleaseError('Choose a signed .apk file.');
      }
      final inspected =
          jsonDecode(
                _decode(
                  await browser.inspectReleaseApk(
                    data,
                    application: jsonEncode(_application),
                  ),
                )!,
              )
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
      'set_application_update_policy',
      params: {
        'p_application': _package,
        'p_code': code,
        'p_required': required,
      },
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
          'manage_application_update',
          params: {
            'p_application': _package,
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
        'manage_application_update',
        params: {
          'p_application': _package,
          'p_action': 'publish',
          'p_code': code,
        },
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
    _required = true;
    _notesLocked = false;
  }

  Widget _policySelector() => _UpdatePolicyOptions(
    requiredUpdate: _required,
    onChanged: _busy || _fileName == null
        ? null
        : (value) => setState(() => _required = value),
  );

  Widget _form() {
    final info = _apk;
    final details = info == null
        ? null
        : [
            'Version ${info['version_name'] as String}',
            'Build ${info['version_code']}',
            '${((info['apk_file_size'] as int) / 1048576).toStringAsFixed(1)} MB',
          ].join(' | ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ReleaseHeading('Publish an update', Icons.cloud_upload_outlined),
        const SizedBox(height: 16),
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: info == null
                ? const Color(0xfff0faff)
                : const Color(0xffeaf8f1),
            border: Border.all(
              color: info == null
                  ? const Color(0xff6dcaec)
                  : const Color(0xff9bd4b4),
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              Icon(
                info == null
                    ? Icons.cloud_upload_outlined
                    : Icons.verified_outlined,
                color: _accent,
                size: 40,
              ),
              const SizedBox(height: 10),
              Text(
                _fileName ?? 'Drag and drop your APK here',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                details ?? 'Signed Android APK (.apk)',
                textAlign: TextAlign.center,
                style: const TextStyle(color: _muted),
              ),
              if (kIsWeb) ...[
                const SizedBox(height: 10),
                browser.releaseApkDropZone(!_busy, _onApkDrop),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: _accent,
                  side: const BorderSide(color: _accent),
                ),
                onPressed: _busy ? null : _choose,
                icon: const Icon(Icons.folder_open_outlined, size: 19),
                label: Text(info == null ? 'Browse files' : 'Change APK'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Update policy',
          style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
        ),
        const SizedBox(height: 8),
        _policySelector(),
        const SizedBox(height: 20),
        const Text(
          'Release notes',
          style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _notes,
          enabled: !_busy && info != null,
          readOnly: _notesLocked,
          maxLength: 4000,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            filled: true,
            fillColor: Colors.white,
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
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            minimumSize: const Size(0, 48),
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
    ].join(' | ');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 6),
      titleAlignment: ListTileTitleAlignment.center,
      title: Text(
        'Version ${row['version_name'] as String}',
        style: const TextStyle(fontWeight: FontWeight.w800, color: _ink),
      ),
      subtitle: Text(summary, style: const TextStyle(color: _muted)),
      leading: Icon(
        Icons.android_rounded,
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
          const _ReleaseHeading(
            'Latest published release',
            Icons.layers_outlined,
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
          const _ReleaseHeading('Release history', Icons.history_rounded),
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
    color: const Color(0xfff3faff),
    child: LayoutBuilder(
      builder: (context, size) {
        final compact = size.maxWidth < 620;
        final live = _history
            ?.where((entry) => entry['release_status'] == 'published')
            .firstOrNull;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            compact ? 16 : 32,
            24,
            compact ? 16 : 32,
            32,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Configuration  /  App updates',
                          style: TextStyle(color: _muted, fontSize: 13),
                        ),
                        const SizedBox(height: 8),
                        Semantics(
                          header: true,
                          child: Text(
                            'App updates',
                            style: TextStyle(
                              fontSize: compact ? 26 : 32,
                              fontWeight: FontWeight.w800,
                              color: _ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_loading && _history == null)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (!_allowed || !_sameAccount)
                    Text(
                      _error ??
                          'This page is restricted to the release administrator.',
                    )
                  else ...[
                    LayoutBuilder(
                      builder: (_, constraints) {
                        final picker = DropdownButtonFormField<String>(
                          key: ValueKey(_package),
                          initialValue: _application == null ? null : _package,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 16,
                            ),
                            prefixIcon: Icon(
                              Icons.apps_rounded,
                              color: _accent,
                            ),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(12),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(12),
                              ),
                              borderSide: BorderSide(color: Color(0xffccdce9)),
                            ),
                          ),
                          items: _applications
                              .map(
                                (app) => DropdownMenuItem(
                                  value: app['application_id'] as String,
                                  child: Text(
                                    app['display_name'] as String,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: _busy || _loading
                              ? null
                              : _selectApplication,
                        );
                        final add = SizedBox(
                          height: 56,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: _ink,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              textStyle: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                            onPressed: _busy || _loading
                                ? null
                                : _addApplication,
                            icon: const Icon(Icons.add_rounded, size: 20),
                            label: const Text('Add application'),
                          ),
                        );
                        final field = SizedBox(height: 56, child: picker);
                        final controls = constraints.maxWidth < 500
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  field,
                                  const SizedBox(height: 12),
                                  add,
                                ],
                              )
                            : Row(
                                children: [
                                  Expanded(child: field),
                                  const SizedBox(width: 12),
                                  add,
                                ],
                              );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Application',
                              style: TextStyle(
                                color: _ink,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            controls,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: _ApplicationBanner(
                        key: ValueKey(_package),
                        name: _applicationName,
                        version: live?['version_name'] as String?,
                        compact: compact,
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (_error != null || (_success?.isNotEmpty ?? false))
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
                    LayoutBuilder(
                      builder: (_, inner) {
                        final upload = _ReleasePanel(child: _form());
                        final history = _ReleasePanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _releases(latest: true),
                              const SizedBox(height: 26),
                              _releases(latest: false),
                              const SizedBox(height: 30),
                              Container(
                                padding: const EdgeInsets.all(20),
                                decoration: BoxDecoration(
                                  color: const Color(0xffe9f8ff),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _ReleaseHeading(
                                      'Before publishing',
                                      Icons.verified_user_outlined,
                                    ),
                                    SizedBox(height: 12),
                                    Text(
                                      'Upload a signed APK for the selected application.',
                                      style: TextStyle(color: _ink),
                                    ),
                                    SizedBox(height: 8),
                                    Text(
                                      'Check the update policy and release notes.',
                                      style: TextStyle(color: _ink),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                        if (inner.maxWidth < 850) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              upload,
                              const SizedBox(height: 20),
                              history,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 6, child: upload),
                            const SizedBox(width: 20),
                            Expanded(flex: 5, child: history),
                          ],
                        );
                      },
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
