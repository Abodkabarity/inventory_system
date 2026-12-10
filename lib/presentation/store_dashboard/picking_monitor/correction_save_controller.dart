import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'correction_attempt.dart';
import 'picking_monitor_models.dart';
import 'picking_monitor_repository.dart';

class CorrectionSaveController extends ChangeNotifier {
  final PickingMonitorRepository repository;
  final MonitorItem item;
  CorrectionSaveController(this.repository, this.item);
  bool busy = true,
      uncertain = false,
      superseded = false,
      conflict = false,
      _disposed = false;
  String error = '';
  CorrectionAttempt? attempt;
  Map<String, dynamic>? receipt;
  bool get locked => busy || uncertain || receipt != null || conflict;
  MonitorItem get originalItem => attempt?.item ?? item;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    try {
      attempt = await repository.pendingCorrection(item.lineId!);
      if (_disposed) return;
      if (attempt != null) {
        uncertain = true;
        await _check();
      } else if (!item.editable) {
        conflict = true;
        error =
            'This result is read only. Refresh the order to see its latest status.';
      }
    } catch (_) {
      error =
          'Could not check an earlier save. Reopen this item before saving.';
      conflict = true;
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> save(num qty, String outcome, bool returned, String note) async {
    if (locked || attempt != null) return;
    final frozen = CorrectionAttempt(
      requestId: const Uuid().v4(),
      item: item,
      qty: qty,
      outcome: outcome,
      returned: returned,
      note: note,
    );
    busy = true;
    error = '';
    _notify();
    try {
      await repository.rememberCorrection(frozen);
      attempt = frozen;
      if (_disposed) return;
    } catch (_) {
      busy = false;
      error = 'Could not start this save. Please try again.';
      _notify();
      return;
    }
    await _send();
  }

  Future<void> retry() async {
    if (busy || !uncertain || attempt == null) return;
    busy = true;
    error = '';
    _notify();
    await _send(recovering: true);
  }

  Future<void> check() async {
    if (busy || !uncertain || attempt == null) return;
    busy = true;
    error = '';
    _notify();
    await _check();
    busy = false;
    _notify();
  }

  Future<void> _send({bool recovering = false}) async {
    final a = attempt!;
    try {
      final result = await repository.correct(
        a.item,
        a.qty,
        a.outcome,
        a.returned,
        a.requestId,
        a.note,
      );
      if (_disposed) return;
      // A replay can return an old receipt after another reviewer changed Qty.
      if (recovering) {
        await _check();
      } else {
        await _accept(result, false);
      }
    } on PostgrestException catch (e) {
      if (_disposed) return;
      if (recovering && e.code == '42501') {
        // Revoked access can precede the replay receipt lookup. It cannot
        // establish whether the earlier request committed while access existed.
        uncertain = true;
        await _check();
      } else if ({'PT409', '22023', '42501'}.contains(e.code)) {
        // These are transactional server rejections, not transport timeouts.
        uncertain = false;
        conflict = true;
        error = e.code == '42501'
            ? 'Your access to this result changed. Close and refresh.'
            : e.message;
        try {
          await repository.clearCorrection(a.item.lineId!, a.requestId);
        } catch (_) {}
      } else {
        uncertain = true;
        await _check();
      }
    } catch (_) {
      if (!_disposed) {
        uncertain = true;
        await _check();
      }
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> _check() async {
    final a = attempt!;
    try {
      final result = await repository.correctionStatus(
        a.item.lineId!,
        a.requestId,
      );
      if (_disposed) return;
      if (result['state'] == 'saved') {
        await _accept(
          Map<String, dynamic>.from(result['response'] as Map),
          result['superseded'] == true,
        );
      } else {
        uncertain = true;
        error =
            'The save is not confirmed yet. Check again or retry the same save.';
      }
    } on PostgrestException catch (e) {
      if (!_disposed) {
        uncertain = true;
        error = e.code == '42501'
            ? 'Access changed. Sign in with the original account to check this save.'
            : 'Could not confirm the save yet. Please check again.';
      }
    } catch (_) {
      if (!_disposed) {
        uncertain = true;
        error =
            'Connection lost. The save may have completed. Check its status before continuing.';
      }
    }
  }

  Future<void> _accept(Map<String, dynamic> value, bool newer) async {
    final a = attempt!;
    if (value['line_id'] != a.item.lineId ||
        value['qty'] != a.qty ||
        value['revision'] is! num ||
        (value['revision'] as num) <= a.item.revision ||
        value['batches'] is! List) {
      uncertain = true;
      error = 'Could not verify the saved result. Please check again.';
      return;
    }
    receipt = value;
    superseded = newer;
    uncertain = false;
    error = '';
    try {
      await repository.clearCorrection(a.item.lineId!, a.requestId);
    } catch (_) {
      /* Keep receipt visible; a retained recovery entry is safe. */
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
