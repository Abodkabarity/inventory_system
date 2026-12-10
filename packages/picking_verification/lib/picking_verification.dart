import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

/// This module never loads preparation items or quantities.
abstract class VerificationGateway {
  String get account;
  Future<dynamic> rpc(String name, Map<String, dynamic> params);
  Stream<void> watch(String date);
}

class SupabaseVerificationGateway implements VerificationGateway {
  final SupabaseClient client;
  @override
  final String account;
  SupabaseVerificationGateway(this.client)
    : account = client.auth.currentUser!.id;
  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> params) {
    if (client.auth.currentUser?.id != account) {
      throw StateError(
        'Sign in with the original account to recover saved work.',
      );
    }
    return client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 25));
  }

  @override
  Stream<void> watch(String date) {
    late StreamController<void> stream;
    RealtimeChannel? channel;
    stream = StreamController<void>(
      onListen: () {
        channel = client.channel(
          'mobile-pick-live:$date',
          opts: RealtimeChannelConfig(private: true, key: const Uuid().v4()),
        );
        for (final table in [
          'mobile_pick_category_status',
          'mobile_pick_verification_status',
        ]) {
          channel!.onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: table,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'movement_date',
              value: date,
            ),
            callback: (_) {
              if (!stream.isClosed) stream.add(null);
            },
          );
        }
        channel!.subscribe((state, error) {
          if (state == RealtimeSubscribeStatus.subscribed && !stream.isClosed) {
            stream.add(null);
          }
        });
      },
      onCancel: () async {
        if (channel != null) await client.removeChannel(channel!);
      },
    );
    return stream.stream;
  }
}

class BlindProduct {
  final String code, name;
  final List<String> barcodes;
  BlindProduct(Map<String, dynamic> j)
    : code = j['item_code'] as String,
      name = j['name'] as String,
      barcodes = List<String>.from(j['barcodes'] as List);
}

