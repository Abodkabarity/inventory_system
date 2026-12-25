import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

export 'employee_id.dart';

/// Preparation references and order ceilings are validation-only, never UI hints.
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
          'mobile-verify-live:$date',
          opts: RealtimeChannelConfig(
            private: true,
            enabled: true,
            key: const Uuid().v4(),
          ),
        );
        for (final table in [
          'mobile_pick_category_status',
          'mobile_pick_verification_status',
          'mobile_pick_reservation_updates',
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

class VerificationCountError implements Exception {
  static const invalidQuantity =
      'The entered quantity is invalid. Please check and try again.';
  final String message;
  const VerificationCountError([this.message = invalidQuantity]);
  @override
  String toString() => message;
}

class UnscannedProduct {
  final String code, name;
  const UnscannedProduct(this.code, this.name);
}

class VerificationMissingScans implements Exception {
  static const message =
      'These products were prepared but not scanned. Please check and scan them before finishing.';
  final List<UnscannedProduct> products;
  VerificationMissingScans(Iterable<UnscannedProduct> products)
    : products = List.unmodifiable(products);
  @override
  String toString() => message;
}

class VerificationShortCount {
  final num expected, total;
  const VerificationShortCount({required this.expected, required this.total});
}

class VerificationController extends ChangeNotifier {
  final VerificationGateway gateway;
  // Mobile is current-cycle only; Store's history/review behavior stays separate.
  final String Function()? activeCycleDate;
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
  bool? _preparationComplete;
  String? _preparationVersion;
  // Fence delayed metadata replies, including readiness-only changes where the
  // preparation-line version is unchanged (for example an offline-claim release).
  int _preparationEpoch = 0;
  Future<void>? _comparisonTask;
  Future<void>? _aligning;
  bool _foreground = true;
  StreamSubscription<void>? _live;
  Timer? _coalesce, _heartbeat, _cycleBoundary;
  VerificationController(this.gateway, this.date, {this.activeCycleDate});
  bool get _expired =>
      activeCycleDate != null && workDate != activeCycleDate!();
  void _requireCurrentCycle() {
    if (_expired) {
      throw StateError(
        'This work cycle has ended. Open the current work cycle.',
      );
    }
  }

  Future<void> _alignCycle() async {
    if (_aligning != null) return _aligning;
    final task = _alignCycleOnce();
    _aligning = task;
    try {
      await task;
    } finally {
      _aligning = null;
    }
  }

  Future<void> _alignCycleOnce() async {
    if (activeCycleDate == null) return;
    final current = activeCycleDate!();
    if (date != current) {
      date = current;
      branches = [];
      if (_live != null) await _watch();
    }
    if (workspace != null && _expired && !busy && !_savingCount) {
      await _save(null, archiveExpired: true);
      fenced = false;
      message = 'A new work cycle has started.';
    }
  }

  String get _key => 'blind-verification-v1:${gateway.account}';
  List<BlindProduct> get products => ((workspace?['catalog'] as List?) ?? [])
      .map((j) => BlindProduct(Map<String, dynamic>.from(j as Map)))
      .toList();
  List<Map<String, dynamic>> get counts =>
      List<Map<String, dynamic>>.from(workspace?['counts'] as List? ?? []);
  bool get uncertain => workspace?['pending'] != null;
  bool get hasWork => workspace != null;
  bool get preparationComplete =>
      _preparationComplete ?? workspace?['preparation_complete'] == true;
  bool get canFinish => preparationComplete && claim != null && !fenced;
  static const waitingForPreparation =
      'Preparation is in progress. Keep scanning. Finish unlocks after the preparer confirms and uploads the full section.';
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
      _preparationComplete = workspace?['preparation_complete'] as bool?;
      _preparationVersion = workspace?['preparation_version'] as String?;
      _preparationEpoch++;
      _buildIndex();
    }
    await _alignCycle();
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

  Future<void> _save(
    Map<String, dynamic>? next, {
    bool archiveExpired = false,
  }) async {
    if (activeCycleDate != null &&
        (next ?? workspace) != null &&
        (next ?? workspace)!['movement_date'] != activeCycleDate!()) {
      archiveExpired = true;
    }
    if (archiveExpired) {
      final evidence = next ?? workspace;
      if (evidence != null &&
          !await _prefs!.setString(
            '$_key:archive:${const Uuid().v4()}',
            jsonEncode(evidence),
          )) {
        throw StateError('Could not close the previous work cycle. Retry.');
      }
      next = null;
    }
    final ok = next == null
        ? await _prefs!.remove(_key)
        : await _prefs!.setString(_key, jsonEncode(next));
    if (!ok) {
      throw StateError(
        'Could not save on this device. Your previous count is unchanged.',
      );
    }
    if (next == null || workspace?['claim_id'] != next['claim_id']) {
      _preparationComplete = next?['preparation_complete'] as bool?;
      _preparationVersion = next?['preparation_version'] as String?;
      _preparationEpoch++;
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
  Map<String, dynamic> _params(String action) {
    _requireCurrentCycle();
    return {
      'p_action': action,
      'p_branch': workspace!['branch'],
      'p_date': workDate,
      'p_category': workspace!['category'],
      'p_verifier': workspace!['verifier'],
      'p_client': client,
      'p_claim': claim,
      'p_generation': workspace!['generation'],
    };
  }

  Future<void> refresh() async {
    if (!_foreground) return;
    if (_reading || _disposed) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      await _alignCycle();
      final metadataEpoch = _preparationEpoch;
      final metadataClaim = claim;
      final data = Map<String, dynamic>.from(
        await gateway.rpc('mobile_verify_directory', {'p_date': date}) as Map,
      );
      branches = List<Map<String, dynamic>>.from(data['branches'] as List);
      final current = data['movement_date'] as String;
      if (activeCycleDate != null && current != activeCycleDate!()) {
        branches = [];
        await _alignCycle();
        return;
      }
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
            own['preparation_complete'] is bool &&
            claim == metadataClaim &&
            _preparationEpoch == metadataEpoch) {
          _preparationComplete = own['preparation_complete'] as bool;
          _preparationVersion = own['preparation_version'] as String?;
          _preparationEpoch++;
          if (!_savingCount &&
              ((preparationComplete && !_hasPreparedReference) ||
                  (_preparationVersion != null &&
                      workspace?['preparation_version'] !=
                          _preparationVersion))) {
            await _refreshComparison();
          }
        }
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
    await _alignCycle();
    _requireCurrentCycle();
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
      if (workspace == null) return;
      await resumeClaim();
    });
  }

  Future<void> resumeClaim() async {
    _requireCurrentCycle();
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
    // A resumed claim can keep its id while preparation has finished. Persisting
    // the response alone must not leave the in-memory early-counting flag false.
    if (workspace != null && claim == j['claim_id']) {
      _preparationComplete = j['preparation_complete'] as bool?;
      _preparationVersion = j['preparation_version'] as String?;
      _preparationEpoch++;
    }
    fenced = false;
    connected = true;
    changed();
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
    await _alignCycle();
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
    if (_expired) return;
    _heartbeating = true;
    try {
      final originalClaim = claim;
      final metadataEpoch = _preparationEpoch;
      final response = await gateway.rpc('mobile_verify', _params('heartbeat'));
      if (claim == originalClaim &&
          _preparationEpoch == metadataEpoch &&
          response is Map &&
          response['preparation_complete'] is bool) {
        _preparationComplete = response['preparation_complete'] as bool;
        _preparationVersion = response['preparation_version'] as String?;
        _preparationEpoch++;
        if (!_savingCount && response.containsKey('prepared_counts')) {
          await _refreshComparison(response: response);
        }
      }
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

  static const productNotUploaded =
      'This product is not uploaded yet. Ask the preparer to upload it, then scan again.';

  Future<void> requireProductUpload(BlindProduct product) async {
    _requireCurrentCycle();
    final originalClaim = claim;
    if (originalClaim == null || fenced || uncertain) {
      throw StateError('This scan is locked. Recover synchronization.');
    }
    if (_comparisonTask != null) await _comparisonTask;
    if (!_hasPreparedReference ||
        !(workspace?['prepared_counts'] as Map).containsKey(product.code)) {
      try {
        await _refreshComparison(duringSave: true);
      } on PostgrestException {
        rethrow;
      } catch (_) {
        throw const VerificationCountError(productNotUploaded);
      }
    }
    if (_disposed || claim != originalClaim || fenced || uncertain) {
      throw StateError('This scan is locked. Recover synchronization.');
    }
    _requireCurrentCycle();
    final prepared = (workspace?['prepared_counts'] as Map?)?[product.code];
    if (!_hasPreparedReference || prepared is! num || !prepared.isFinite) {
      throw const VerificationCountError(productNotUploaded);
    }
  }

  Future<bool> record(
    BlindProduct product,
    String barcode,
    num qty, {
    bool replace = false,
    Future<bool> Function(VerificationShortCount)? reviewShort,
  }) async {
    if (_comparisonTask != null) await _comparisonTask;
    _requireCurrentCycle();
    if (busy || _savingCount || fenced || uncertain || claim == null) {
      throw StateError(
        'This scan is locked. Recover synchronization or contact Store.',
      );
    }
    if (!qty.isFinite || qty < 0 || qty > 10000000) {
      throw const VerificationCountError();
    }
    if (!lookup(barcode).any((p) => p.code == product.code)) {
      throw StateError('Enter a valid scanned count.');
    }
    _savingCount = true;
    try {
      final originalClaim = claim;
      await _ensureCountLimits();
      await requireProductUpload(product);
      if (claim != originalClaim || fenced || uncertain) {
        throw StateError('This scan is locked. Recover synchronization.');
      }
      _requireCurrentCycle();
      // Always read our current stored total, never a UI-supplied previous Qty.
      final total = replace ? qty : quantity(product.code) + qty;
      final limit = (workspace!['count_limits'] as Map)[product.code];
      if (limit is! num ||
          !limit.isFinite ||
          total > limit ||
          !total.isFinite ||
          total > 10000000) {
        throw const VerificationCountError();
      }
      if (reviewShort != null) {
        if ((preparationComplete && !_hasPreparedReference) ||
            (_preparationVersion != null &&
                workspace?['preparation_version'] != _preparationVersion)) {
          await _refreshComparison(duringSave: true);
        }
        if (claim != originalClaim || fenced || uncertain) {
          throw StateError('This scan is locked. Recover synchronization.');
        }
        if (preparationComplete && !_hasPreparedReference) {
          throw const VerificationCountError(
            'Connect once to check preparation. Your entered quantity is unchanged.',
          );
        }
        final prepared = (workspace?['prepared_counts'] as Map?)?[product.code];
        if ((preparationComplete && prepared == null) ||
            (prepared != null && (prepared is! num || !prepared.isFinite))) {
          throw const VerificationCountError();
        }
        if (prepared is num && total != prepared) {
          // There is no confirmation bypass, for either a lower or higher total.
          await reviewShort(
            VerificationShortCount(expected: prepared, total: total),
          );
          _requireCurrentCycle();
          if (_disposed ||
              claim != originalClaim ||
              fenced ||
              uncertain ||
              (replace ? qty : quantity(product.code) + qty) != total ||
              (workspace?['count_limits'] as Map?)?[product.code] != limit) {
            throw StateError(
              'This scan changed. Review the product and try again.',
            );
          }
          return false;
        }
      }
      final rows = counts.where((r) => r['item_code'] != product.code).toList();
      rows.add({'item_code': product.code, 'qty': total, 'barcode': barcode});
      await _save({...workspace!, 'counts': rows});
      return true;
    } finally {
      _savingCount = false;
      await _alignCycle();
    }
  }

  bool get _hasPreparedReference =>
      workspace?['prepared_counts'] is Map &&
      workspace?['preparation_version'] is String &&
      (_preparationVersion == null ||
          workspace?['preparation_version'] == _preparationVersion);

  Future<void> _refreshComparison({
    Map? response,
    bool duringSave = false,
  }) async {
    if (_comparisonTask != null) return _comparisonTask;
    if (workspace == null ||
        uncertain ||
        fenced ||
        claim == null ||
        (_savingCount && !duringSave)) {
      return;
    }
    final originalClaim = claim;
    final originalVersion = _preparationVersion;
    final originalEpoch = _preparationEpoch;
    final task = () async {
      final result =
          response ?? await gateway.rpc('mobile_verify', _params('limits'));
      if (_disposed ||
          _expired ||
          claim != originalClaim ||
          workspace == null ||
          uncertain ||
          fenced) {
        return;
      }
      if (result is! Map || _preparationEpoch != originalEpoch) return;
      if (_preparationVersion != originalVersion &&
          result['preparation_version'] != _preparationVersion) {
        return;
      }
      final next = {...workspace!};
      for (final key in [
        'count_limits',
        'prepared_counts',
        'preparation_version',
        'preparation_complete',
      ]) {
        if (result.containsKey(key)) next[key] = result[key];
      }
      await _save(next);
      _preparationComplete =
          result['preparation_complete'] as bool? ?? _preparationComplete;
      _preparationVersion =
          result['preparation_version'] as String? ?? _preparationVersion;
      _preparationEpoch++;
    }();
    _comparisonTask = task;
    try {
      await task;
    } on PostgrestException catch (e) {
      if (e.code == 'PT409' || e.code == '42501') {
        fenced = true;
        message = 'Ownership changed. Keep saved counts and contact Store.';
        changed();
      }
      rethrow;
    } finally {
      _comparisonTask = null;
    }
  }

  Future<void> _ensureCountLimits() async {
    if (workspace?['count_limits'] is Map) return;
    // Upgrade an old downloaded session once online, without reclaiming it or
    // replacing unsynced counts. Subsequent scans, including offline, are local.
    final originalClaim = claim;
    final metadataEpoch = _preparationEpoch;
    try {
      final response = await gateway.rpc('mobile_verify', _params('limits'));
      if (claim != originalClaim || fenced || uncertain || workspace == null) {
        throw StateError('Verification ownership changed.');
      }
      if (response is! Map || response['count_limits'] is! Map) {
        throw const VerificationCountError(
          'Connect and reopen this section to validate counted quantities.',
        );
      }
      if (_preparationEpoch != metadataEpoch) {
        if (workspace?['count_limits'] is Map) return;
        throw const VerificationCountError(
          'Preparation changed. Please check and save again.',
        );
      }
      await _refreshComparison(response: response, duringSave: true);
    } on PostgrestException catch (e) {
      if (e.code == 'PT409' || e.code == '42501') {
        fenced = true;
        changed();
        rethrow;
      }
      throw const VerificationCountError(
        'Connect and reopen this section to validate counted quantities.',
      );
    } on TimeoutException {
      throw const VerificationCountError(
        'Connect once to validate this saved session. Your counts are unchanged.',
      );
    }
  }

  Future<void> removeCount(String code) async {
    if (_comparisonTask != null) await _comparisonTask;
    _requireCurrentCycle();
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
      await _alignCycle();
    }
  }

  Future<void> restartCounts() async {
    if (_comparisonTask != null) await _comparisonTask;
    _requireCurrentCycle();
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
      await _alignCycle();
    }
  }

  Future<void> synchronize({bool leave = false}) async {
    if (_comparisonTask != null) await _comparisonTask;
    _requireCurrentCycle();
    if (!leave &&
        !uncertain &&
        workspace?['claim_pending'] != true &&
        !canFinish) {
      throw StateError(waitingForPreparation);
    }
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
      if (workspace == null) return;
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
      if (e.code == 'PT422' && workspace?['pending'] != null) {
        // Definitive refusal: no receipt committed. Preserve counts for editing.
        await _save({
          ...workspace!,
          'pending': null,
          'count_limits': null,
          'prepared_counts': null,
          'preparation_version': null,
        });
        final uploadNeeded = e.message == productNotUploaded;
        message = uploadNeeded
            ? productNotUploaded
            : VerificationCountError.invalidQuantity;
        connected = true;
        throw VerificationCountError(message);
      }
      if (e.code == 'PT425' && workspace?['pending']?['p_action'] == 'finish') {
        // A definitive early-finish refusal did not commit a receipt. Let the
        // verifier keep counting instead of trapping them in synchronization.
        await _save({...workspace!, 'pending': null});
        Map? detail;
        try {
          final value = e.details is String
              ? jsonDecode(e.details as String)
              : e.details;
          if (value is Map) detail = value;
        } catch (_) {
          /* Legacy preparation-not-ready error has no JSON detail. */
        }
        if (detail?['reason'] == 'unscanned_prepared' &&
            detail?['items'] is List) {
          final products = <UnscannedProduct>[
            for (final item in detail!['items'] as List)
              if (item is Map &&
                  item['item_code'] is String &&
                  item['name'] is String)
                UnscannedProduct(
                  item['item_code'] as String,
                  item['name'] as String,
                ),
          ];
          if (products.isNotEmpty) {
            message = VerificationMissingScans.message;
            connected = true;
            throw VerificationMissingScans(products);
          }
        }
        _preparationComplete = false;
        _preparationEpoch++;
      }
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
      await _alignCycle();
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
