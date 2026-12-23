import 'export_section_finish.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'picking_monitor_models.dart';
import 'picking_monitor_repository.dart';

/// Coalesces live events; only the open branch's product list is read on demand.
class PickingMonitorController extends ChangeNotifier {
  final PickingMonitorRepository repository;
  PickingMonitorController(this.repository);
  String date = '', error = '';
  bool loading = false,
      connected = false,
      disposed = false,
      _reading = false,
      _again = false,
      _foreground = true;
  int _epoch = 0;
  List<MonitorBranch> branches = [];
  DateTime? lastSync;
  DateTime? stockUpdatedAt;
  StreamSubscription<MonitorSignal>? _subscription;
  Timer? _debounce, _expiry;
  Future<void> start(String selectedDate) async {
    _epoch++;
    final epoch = _epoch;
    date = selectedDate;
    branches = [];
    lastSync = null;
    error = '';
    connected = false;
    _reading = false;
    _again = false;
    _debounce?.cancel();
    _expiry?.cancel();
    await _subscription?.cancel();
    if (disposed || epoch != _epoch) return;
    _subscription = repository
        .watch(date)
        .listen(
          (event) {
            if (disposed || epoch != _epoch) return;
            if (event.connected != null) {
              connected = event.connected!;
              if (!connected) _expiry?.cancel();
              notifyListeners();
            }
            if (event.refresh && _foreground) schedule();
          },
          onError: (Object _) {
            if (!disposed && epoch == _epoch) {
              connected = false;
              _expiry?.cancel();
              notifyListeners();
            }
          },
        );
    await refresh();
  }

  void schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), refresh);
  }

  void foreground(bool value) {
    _foreground = value;
    if (!value) {
      _expiry?.cancel();
      _debounce?.cancel();
    } else {
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    if (disposed || !_foreground) return;
    if (_reading) {
      _again = true;
      return;
    }
    final epoch = _epoch;
    _reading = true;
    loading = branches.isEmpty;
    notifyListeners();
    try {
      final snapshot = await repository.load(date);
      if (disposed || epoch != _epoch) return;
      branches = snapshot.branches;
      stockUpdatedAt = snapshot.stockUpdatedAt;
      lastSync = snapshot.serverTime.toLocal();
      error = '';
      _expiry?.cancel();
      // Heartbeats remain private. Recheck one small summary only when a
      // displayed lease would expire, never poll product/stock tables.
      if (connected && _foreground) {
        final future =
            branches
                .expand((b) => b.sections)
                .expand(
                  (s) => [
                    s.leaseUntil,
                    if (s.verification['phase'] == 'working')
                      DateTime.tryParse(
                        '${s.verification['last_seen']}',
                      )?.add(const Duration(seconds: 120)),
                  ],
                )
                .whereType<DateTime>()
                .where((t) => t.isAfter(snapshot.serverTime))
                .toList()
              ..sort();
        if (future.isNotEmpty) {
          final delay =
              future.first.difference(snapshot.serverTime) +
              const Duration(milliseconds: 800);
          _expiry = Timer(delay, refresh);
        }
      }
    } catch (e) {
      if (!disposed && epoch == _epoch) {
        if (e is PostgrestException && e.code == '42501') {
          branches = [];
          connected = false;
          _expiry?.cancel();
          error = 'Active Store or Inventory access is required.';
        } else {
          error =
              'Could not refresh preparation. Check your connection and try again.';
        }
      }
    } finally {
      if (!disposed && epoch == _epoch) {
        _reading = false;
        loading = false;
        notifyListeners();
        if (_again) {
          _again = false;
          schedule();
        }
      }
    }
  }

  Future<List<ExportSectionFinish>> finishSectionsState(
    String branch,
    String selectedDate,
  ) async {
    if (disposed ||
        date != selectedDate ||
        repository is! ExportSectionFinishRepository) {
      throw StateError('Reopen the branch for the selected order date.');
    }
    final sections = await (repository as ExportSectionFinishRepository)
        .finishSectionsState(branch, selectedDate);
    if (disposed || date != selectedDate) {
      throw StateError('Order date changed. Reopen the branch.');
    }
    return sections;
  }

  Future<void> finishSections(
    String branch,
    String selectedDate,
    List<ExportSectionFinish> sections,
  ) async {
    if (disposed ||
        date != selectedDate ||
        repository is! ExportSectionFinishRepository) {
      throw StateError('Reopen the branch for the selected order date.');
    }
    await (repository as ExportSectionFinishRepository).finishSections(
      branch,
      selectedDate,
      sections,
    );
    if (!disposed && date == selectedDate) await refresh();
  }

  Future<void> finishBranch(String branch) async {
    final selectedDate = date;
    if (repository is! BranchFinishRepository) {
      throw StateError('Branch finishing is unavailable.');
    }
    await (repository as BranchFinishRepository).finishBranch(
      branch,
      selectedDate,
    );
    if (!disposed && date == selectedDate) await refresh();
  }

  @override
  void dispose() {
    disposed = true;
    _epoch++;
    _debounce?.cancel();
    _expiry?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