class VerificationController extends ChangeNotifier {
  final VerificationGateway gateway;
  String date;
  SharedPreferences? _prefs;
  String client = '', message = '';
  bool busy = false, connected = true, fenced = false, _disposed = false;
  bool _reading = false, _again = false, _heartbeating = false;
  Map<String, dynamic>? workspace;
  List<Map<String, dynamic>> branches = [];
  Map<String, List<BlindProduct>> _index = {};
  Object? _indexedCatalog;
  bool _savingCount = false;
  bool _foreground = true;
  StreamSubscription<void>? _live;
  Timer? _coalesce, _heartbeat, _cycleBoundary;
  VerificationController(this.gateway, this.date);
  String get _key => 'blind-verification-v1:${gateway.account}';
  List<BlindProduct> get products => ((workspace?['catalog'] as List?) ?? [])
      .map((j) => BlindProduct(Map<String, dynamic>.from(j as Map)))
      .toList();
  List<Map<String, dynamic>> get counts =>
      List<Map<String, dynamic>>.from(workspace?['counts'] as List? ?? []);
  bool get uncertain => workspace?['pending'] != null;
  bool get hasWork => workspace != null;
  String get workDate => workspace?['movement_date'] as String? ?? date;
  String? get claim => workspace?['claim_id'] as String?;
  num quantity(String code) =>
      counts.where((c) => c['item_code'] == code).firstOrNull?['qty'] as num? ??
      0;
  void changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    _prefs = await SharedPreferences.getInstance();
    client =
        _prefs!.getString('blind-verification-client') ?? const Uuid().v4();
    if (!await _prefs!.setString('blind-verification-client', client)) {
      throw StateError('Could not save device identity.');
    }
    final saved = _prefs!.getString(_key);
    if (saved != null) {
      workspace = Map<String, dynamic>.from(jsonDecode(saved) as Map);
      _buildIndex();
    }
    await _watch();
    _heartbeat = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(heartbeat()),
    );
    _scheduleCycleBoundary();
    changed();
    await refresh();
    await heartbeat();
  }

  Future<void> _watch() async {
    await _live?.cancel();
    if (_disposed) return;
    _live = gateway.watch(date).listen((_) {
      _coalesce?.cancel();
      _coalesce = Timer(const Duration(milliseconds: 450), () {
        unawaited(refresh());
      });
    });
  }

  void _scheduleCycleBoundary() {
    _cycleBoundary?.cancel();
    final uae = DateTime.now().toUtc().add(const Duration(hours: 4));
    var next = DateTime.utc(uae.year, uae.month, uae.day, 21);
    if (!next.isAfter(uae)) next = next.add(const Duration(days: 1));
    _cycleBoundary = Timer(
      next.difference(uae) + const Duration(seconds: 1),
      () {
        if (_foreground) unawaited(refresh());
        _scheduleCycleBoundary();
      },
    );
  }

  void foreground(bool active) {
    _foreground = active;
    if (active) {
      unawaited(refresh());
      unawaited(heartbeat());
      _scheduleCycleBoundary();
    }
  }

  Future<void> _save(Map<String, dynamic>? next) async {
    final ok = next == null
        ? await _prefs!.remove(_key)
        : await _prefs!.setString(_key, jsonEncode(next));
    if (!ok) {
      throw StateError(
        'Could not save on this device. Your previous count is unchanged.',
      );
    }
    workspace = next;
    _buildIndex();
    changed();
  }

  void _buildIndex() {
    if (identical(_indexedCatalog, workspace?['catalog'])) return;
    _indexedCatalog = workspace?['catalog'];
    _index = {};
    for (final p in products) {
      for (final alias
          in {p.code, ...p.barcodes}
              .map((s) => _normalizeBarcode(s).toLowerCase())
              .where((s) => s.isNotEmpty)) {
        (_index[alias] ??= []).add(p);
      }
    }
  }

  List<BlindProduct> lookup(String barcode) =>
      _index[_normalizeBarcode(barcode).toLowerCase()] ?? [];
  Map<String, dynamic> _params(String action) => {
    'p_action': action,
    'p_branch': workspace!['branch'],
    'p_date': workDate,
    'p_category': workspace!['category'],
    'p_verifier': workspace!['verifier'],
    'p_client': client,
    'p_claim': claim,
    'p_generation': workspace!['generation'],
  };
  Future<void> refresh() async {
    if (!_foreground) return;
    if (_reading || _disposed) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      final data = Map<String, dynamic>.from(
        await gateway.rpc('mobile_verify_directory', {'p_date': date}) as Map,
      );
      branches = List<Map<String, dynamic>>.from(data['branches'] as List);
      final current = data['movement_date'] as String;
      if (date != current) {
        date = current;
        await _watch();
      }
      connected = true;
      if (workspace != null &&
          workDate == date &&
          !uncertain &&
          claim != null &&
          !fenced) {
        final b = branches
            .where((b) => b['branch'] == workspace!['branch'])
            .firstOrNull;
        final sections = List<Map<String, dynamic>>.from(
          b?['sections'] as List? ?? [],
        );
        final own = sections
            .where((s) => s['category'] == workspace!['category'])
            .firstOrNull;
        if (own != null &&
            (own['phase'] != 'working' ||
                own['verifier'] != workspace!['verifier'])) {
          unawaited(heartbeat());
        }
      }
    } catch (_) {
      connected = false;
    } finally {
      _reading = false;
      changed();
      if (_again && !_disposed) {
        _again = false;
        unawaited(refresh());
      }
    }
  }

  Future<void> acquire(String branch, String category, String verifier) async {
    if (busy || hasWork) return;
    await _run(() async {
      // Persist claim intent first: a lost response is resumed with this device/name.
      final intent = {
        'branch': branch,
        'movement_date': date,
        'category': category,
        'verifier': verifier,
        'catalog': <dynamic>[],
        'counts': <dynamic>[],
        'claim_pending': true,
      };
      await _save(intent);
      await resumeClaim();
    });
  }

  Future<void> resumeClaim() async {
    final j = Map<String, dynamic>.from(
      await gateway.rpc('mobile_verify', {
            'p_action': 'claim',
            'p_branch': workspace!['branch'],
            'p_date': workDate,
            'p_category': workspace!['category'],
            'p_verifier': workspace!['verifier'],
            'p_client': client,
          })
          as Map,
    );
    await _save(j);
    fenced = false;
    connected = true;
  }

  Future<void> abandonUnclaimed() async {
    // Only after an authoritative conflict/denial. Never discard an uncertain claim.
    if (workspace?['claim_rejected'] == true) await _save(null);
  }

  Future<void> archiveFencedWork() async {
    if (!fenced || busy || _savingCount || workspace == null) return;
    final archive = '$_key:archive:${const Uuid().v4()}';
    if (!await _prefs!.setString(archive, jsonEncode(workspace))) {
      throw StateError('Could not archive saved work.');
    }
    await _save(null);
    fenced = false;
  }

  Future<void> heartbeat() async {
    if (_disposed ||
        !_foreground ||
        !hasWork ||
        claim == null ||
        uncertain ||
        busy ||
        _heartbeating ||
        fenced) {
      return;
    }
    _heartbeating = true;
    try {
      await gateway.rpc('mobile_verify', _params('heartbeat'));
      connected = true;
    } on PostgrestException catch (e) {
      if (e.code == 'PT409' || e.code == '42501') {
        fenced = true;
        message = 'Ownership changed. Keep saved counts and contact Store.';
      } else {
        connected = false;
      }
    } catch (_) {
      connected = false;
    } finally {
      _heartbeating = false;
      changed();
    }
  }

  Future<void> record(
    BlindProduct product,
    String barcode,
    num qty, {
    bool replace = false,
  }) async {
    if (busy || _savingCount || fenced || uncertain || claim == null) {
      throw StateError(
        'This scan is locked. Recover synchronization or contact Store.',
      );
    }
    if (!qty.isFinite ||
        qty < 0 ||
        qty > 10000000 ||
        !lookup(barcode).any((p) => p.code == product.code)) {
      throw StateError('Enter a valid scanned count.');
    }
    final rows = counts.where((r) => r['item_code'] != product.code).toList();
    final total = replace ? qty : quantity(product.code) + qty;
    if (total > 10000000) throw StateError('Count is too large.');
    rows.add({'item_code': product.code, 'qty': total, 'barcode': barcode});
    _savingCount = true;
    try {
      await _save({...workspace!, 'counts': rows});
    } finally {
      _savingCount = false;
    }
  }

  Future<void> removeCount(String code) async {
    if (busy || _savingCount || fenced || uncertain || claim == null) {
      throw StateError(
        'This scan is locked. Recover synchronization or contact Store.',
      );
    }
    final rows = counts.where((row) => row['item_code'] != code).toList();
    if (rows.length == counts.length) return;
    _savingCount = true;
    try {
      await _save({...workspace!, 'counts': rows});
    } finally {
      _savingCount = false;
    }
  }

  Future<void> restartCounts() async {
    if (busy || _savingCount || fenced || uncertain || claim == null) {
      throw StateError('Recover this scan before starting again.');
    }
    if (counts.isEmpty) return;
    _savingCount = true;
    try {
      // Preserve the old counted evidence before clearing the active draft.
      final archive = '$_key:archive:${const Uuid().v4()}';
      if (!await _prefs!.setString(archive, jsonEncode(workspace))) {
        throw StateError('Could not preserve the previous counts.');
      }
      await _save({...workspace!, 'counts': <Map<String, dynamic>>[]});
    } finally {
      _savingCount = false;
    }
  }

  Future<void> synchronize({bool leave = false}) async {
    if (_savingCount) return;
    await _run(() async {
      if (workspace?['claim_pending'] == true) {
        await resumeClaim();
        return;
      }
      if (!uncertain) {
        final p = {
          ..._params(leave ? 'leave' : 'finish'),
          'p_counts': counts,
          'p_request': const Uuid().v4(),
        };
        await _save({...workspace!, 'pending': p});
      }
      final frozen = Map<String, dynamic>.from(workspace!['pending'] as Map);
      await gateway.rpc('mobile_verify', frozen);
      // If disk cleanup fails, the identical receipt is recoverable next time.
      await _save(null);
      fenced = false;
      message = 'Scanning saved successfully.';
      unawaited(refresh());
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    message = '';
    changed();
    try {
      await action();
      connected = true;
    } on PostgrestException catch (e) {
      if (workspace?['claim_pending'] == true &&
          ['PT409', '42501', '22023'].contains(e.code)) {
        await _save({...workspace!, 'claim_rejected': true});
      } else if (claim != null && e.code == 'PT409') {
        fenced = true;
      }
      message = e.message;
      rethrow;
    } catch (_) {
      connected = false;
      message =
          'Connection interrupted. Saved counts stay on this device. Retry the original request.';
      rethrow;
    } finally {
      busy = false;
      changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _live?.cancel();
    _coalesce?.cancel();
    _heartbeat?.cancel();
    _cycleBoundary?.cancel();
    super.dispose();
  }
}

String _normalizeBarcode(String value) {
  var normalized = value.trim();
  if (normalized.endsWith('.0')) {
    normalized = normalized.substring(0, normalized.length - 2);
  }
  return normalized.replaceAll(RegExp(r'\s+'), '');
}
