import 'dart:async';

import '../../core/config/branch_near_expiry_edit_config.dart';
import '../../core/config/data_batch_config.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/store_branch_identity_registry.dart';
import '../../core/utils/branch_near_expiry_excel.dart';
import '../../core/utils/stock_excel_export.dart';
import '../../data/repositories/branch_near_expiry_repository.dart';
import '../../domain/entities/branch_near_expiry.dart';
import 'branch_expiry_entry_editor.dart';
import 'branch_expiry_count_page.dart';
import 'branch_expiry_style.dart';
import 'branch_expiry_review_grid.dart';
import 'branch_expiry_dashboard_ui.dart';
import 'branch_expiry_order_return_button.dart';
import 'branch_expiry_catalog_loading.dart';
import 'branch_expiry_confirmation_review.dart';
import 'branch_expiry_project_picker.dart';
import 'other_expiry_month_picker.dart';
import '../../domain/entities/branch_expiry_duplicate_draft.dart';

class BranchNearExpiryPage extends StatefulWidget {
  final String branchName;
  final VoidCallback? onBack;
  final BranchNearExpiryRepository? repository;
  final DateTime Function()? now;
  final DateTime? initialMonth;
  const BranchNearExpiryPage({
    super.key,
    required this.branchName,
    this.onBack,
    this.repository,
    this.now,
    this.initialMonth,
  });
  @override
  State<BranchNearExpiryPage> createState() => _BranchNearExpiryPageState();
}

class _BranchNearExpiryPageState extends State<BranchNearExpiryPage> {
  late final BranchNearExpiryRepository _repo;
  BranchExpirySnapshot? _snapshot;
  List<BranchExpiryProduct> _products = const [];
  BranchExpiryCatalogProgress? _catalogProgress;
  bool _loading = false, _busy = false, _duplicatesOnly = false;
  bool _countOpen = false, _needsReviewOnly = false, _editOpen = false;
  bool _newProjectOpen = false;
  bool _duplicateReviewOpen = false;
  bool _deleteProjectOpen = false, _projectWriteNeedsRefresh = false;
  late DateTime _selectedMonth;
  DateTime get _currentMonth {
    final now = (widget.now?.call() ?? DateTime.now()).toUtc().add(
      const Duration(hours: 4),
    );
    return DateTime(now.year, now.month);
  }

  bool get _history => _selectedMonth != _currentMonth;
  bool get _historyReadOnly =>
      _history && !BranchNearExpiryEditConfig.allowHistoricalEditing;
  bool get _editingAllowed =>
      !_historyReadOnly && _snapshot != null && !_snapshot!.confirmed;
  BranchExpiryDatePolicy get _expiryPolicy =>
      BranchExpiryDatePolicy(_currentMonth, _snapshot?.entries ?? const []);
  final _toolbarKey = GlobalKey();
  final _projectFocus = FocusNode();
  String _query = '';
  String? _project, _error, _projectError;
  final _search = TextEditingController();
  final _selectedIds = <String>{};
  final _gridKey = GlobalKey<BranchExpiryReviewGridState>();

  @override
  void initState() {
    super.initState();
    _repo =
        widget.repository ??
        SupabaseBranchNearExpiryRepository(Supabase.instance.client);
    if (widget.repository == null) {
      unawaited(StoreBranchIdentityRegistry.load(Supabase.instance.client));
    }
    final initial = widget.initialMonth ?? _currentMonth;
    _selectedMonth = DateTime(initial.year, initial.month);
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _projectFocus.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _catalogProgress = null;
      if (!silent) _error = null;
    });
    try {
      final snapshot = await _repo.load(
        widget.branchName,
        month: _selectedMonth,
      );
      List<BranchExpiryProduct> products = _products;
      String? catalogError;
      if (snapshot.entries.isNotEmpty) {
        try {
          products = await _repo.catalog(
            onProgress: (progress) {
              if (mounted) setState(() => _catalogProgress = progress);
            },
          );
        } catch (_) {
          products = const [];
          catalogError =
              'Could not load product unit conversions. Refresh to show combined BOX quantities.';
        }
      }
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _projectWriteNeedsRefresh = false;
        _projectError = _projectError != null && _hasPendingSave
            ? SupabaseBranchNearExpiryRepository.pendingSaveMessage
            : null;
        _products = products;
        _selectedIds.retainAll(snapshot.entries.map((e) => e.id));
        _loading = false;
        if (_project != null &&
            !snapshot.projects.any((p) => p['id'] == _project)) {
          _project = null;
        }
        _error = _hasPendingSave
            ? SupabaseBranchNearExpiryRepository.pendingSaveMessage
            : catalogError;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _message(e);
        if (_projectError != null) _projectError = _error;
      });
    }
  }

  bool get _hasPendingSave =>
      _repo is SupabaseBranchNearExpiryRepository && _repo.hasPendingSave;

  Future<void> _recoverSave() async {
    if (_busy || _loading || _repo is! SupabaseBranchNearExpiryRepository) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _repo.recoverPendingSave(widget.branchName);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          if (_projectError != null) _projectError = _error;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object e) {
    if (e is PostgrestException) {
      if (e.code == 'PGRST202' || e.code == '42883') {
        return 'Near Expiry review service is unavailable. Please refresh or contact Inventory.';
      }
      return e.message;
    }
    if (e is StateError) return e.message.toString();
    return 'Could not connect to Near Expiry. Please retry.';
  }

  Future<bool> _mutate(
    String action,
    Map<String, dynamic> payload, {
    ValueChanged<String>? onError,
  }) async {
    final snapshot = _snapshot;
    if (_hasPendingSave) {
      onError?.call(SupabaseBranchNearExpiryRepository.pendingSaveMessage);
      setState(
        () => _error = SupabaseBranchNearExpiryRepository.pendingSaveMessage,
      );
      return false;
    }
    if (_historyReadOnly ||
        _busy ||
        _loading ||
        snapshot == null ||
        snapshot.confirmed ||
        (_history && const ['create_project', 'confirm'].contains(action)) ||
        (!snapshot.backendReady &&
            !const [
              'add',
              'create_project',
              'update',
              'delete',
            ].contains(action))) {
      return false;
    }
    final expiryError = _validateExpiryChanges(action, payload, snapshot);
    if (expiryError != null) {
      if (onError == null) {
        setState(() => _error = expiryError);
      } else {
        onError(expiryError);
      }
      return false;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _repo.mutate(widget.branchName, snapshot.revision, action, {
        ...payload,
        'month': DateFormat('yyyy-MM-dd').format(snapshot.month),
        if (!snapshot.backendReady) 'source_token': snapshot.sourceToken,
      });
      await _load();
      if (!mounted) return true;
      if (!_countOpen) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ExpiryStyle.teal,
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.fromLTRB(20, 0, 20, 100),
            duration: const Duration(seconds: 2),
            content: Text(
              action == 'confirm'
                  ? 'Month confirmed. All entries are now permanently locked.'
                  : 'Changes saved.',
            ),
          ),
        );
      }
      return true;
    } catch (e) {
      final error = _message(e);
      await _load(silent: true);
      if (mounted) {
        if (onError == null) {
          setState(() => _error = error);
        } else {
          onError(error);
        }
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _validateExpiryChanges(
    String action,
    Map<String, dynamic> payload,
    BranchExpirySnapshot snapshot,
  ) {
    if (!const ['add', 'update', 'import_excel'].contains(action)) return null;
    final policy = _expiryPolicy;
    final byId = {for (final entry in snapshot.entries) entry.id: entry};
    final changes = action == 'import_excel'
        ? List<Map<String, dynamic>>.from(payload['changes'] as List)
        : [payload];
    for (final change in changes) {
      if (change['action'] == 'delete' || change['remove'] == true) continue;
      final row = byId[change['id']];
      final project = change['session_id']?.toString() ?? row?.sessionId;
      final expiry = DateTime.tryParse('${change['expiry_date']}');
      if (project != null &&
          expiry != null &&
          !policy.allows(project, expiry) &&
          !isSupportedOtherExpiryMonth(expiry)) {
        return '${action == 'import_excel' ? 'Excel row ${change['excel_row']}: ' : ''}${policy.guidance}';
      }
    }
    return null;
  }

  Future<bool> _ask(
    String title,
    String body,
    String label, {
    bool danger = false,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 18,
          shadowColor: const Color(0xFF12365A).withValues(alpha: .20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: const BorderSide(color: Color(0xFFDCEBFA)),
          ),
          titlePadding: const EdgeInsets.fromLTRB(28, 26, 28, 4),
          contentPadding: const EdgeInsets.fromLTRB(28, 14, 28, 8),
          actionsPadding: const EdgeInsets.fromLTRB(20, 8, 24, 22),
          title: Text(
            title,
            style: const TextStyle(
              color: ExpiryStyle.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(
              body,
              style: const TextStyle(color: ExpiryDashboard.ink, height: 1.6),
            ),
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 13,
                ),
              ),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: danger
                    ? Colors.red.shade700
                    : ExpiryStyle.primary,
                foregroundColor: Colors.white,
                disabledForegroundColor: Colors.white.withValues(alpha: .78),
                disabledBackgroundColor:
                    (danger ? Colors.red.shade700 : ExpiryStyle.primary)
                        .withValues(alpha: .58),
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 13,
                ),
                shape: const StadiumBorder(),
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(label),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _confirm() async {
    await _openConfirmationReview();
  }

  Future<void> _deleteProject({String? projectId}) async {
    final snapshot = _snapshot;
    final id = projectId ?? _project;
    if (_deleteProjectOpen ||
        _busy ||
        _loading ||
        _hasPendingSave ||
        _projectWriteNeedsRefresh ||
        !_editingAllowed ||
        snapshot == null ||
        !snapshot.projectDeleteReady ||
        id == null) {
      return;
    }
    final project = snapshot.projects.where((p) => p['id'] == id).firstOrNull;
    if (project == null) return;
    final version = project['updated_at'];
    if (version == null) {
      _projectFailure(
        'Project details are incomplete. Refresh before deleting it.',
      );
      return;
    }
    final name = '${project['name']}';
    final count = snapshot.entries
        .where((e) => e.sessionId == id)
        .map((e) => e.itemCode)
        .toSet()
        .length;
    setState(() => _deleteProjectOpen = true);
    try {
      if (!await _ask(
            'Delete project "$name"?',
            'Delete project "$name" and its $count ${count == 1 ? 'product' : 'products'}? The project and its products will be removed from this month’s review and exports. You can use Undo before confirming this month.',
            'Delete project',
            danger: true,
          ) ||
          !mounted) {
        return;
      }
      if (_snapshot?.month != snapshot.month ||
          _snapshot?.revision != snapshot.revision ||
          (projectId == null && _project != id) ||
          !_editingAllowed) {
        _projectFailure(
          'This project changed. Refresh and check it before deleting.',
        );
        return;
      }
      final saved = await _mutate('delete_project', {
        'id': id,
        'expected_updated_at': version,
      });
      if (!mounted) return;
      if (!saved || identical(_snapshot, snapshot)) {
        _projectFailure(
          saved
              ? 'The project was deleted, but its latest details could not be loaded. Refresh to see the result and Undo. Do not delete it again.'
              : _error ??
                    'Could not delete this project. Refresh before trying again.',
        );
      }
    } finally {
      if (mounted) setState(() => _deleteProjectOpen = false);
    }
  }

  Future<void> _undoProject(
    BranchExpiryProjectUndo undo,
    DateTime month,
  ) async {
    final before = _snapshot;
    if (_busy ||
        _loading ||
        _hasPendingSave ||
        _projectWriteNeedsRefresh ||
        !_editingAllowed ||
        before == null ||
        !before.projectDeleteReady ||
        before.month != month ||
        before.projectUndo?.id != undo.id) {
      return;
    }
    final saved = await _mutate('restore_project', {'archive_id': undo.id});
    if (!mounted) return;
    if (!saved || identical(_snapshot, before)) {
      _projectFailure(
        saved
            ? 'The project was restored, but its latest details could not be loaded. Refresh to see the result. Do not use Undo again.'
            : _error ??
                  'Could not restore this project. Refresh before trying again.',
      );
    }
  }

  void _projectFailure(String message) {
    setState(() {
      _projectWriteNeedsRefresh = true;
      _projectError = message;
      _error = message;
    });
  }

  Future<String?> _chooseProject({bool startCreating = false}) async {
    if (_newProjectOpen ||
        _busy ||
        _loading ||
        !_editingAllowed ||
        _history ||
        _hasPendingSave) {
      return null;
    }
    setState(() => _newProjectOpen = true);
    try {
      return await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => BranchExpiryProjectPicker(
          branchName: widget.branchName,
          snapshot: () => _snapshot!,
          startCreating: startCreating,
          onCreate: _createProjectNamed,
          onDelete: (id) => _deleteProject(projectId: id),
          onUndo: _undoProject,
          errorMessage: () => _projectError ?? _error,
          onRefresh: () async {
            if (_hasPendingSave) {
              await _recoverSave();
            } else {
              await _load();
            }
          },
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _newProjectOpen = false);
      } else {
        _newProjectOpen = false;
      }
    }
  }

  Future<String?> _createProjectNamed(String name) async {
    if (_busy ||
        _loading ||
        !_editingAllowed ||
        _history ||
        name.trim().isEmpty) {
      return null;
    }
    final before = _snapshot!.projects.map((p) => p['id']).toSet();
    if (!await _mutate('create_project', {'name': name.trim()}) || !mounted) {
      return null;
    }
    final created = _snapshot!.projects
        .where((p) => !before.contains(p['id']) && p['name'] == name.trim())
        .singleOrNull;
    final id = created?['id']?.toString();
    if (id == null) {
      setState(
        () => _error =
            'Project created. Check latest projects and choose it to start scanning. Do not create it again.',
      );
    }
    return id;
  }

  Future<String?> _newProject({bool openScanner = true}) async {
    final id = await _chooseProject(startCreating: true);
    if (id != null && openScanner && !_countOpen && mounted) {
      await _count(initialProjectId: id);
    }
    return id;
  }

  Future<void> _count({String? initialProjectId}) async {
    if (_countOpen || _busy || _loading || !_editingAllowed || _history) return;
    initialProjectId ??= await _chooseProject();
    if (!mounted || initialProjectId == null || !_editingAllowed) return;
    final available = _snapshot!.projects
        .where((p) => const ['draft', 'imported'].contains(p['status']))
        .toList();
    if (!available.any((p) => p['id'] == initialProjectId)) {
      setState(
        () =>
            _error = 'This project is no longer open. Choose another project.',
      );
      return;
    }
    // Auto-refresh may update the revision while scanning; writes always use the
    // latest complete snapshot, and the server checks it before accepting a scan.
    _countOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => BranchExpiryCountPage(
            branchName: widget.branchName,
            repository: _repo,
            initialProjectId: initialProjectId,
            snapshot: () => _snapshot!,
            expiryPolicy: () => _expiryPolicy,
            onSave: (row) => _mutate('add', row),
            onEdit: _edit,
            onDelete: _deleteEntry,
            onDeleteUnits: _deleteUnits,
            onNewProject: () => _newProject(openScanner: false),
            onRefresh: () async {
              if (_hasPendingSave) {
                await _recoverSave();
              } else {
                await _load();
              }
            },
            errorMessage: () => _error,
          ),
        ),
      );
    } finally {
      _countOpen = false;
    }
  }

  Future<void> _edit(
    BranchExpiryEntry entry, {
    BranchExpiryEditField field = BranchExpiryEditField.all,
  }) async {
    if (_editOpen || _busy || _loading || !_editingAllowed) return;
    final snapshot = _snapshot!;
    final related = snapshot.entries
        .where((row) => _sameCountScope(entry, row))
        .toList();
    final projectOpen = snapshot.projects.any(
      (p) =>
          p['id'] == entry.sessionId &&
          const ['draft', 'imported'].contains(p['status']),
    );
    _editOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => BranchExpiryEntryEditor(
          entry: entry,
          related: related,
          field: field,
          allowedExpiryMonths: _expiryPolicy.optionsFor(entry.sessionId),
          loadProduct: projectOpen
              ? () async {
                  final products = await _repo.catalog();
                  return products
                      .where((product) => product.code == entry.itemCode)
                      .firstOrNull;
                }
              : null,
          onSave: (edits) async {
            if (!mounted) return 'Close and reopen the entry.';
            final latest = _snapshot;
            if (!_editingAllowed || latest?.month != snapshot.month) {
              return 'This month is no longer open for editing.';
            }
            // Check every original row, including unchanged units. Never allow a
            // fresh read to turn an edit into an accidental addition.
            for (final original in related) {
              final row = latest!.entries
                  .where((row) => row.id == original.id)
                  .firstOrNull;
              if (row == null ||
                  row.quantity != original.quantity ||
                  row.expiry != original.expiry ||
                  row.unit != original.unit ||
                  row.data['updated_at'] != original.data['updated_at']) {
                return 'This entry changed. Close and reopen it to edit.';
              }
            }
            if (latest!.entries
                    .where((row) => _sameCountScope(entry, row))
                    .length !=
                related.length) {
              return 'A new unit or entry was saved. Close and reopen this product before editing it.';
            }
            final changes = <Map<String, dynamic>>[];
            for (final edit in edits) {
              final target = edit.target;
              if (target != null &&
                  edit.quantity == target.quantity &&
                  edit.expiry == target.expiry) {
                continue;
              }
              changes.add({
                'excel_row': changes.length + 6,
                'action': target == null
                    ? 'add'
                    : edit.quantity == 0
                    ? 'delete'
                    : 'update',
                if (target == null) ...{
                  'session_id': entry.sessionId,
                  'item_code': entry.itemCode,
                  'unit_type': edit.unit,
                  'barcode': entry.barcode,
                } else ...{
                  'id': target.id,
                  ..._expected(target),
                },
                if (edit.quantity > 0) ...{
                  'quantity': edit.quantity,
                  'expiry_date': DateFormat('yyyy-MM-dd').format(edit.expiry),
                },
              });
            }
            if (changes.isEmpty) return null;
            if (changes.length > 1 && !latest.excelImportReady) {
              return 'Saving multiple units together is unavailable. Refresh the page and try again.';
            }
            String? error;
            final single = changes.singleOrNull;
            final saved = await _mutate(
              single == null ? 'import_excel' : single['action'] as String,
              single == null
                  ? {'changes': changes}
                  : {
                      ...single,
                      if (single['action'] == 'add') 'require_new_unit': true,
                    },
              onError: (message) => error = message,
            );
            return saved ? null : error ?? 'Could not save. Please try again.';
          },
        ),
      );
    } finally {
      _editOpen = false;
    }
  }

  bool _sameCountScope(BranchExpiryEntry a, BranchExpiryEntry b) =>
      a.sessionId == b.sessionId &&
      a.itemCode == b.itemCode &&
      a.batch == b.batch &&
      a.expiry.year == b.expiry.year &&
      a.expiry.month == b.expiry.month;

  Map<String, dynamic> _expected(BranchExpiryEntry e) => {
    'expected_quantity': e.quantity,
    'expected_expiry_date': e.data['expiry_date'],
    if (e.data['updated_at'] != null)
      'expected_updated_at': e.data['updated_at'],
  };

  List<BranchExpiryEntry> get _selectedRows {
    final visible =
        _gridKey.currentState?.visibleEntries ?? const <BranchExpiryEntry>[];
    return visible.where((e) => _selectedIds.contains(e.id)).toList();
  }

  bool get _canMergeSelected {
    final entries = _selectedRows;
    return entries.length >= 2 &&
        entries.every(
          (e) =>
              e.duplicateKey == entries.first.duplicateKey &&
              e.batch == entries.first.batch,
        );
  }

  Future<bool> _bulkReady() async {
    if (_snapshot?.backendReady == true) return true;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Review service unavailable'),
        content: const Text(
          'Bulk deletion, duplicate removal and merging are temporarily unavailable. Refresh the page and try again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    return false;
  }

  Future<void> _deleteSelected() async {
    final rows = _selectedRows;
    if (rows.isEmpty || _busy || _loading || !_editingAllowed) {
      return;
    }
    if (rows.length > 5000) {
      setState(() => _error = 'Select up to 5,000 rows per action.');
      return;
    }
    if (rows.length > 1 && !await _bulkReady()) return;
    if (!mounted ||
        !await _ask(
          'Delete selected entries?',
          'Delete exactly ${rows.length} selected row(s)? Other entries and quantities will stay unchanged.',
          'Delete selected',
          danger: true,
        )) {
      return;
    }
    final success = rows.length == 1
        ? await _mutate('delete', {
            'id': rows.single.id,
            ..._expected(rows.single),
          })
        : await _mutate('delete_selected', {
            'ids': rows.map((e) => e.id).toList(),
          });
    if (success && mounted) setState(_selectedIds.clear);
  }

  Future<void> _removeExactDuplicates() async {
    final s = _snapshot;
    if (s == null ||
        s.confirmed ||
        _historyReadOnly ||
        _busy ||
        _loading ||
        s.redundantExactCount == 0) {
      return;
    }
    if (!await _bulkReady() || !mounted) return;
    if (await _ask(
      'Remove all duplicates?',
      'Remove ${s.redundantExactCount} extra identical row(s) across ALL projects in this month, including rows hidden by filters. One row and its original quantity stay unchanged for each match. Product, name, barcode, unit, quantity and expiry month must all match.',
      'Remove all duplicates',
      danger: true,
    )) {
      final withBatch = s.entries.any((entry) => entry.batch.isNotEmpty);
      final deletedIds = s.exactDuplicates
          .expand((group) => group.skip(1))
          .map((entry) => entry.id)
          .toList();
      if (await _mutate(
            withBatch ? 'delete_selected' : 'remove_exact_duplicates',
            withBatch ? {'ids': deletedIds} : {},
          ) &&
          mounted) {
        setState(_selectedIds.clear);
      }
    }
  }

  Future<void> _openConfirmationReview() async {
    final snapshot = _snapshot;
    if (_duplicateReviewOpen ||
        _busy ||
        _loading ||
        !_editingAllowed ||
        snapshot == null ||
        !snapshot.backendReady) {
      return;
    }
    _duplicateReviewOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => BranchExpiryConfirmationReview(
          branchName: widget.branchName,
          snapshot: () => _snapshot!,
          products: _products,
          lockMonth: !_history,
          onRefresh: () async {
            if (_hasPendingSave) {
              await _recoverSave();
            } else {
              await _load();
            }
            return _error;
          },
          onConfirm: _saveDuplicateReview,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _duplicateReviewOpen = false);
      } else {
        _duplicateReviewOpen = false;
      }
    }
  }

  Future<String?> _saveDuplicateReview(
    BranchExpiryDuplicateDraft draft,
    ValueChanged<String> onProgress,
  ) async {
    final initial = _snapshot;
    if (!_editingAllowed ||
        initial == null ||
        initial.month != draft.source.month ||
        initial.revision != draft.source.revision ||
        BranchExpiryDuplicateDraft.fingerprint(initial.entries) !=
            BranchExpiryDuplicateDraft.fingerprint(draft.originals)) {
      return 'These entries changed. Reload current entries and review them again.';
    }
    if (_hasPendingSave) {
      return SupabaseBranchNearExpiryRepository.pendingSaveMessage;
    }
    if (draft.entries.isEmpty ||
        draft.entries.any((e) => !e.quantity.isFinite || e.quantity <= 0)) {
      return 'Keep at least one entry, with valid quantities, before confirming.';
    }
    if (draft.changes.isNotEmpty && !initial.excelImportReady) {
      return 'The review could not be saved. Refresh the page and try again.';
    }
    final List<List<Map<String, dynamic>>> batches;
    try {
      batches = draft.batches(DataBatchConfig.batchSize);
    } on StateError catch (error) {
      return error.message.toString();
    }
    final expected = {for (final e in draft.originals) e.id: e};
    var savedSteps = 0;
    String explain(String message) {
      final match = RegExp(r'Excel row (\d+)').firstMatch(message);
      if (match != null) {
        final index = int.parse(match[1]!) - 6;
        if (index >= 0 && index < draft.originals.length) {
          final entry = draft.originals[index];
          message = message.replaceFirst(
            match[0]!,
            'Product "${entry.itemName}", project "${entry.projectName}"',
          );
        }
      }
      return savedSteps == 0
          ? message
          : 'Earlier review steps were saved. Reload current entries before continuing. $message';
    }

    Future<String?> save(String action, Map<String, dynamic> payload) async {
      if (_hasPendingSave) {
        return SupabaseBranchNearExpiryRepository.pendingSaveMessage;
      }
      final before = _snapshot;
      String? error;
      final ok = await _mutate(
        action,
        payload,
        onError: (message) => error = message,
      );
      if (!mounted) {
        return 'The page was closed. Reload to check the latest result.';
      }
      if (!ok) {
        return explain(
          error ?? 'Could not complete this step. Reload current entries.',
        );
      }
      savedSteps++;
      if (identical(before, _snapshot)) {
        return action == 'confirm'
            ? 'The month was confirmed, but its latest details could not be loaded. Reload current entries to see the locked result.'
            : 'Your changes were saved, but the latest entries could not be loaded. Reload current entries before continuing.';
      }
      return null;
    }

    bool contentMatches() =>
        BranchExpiryDuplicateDraft.fingerprint(_snapshot!.entries) ==
        BranchExpiryDuplicateDraft.fingerprint(expected.values);
    for (var i = 0; i < batches.length; i++) {
      onProgress('Saving review changes ${i + 1} of ${batches.length}…');
      final error = await save('import_excel', {
        'source': 'duplicate_confirmation_review',
        'changes': batches[i],
      });
      if (error != null) return error;
      for (final change in batches[i]) {
        final id = change['id'] as String;
        if (change['action'] == 'delete') {
          expected.remove(id);
        } else {
          expected[id] = BranchExpiryEntry({
            ...expected[id]!.data,
            'quantity': change['quantity'],
          });
        }
      }
      if (!contentMatches()) {
        return explain(
          'Entries changed on another device. Please review the latest quantities.',
        );
      }
    }
    final remaining = _snapshot!.groups
        .where((g) => g.duplicate && !g.reviewed)
        .toList();
    for (var i = 0; i < remaining.length; i++) {
      onProgress(
        'Recording reviewed products ${i + 1} of ${remaining.length}…',
      );
      final error = await save('review', {'key': remaining[i].key});
      if (error != null) return error;
      if (!contentMatches()) {
        return explain(
          'Entries changed on another device. Please review the latest quantities.',
        );
      }
    }
    if (_history) return null;
    onProgress('Confirming and locking this month…');
    final error = await save('confirm', {});
    if (error != null) return error;
    return _snapshot!.confirmed
        ? null
        : 'Confirmation could not be verified. Reload current entries to check the result.';
  }

  Future<void> _mergeSelected() async {
    final rows = _selectedRows;
    if (!_canMergeSelected ||
        _busy ||
        _loading ||
        _historyReadOnly ||
        _snapshot!.confirmed) {
      return;
    }
    if (!await _bulkReady() || !mounted) return;
    final total = rows.fold<num>(0, (sum, e) => sum + e.quantity);
    if (await _ask(
      'Merge selected entries?',
      'Combine ${rows.length} selected rows into one row with ${ExpiryStyle.qty(total)} ${rows.first.unit} for ${DateFormat('MM/yyyy').format(rows.first.expiry)}? Unselected rows stay unchanged.',
      'Merge quantities',
    )) {
      if (await _mutate('merge_selected', {
            'ids': rows.map((e) => e.id).toList(),
          }) &&
          mounted) {
        setState(_selectedIds.clear);
      }
    }
  }

  Future<void> _deleteEntry(BranchExpiryEntry entry) async {
    final rows =
        _snapshot?.entries
            .where((row) => _sameCountScope(entry, row))
            .toList() ??
        [entry];
    if (rows.length > 1) {
      await _deleteUnits(rows);
      return;
    }
    await _deleteSingleEntry(entry);
  }

  Future<void> _deleteSingleEntry(BranchExpiryEntry entry) async {
    if (_busy || _loading || !_editingAllowed) return;
    if (await _ask(
      'Delete this entry?',
      'Remove ${ExpiryStyle.qty(entry.quantity)} ${entry.unit} from ${entry.projectName}? The other Near Check entries stay unchanged.',
      'Delete entry',
      danger: true,
    )) {
      await _mutate('delete', {'id': entry.id, ..._expected(entry)});
    }
  }

  Future<void> _deleteUnits(List<BranchExpiryEntry> entries) async {
    if (!_editingAllowed || _busy || _loading || entries.isEmpty) return;
    if (_snapshot?.excelImportReady != true) {
      setState(
        () => _error =
            'Deleting all product units together is unavailable. Refresh the page and try again.',
      );
      return;
    }
    final units = BranchExpiryUnitSummary(entries, null).quantities.entries
        .map((entry) => '${ExpiryStyle.qty(entry.value)} ${entry.key}')
        .join(' + ');
    if (await _ask(
      'Delete this product?',
      'Remove $units from ${entries.first.projectName} for ${DateFormat('MM/yyyy').format(entries.first.expiry)}? This removes all units shown in this product row.',
      'Delete product',
      danger: true,
    )) {
      await _mutate('import_excel', {
        'changes': [
          for (var i = 0; i < entries.length; i++)
            {
              'excel_row': i + 6,
              'action': 'delete',
              'id': entries[i].id,
              ..._expected(entries[i]),
            },
        ],
      });
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      colorScheme: ColorScheme.fromSeed(seedColor: ExpiryStyle.primary),
      textTheme: Theme.of(context).textTheme.apply(
        fontFamily: 'Roboto',
        bodyColor: ExpiryDashboard.ink,
        displayColor: ExpiryDashboard.ink,
      ),
    ),
    child: CustomPaint(
      painter: const ExpiryDashboardWaves(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 760;
          final s = _snapshot;
          final gutter = compact
              ? 16.0
              : (constraints.maxWidth * .027).clamp(24.0, 48.0);
          return Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 0),
                          sliver: SliverList.list(
                            children: [
                              if (s == null && widget.onBack != null) ...[
                                _header(compact),
                                const SizedBox(height: 16),
                              ],
                              if (_error != null &&
                                  !_newProjectOpen &&
                                  _error != _projectError) ...[
                                _errorPanel(),
                                const SizedBox(height: 18),
                              ],
                              if (s != null) ...[
                                _hero(s, compact),
                                const SizedBox(height: 16),
                                _stats(s, compact),
                                const SizedBox(height: 16),
                                _toolbar(s, compact),
                              ],
                            ],
                          ),
                        ),
                        if (s != null) _groupsSliver(s, compact, gutter),
                      ],
                    ),
                  ),
                ],
              ),
              if (_loading && s == null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: _catalogProgress != null
                        ? SizedBox(
                            key: const ValueKey('expiry-page-loading'),
                            width: 560,
                            child: BranchExpiryCatalogLoading(
                              progress: _catalogProgress,
                            ),
                          )
                        : const CircularProgressIndicator(
                            color: ExpiryStyle.teal,
                          ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );

  Widget _header(bool compact) {
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onBack != null && !compact) ...[
          _orderPageButton(),
          const SizedBox(width: 20),
        ],
        ExpiryDashboard.icon(
          Icons.event_available_outlined,
          ExpiryDashboard.blue,
          size: compact ? 44 : 52,
        ),
        SizedBox(width: compact ? 12 : 14),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Near Expiry',
              style: TextStyle(
                color: ExpiryDashboard.ink,
                fontSize: compact ? 21 : 27,
                height: 1.1,
                fontWeight: FontWeight.w700,
                letterSpacing: -.7,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              'Monthly inventory review',
              style: TextStyle(
                color: ExpiryDashboard.muted,
                fontSize: compact ? 12 : 14,
                height: 1.3,
              ),
            ),
          ],
        ),
      ],
    );
    final branch = ValueListenableBuilder<Map<String, String>>(
      valueListenable: StoreBranchIdentityRegistry.groups,
      builder: (_, _, _) => Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 14 : 17,
          vertical: compact ? 9 : 10,
        ),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFF2FCFF), Color(0xFFCFECFF)],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: .9)),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: ExpiryDashboard.blue.withValues(alpha: .12),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.storefront_outlined,
              color: ExpiryDashboard.ink,
              size: 22,
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                StoreBranchIdentityRegistry.displayName(widget.branchName),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ExpiryDashboard.ink,
                  fontSize: compact ? 14 : 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              const SizedBox(height: 12),
              Row(
                children: [
                  if (widget.onBack != null) ...[
                    _orderPageButton(),
                    const SizedBox(width: 10),
                  ],
                  Flexible(child: branch),
                ],
              ),
            ],
          )
        : Row(
            children: [
              Expanded(child: title),
              const SizedBox(width: 24),
              branch,
            ],
          );
  }

  Widget _orderPageButton() => BranchExpiryOrderReturnButton(
    key: const ValueKey('expiry-back-to-orders'),
    onPressed: widget.onBack!,
  );

  Widget _monthSelector(DateTime month, bool compact) {
    final current = _currentMonth;
    final options = <DateTime>{
      for (var i = 0; i < 24; i++) DateTime(current.year, current.month - i),
      month,
    }.toList()..sort((a, b) => b.compareTo(a));
    return PopupMenuButton<DateTime>(
      key: const ValueKey('expiry-review-month'),
      tooltip: 'Choose review month',
      enabled: !_busy && !_loading && !_countOpen,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 8),
      color: Colors.white,
      surfaceTintColor: Colors.white,
      elevation: 4,
      shadowColor: const Color(0x220066C7),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: ExpiryDashboard.line),
      ),
      constraints: const BoxConstraints(
        minWidth: 270,
        maxWidth: 300,
        maxHeight: 304,
      ),
      itemBuilder: (_) => options
          .map(
            (m) => PopupMenuItem<DateTime>(
              value: m,
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: m == month
                      ? const Color(0xFFEAF5FF)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.calendar_today_outlined,
                      size: 16,
                      color: m == month
                          ? ExpiryDashboard.blue
                          : ExpiryDashboard.muted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        DateFormat('MMMM yyyy').format(m),
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          color: ExpiryDashboard.ink,
                          fontSize: 14,
                          fontWeight: m == month
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (m == month)
                      const Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: ExpiryDashboard.blue,
                      ),
                  ],
                ),
              ),
            ),
          )
          .toList(),
      onSelected: (value) {
        if (value == _selectedMonth) return;
        setState(() {
          _selectedMonth = value;
          _selectedIds.clear();
          _snapshot = null;
          _project = null;
          _query = '';
          _search.clear();
          _duplicatesOnly = false;
          _needsReviewOnly = false;
        });
        _load();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              DateFormat('MMMM yyyy').format(month),
              style: TextStyle(
                fontFamily: 'Roboto',
                color: ExpiryDashboard.ink,
                fontSize: compact ? 23 : 28,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 12),
            const Icon(Icons.expand_more_rounded, color: ExpiryDashboard.ink),
          ],
        ),
      ),
    );
  }

  Widget _hero(BranchExpirySnapshot s, bool compact) {
    final month = Wrap(
      spacing: 26,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _monthSelector(s.month, compact),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .85),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ExpiryDashboard.line),
            boxShadow: [
              BoxShadow(
                color: ExpiryDashboard.primary.withValues(alpha: .15),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _history
                    ? Icons.schedule_rounded
                    : s.confirmed
                    ? Icons.lock_outline
                    : Icons.edit_note_rounded,
                size: 17,
                color: ExpiryDashboard.blue,
              ),
              const SizedBox(width: 8),
              Text(
                s.confirmed
                    ? 'Confirmed · read only'
                    : _history
                    ? (_historyReadOnly
                          ? 'Historical month'
                          : 'Historical month · test editing')
                    : !s.backendReady
                    ? 'Near Check available'
                    : 'Review in progress',
                style: const TextStyle(
                  color: ExpiryDashboard.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(compact ? 20 : 24),
      child: Container(
        constraints: BoxConstraints(minHeight: compact ? 202 : 138),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFFB9E6FF), Color(0xFFF0FAFF)],
          ),
        ),
        child: Stack(
          children: [
            if (!compact)
              Positioned.fill(
                left: MediaQuery.sizeOf(context).width * .42,
                child: Image.asset(
                  'assets/images/near_expiry_warehouse.png',
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                ),
              ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFFB9E6FF),
                      const Color(0xFFE2F5FF),
                      const Color(0xFFEFFAFF).withValues(alpha: .92),
                      const Color(0x00E7F7FF),
                    ],
                    stops: const [0, .40, .60, .88],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 18 : 28,
                vertical: compact ? 15 : 10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(compact),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Divider(
                      height: 1,
                      color: Colors.white.withValues(alpha: .72),
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!compact) ...[
                        const Icon(
                          Icons.calendar_month_outlined,
                          size: 34,
                          color: ExpiryDashboard.blue,
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            month,
                            const SizedBox(height: 2),
                            Text(
                              s.confirmed
                                  ? 'This month is confirmed. All entries are read only.'
                                  : _history
                                  ? (_historyReadOnly
                                        ? 'Projects created in this month. Historical view is read only.'
                                        : 'Temporary test mode: editing is enabled for this month.')
                                  : 'Review this month’s Near Check entries across all your branch projects.',
                              style: TextStyle(
                                color: ExpiryDashboard.muted,
                                fontSize: compact ? 12 : 13,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!compact && !_history && !s.confirmed)
                        Padding(
                          padding: const EdgeInsets.only(left: 18, top: 4),
                          child: Wrap(
                            spacing: 8,
                            children: [
                              ExpiryDashboard.button(
                                key: const ValueKey('expiry-count'),
                                label: 'Start Near Check',
                                icon: Icons.qr_code_scanner_rounded,
                                onPressed: _busy || _loading || _newProjectOpen
                                    ? null
                                    : _count,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  if (compact && !_history && !s.confirmed) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ExpiryDashboard.button(
                          key: const ValueKey('expiry-count'),
                          label: 'Start Near Check',
                          icon: Icons.qr_code_scanner_rounded,
                          onPressed: _busy || _loading || _newProjectOpen
                              ? null
                              : _count,
                        ),
                      ],
                    ),
                  ],
                  if (!s.backendReady && !_history)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Near Check and editing are available. The review service is temporarily unavailable.',
                        style: TextStyle(
                          color: ExpiryDashboard.muted,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReview(int filter) async {
    setState(() {
      _duplicatesOnly = filter == 2 || filter == 3;
      _needsReviewOnly = filter == 3;
      _query = '';
      _search.clear();
      _project = null;
      _selectedIds.clear();
    });
    final target = _toolbarKey.currentContext;
    if (target != null) {
      await Scrollable.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
    if (mounted && filter == 0) _projectFocus.requestFocus();
  }

  Widget _stats(BranchExpirySnapshot s, bool compact) {
    final stats = [
      (
        'Projects',
        s.projects.length,
        Icons.folder_open_rounded,
        const Color(0xFF008CE3),
        const Color(0xFFE3F4FF),
        'Browse projects',
        Icons.inventory_2_rounded,
      ),
      (
        'Near Check entries',
        s.total,
        Icons.playlist_add_check_rounded,
        const Color(0xFF8982EF),
        const Color(0xFFEDEAFF),
        'View all entries',
        Icons.bar_chart_rounded,
      ),
      (
        'Duplicate groups',
        s.groups.where((g) => g.duplicate).length,
        Icons.copy_all_rounded,
        const Color(0xFFFFAD33),
        const Color(0xFFFFF4DF),
        'Review duplicates',
        Icons.copy_all_outlined,
      ),
      (
        'Need review',
        s.unresolvedDuplicates,
        Icons.fact_check_outlined,
        const Color(0xFF10B78B),
        const Color(0xFFDFF9F2),
        'View pending review',
        Icons.assignment_turned_in_outlined,
      ),
    ];
    return LayoutBuilder(
      builder: (_, c) {
        final columns = c.maxWidth < 1050 ? 2 : 4;
        final gap = compact ? 12.0 : 20.0;
        final width = (c.maxWidth - gap * (columns - 1)) / columns;
        final tight = width < 260;
        final scaledText = MediaQuery.textScalerOf(context).scale(26);
        final extraHeight = (scaledText - 26).clamp(0.0, double.infinity);
        return Wrap(
          spacing: gap,
          runSpacing: 10,
          children: [
            for (var i = 0; i < stats.length; i++)
              Container(
                width: width,
                height: (tight ? 92 : 88) + extraHeight * 3,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, stats[i].$5],
                  ),
                  border: Border.all(color: stats[i].$4.withValues(alpha: .3)),
                  boxShadow: [
                    BoxShadow(
                      color: stats[i].$4.withValues(alpha: .06),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('expiry-stat-$i'),
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _showReview(i),
                    child: Stack(
                      children: [
                        Positioned(
                          right: 12,
                          bottom: 10,
                          child: Icon(
                            stats[i].$7,
                            size: tight ? 30 : 38,
                            color: stats[i].$4.withValues(alpha: .2),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: tight
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        ExpiryDashboard.icon(
                                          stats[i].$3,
                                          stats[i].$4,
                                          size: 28,
                                        ),
                                        const SizedBox(width: 10),
                                        Flexible(
                                          child: Text(
                                            '${stats[i].$2}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: ExpiryDashboard.ink,
                                              fontSize: 24,
                                              fontWeight: FontWeight.w700,
                                              height: 1,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      stats[i].$1,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: ExpiryDashboard.ink,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      stats[i].$6,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: ExpiryDashboard.blue,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    ExpiryDashboard.icon(
                                      stats[i].$3,
                                      stats[i].$4,
                                      size: 40,
                                    ),
                                    const SizedBox(width: 12),
                                    Container(
                                      width: 1,
                                      height: 40,
                                      color: stats[i].$4.withValues(alpha: .16),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${stats[i].$2}',
                                            style: const TextStyle(
                                              color: ExpiryDashboard.ink,
                                              fontSize: 26,
                                              height: 1,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            stats[i].$1,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: ExpiryDashboard.ink,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const Spacer(),
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  stats[i].$6,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: i == 3
                                                        ? const Color(
                                                            0xFF064D47,
                                                          )
                                                        : ExpiryDashboard.blue,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              const Icon(
                                                Icons.chevron_right,
                                                size: 15,
                                                color: ExpiryDashboard.blue,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  List<BranchExpiryGroup> _visibleGroups(BranchExpirySnapshot s) {
    final groups = s.groups;
    final matched = groups
        .where(
          (g) =>
              (!_duplicatesOnly || g.duplicate) &&
              (!_needsReviewOnly ||
                  (g.duplicate && !g.reviewed && !s.confirmed)) &&
              (_project == null ||
                  g.entries.any((e) => e.sessionId == _project)) &&
              (_query.isEmpty ||
                  g.entries.any(
                    (e) =>
                        '${e.itemCode} ${e.itemName} ${e.barcode} ${e.projectName}'
                            .toLowerCase()
                            .contains(_query),
                  )),
        )
        .toList();
    // Unit filters must not split a product's displayed total. Keep all source
    // unit groups for the matching product/expiry/batch, including duplicate
    // context from its other projects.
    final scopes = matched
        .expand((g) => g.entries)
        .map((e) => (e.itemCode, e.batch, e.expiry.year, e.expiry.month))
        .toSet();
    return groups
        .where(
          (g) => g.entries.any(
            (e) => scopes.contains((
              e.itemCode,
              e.batch,
              e.expiry.year,
              e.expiry.month,
            )),
          ),
        )
        .toList();
  }

  Future<void> _exportReview() async {
    final snapshot = _snapshot;
    if (snapshot == null || _busy || _loading) return;
    final entries =
        (_gridKey.currentState?.visibleEntries ??
                _visibleGroups(snapshot).expand((g) => g.entries).toList())
            .where((e) => _selectedIds.isEmpty || _selectedIds.contains(e.id))
            .toList();
    if (entries.isEmpty) return;
    setState(() => _busy = true);
    try {
      if (_repo case SupabaseBranchNearExpiryRepository source) {
        await StoreBranchIdentityRegistry.load(source.client);
      }
      await saveStockExcel(
        branchExpiryCountExportRows(
          widget.branchName,
          entries,
          products: await _repo.catalog(),
        ),
        'near_expiry_${DateFormat('yyyy_MM').format(snapshot.month)}.xlsx',
      );
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is StateError
              ? error.message.toString()
              : 'Could not export the selected entries. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Retained while the Edit via Excel menu is temporarily commented out.
  // ignore: unused_element
  Future<void> _downloadEditWorkbook() async {
    final snapshot = _snapshot;
    if (snapshot == null || snapshot.entries.isEmpty || _busy || _loading) {
      return;
    }
    setState(() => _busy = true);
    try {
      if (_repo case SupabaseBranchNearExpiryRepository source) {
        await StoreBranchIdentityRegistry.load(source.client);
      }
      final bytes = BranchNearExpiryExcel.build(
        widget.branchName,
        snapshot,
        currentMonth: _currentMonth,
      );
      await saveStockExcelBytes(
        bytes,
        'near_expiry_edits_${DateFormat('yyyy_MM').format(snapshot.month)}.xlsx',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not download the edit workbook. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Retained while the Edit via Excel menu is temporarily commented out.
  // ignore: unused_element
  Future<void> _importExcel() async {
    if (!_editingAllowed || _busy || _loading) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
        withData: true,
      );
      if (!mounted || picked == null) return;
      final bytes = picked.files.single.bytes;
      if (bytes == null) {
        throw const FormatException('Could not read the selected file.');
      }
      await _load(silent: true);
      if (!mounted) return;
      final snapshot = _snapshot;
      if (_error != null || snapshot == null) {
        throw const FormatException(
          'Could not refresh the current entries. Check your connection and try again.',
        );
      }
      if (!_editingAllowed) {
        throw const FormatException(
          'This review month is locked. Its entries cannot be changed.',
        );
      }
      final preview = BranchNearExpiryExcel.parse(
        bytes,
        widget.branchName,
        snapshot,
        products: await _repo.catalog(),
        currentMonth: _currentMonth,
      );
      final approved = await _showExcelPreview(
        preview,
        snapshot.excelImportReady,
      );
      if (!mounted || !approved || !identical(snapshot, _snapshot)) return;
      setState(() => _busy = false);
      String? failure;
      final saved = await _mutate('import_excel', {
        'changes': [
          for (final change in preview.changes)
            {
              if (!change.add) 'id': change.entry.id,
              'excel_row': change.row,
              'remove': change.delete,
              'action': change.add
                  ? 'add'
                  : change.delete
                  ? 'delete'
                  : 'update',
              if (change.add) ...{
                'session_id': change.entry.sessionId,
                'item_code': change.entry.itemCode,
                'unit_type': change.entry.unit,
                'barcode': change.entry.barcode,
              } else
                ..._expected(change.entry),
              if (!change.delete) ...{
                'quantity': change.quantity,
                'expiry_date': BranchNearExpiryExcel.date(change.expiry),
              },
            },
        ],
      }, onError: (message) => failure = message);
      if (mounted && !saved) {
        final message = failure;
        await _ask(
          'Could not apply Excel changes',
          message != null &&
                  (message.startsWith('Excel row ') ||
                      message.startsWith('The count changed') ||
                      message ==
                          SupabaseBranchNearExpiryRepository
                              .pendingSaveMessage ||
                      message.contains('permanently locked'))
              ? message
              : 'Refresh the review and check the current entries before trying the import again.',
          'OK',
        );
      }
    } on FormatException catch (error) {
      if (mounted) {
        await _showExcelPreview(
          NearExpiryExcelPreview(const [], [
            (row: 0, column: '', message: error.message),
          ]),
          false,
        );
      }
    } catch (_) {
      if (mounted) {
        await _showExcelPreview(
          const NearExpiryExcelPreview([], [
            (
              row: 0,
              column: '',
              message:
                  'Could not open the Excel file. Choose the downloaded .xlsx workbook and try again.',
            ),
          ]),
          false,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _showExcelPreview(
    NearExpiryExcelPreview preview,
    bool canApply,
  ) async {
    final issues = preview.issues;
    final changes = preview.changes;
    final deletes = changes.where((change) => change.delete).length;
    final additions = changes.where((change) => change.add).length;
    final dateLabel = DateFormat('MMM yyyy', 'en');
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            title: Text(
              issues.isEmpty
                  ? 'Review Excel changes'
                  : 'Fix the Excel workbook',
            ),
            content: SizedBox(
              width: 540,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    issues.isNotEmpty
                        ? 'Nothing was saved. Fix the issues below, save the file, and import it again.'
                        : changes.isEmpty
                        ? 'There are no changes to apply.'
                        : '$additions to add · ${changes.length - deletes - additions} to update · $deletes to delete',
                  ),
                  if (issues.isEmpty && changes.isNotEmpty && !canApply)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text(
                        'Excel changes can be previewed now. Ask Inventory to enable Excel saving for this workspace.',
                      ),
                    ),
                  if (issues.isNotEmpty || changes.isNotEmpty)
                    Flexible(
                      child: ListView.builder(
                        padding: const EdgeInsets.only(top: 10),
                        shrinkWrap: true,
                        itemCount: issues.isNotEmpty
                            ? issues.length
                            : changes.length,
                        itemBuilder: (_, index) {
                          if (issues.isNotEmpty) {
                            final issue = issues[index];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                issue.row == 0
                                    ? issue.message
                                    : 'Row ${issue.row} · ${issue.column}',
                              ),
                              subtitle: issue.row == 0
                                  ? null
                                  : Text(issue.message),
                            );
                          }
                          final change = changes[index];
                          final entry = change.entry;
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              'Row ${change.row} · ${entry.itemName}',
                            ),
                            subtitle: Text(
                              '${entry.projectName} · ${entry.unit}\n'
                              '${change.add
                                  ? 'Add ${ExpiryStyle.qty(change.quantity)} ${entry.unit}'
                                        '${change.existingQuantity > 0 ? ' to saved quantity ${ExpiryStyle.qty(change.existingQuantity)}' : ''}'
                                  : change.delete
                                  ? 'Delete this entry'
                                  : '${ExpiryStyle.qty(entry.quantity)} → ${ExpiryStyle.qty(change.quantity)}'
                                        ' · ${dateLabel.format(entry.expiry)} → ${dateLabel.format(change.expiry)}'}',
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                style: TextButton.styleFrom(foregroundColor: Colors.black),
                child: const Text('Close'),
              ),
              if (canApply && issues.isEmpty && changes.isNotEmpty)
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: ExpiryDashboard.blue,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Apply changes'),
                ),
            ],
          ),
        ) ??
        false;
  }

  Widget _toolbar(BranchExpirySnapshot s, bool compact) {
    final canConfirm =
        s.backendReady &&
        !_history &&
        !s.confirmed &&
        s.total > 0 &&
        !_busy &&
        !_loading &&
        _error == null;
    return Container(
      key: _toolbarKey,
      padding: EdgeInsets.fromLTRB(
        compact ? 16 : 26,
        20,
        compact ? 16 : 26,
        26,
      ),
      decoration:
          ExpiryDashboard.panel(
            radius: const BorderRadius.vertical(top: Radius.circular(26)),
          ).copyWith(
            border: const Border(
              left: BorderSide(color: Color(0xFFE0EFFF)),
              right: BorderSide(color: Color(0xFFE0EFFF)),
              top: BorderSide(color: Color(0xFFE0EFFF)),
            ),
          ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flex(
            direction: compact ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: compact
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              if (!compact)
                const Icon(
                  Icons.layers_outlined,
                  size: 44,
                  color: ExpiryDashboard.blue,
                ),
              if (!compact) const SizedBox(width: 18),
              if (!compact)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Monthly review',
                        style: TextStyle(
                          color: ExpiryDashboard.ink,
                          fontSize: compact ? 23 : 27,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Duplicates appear first. Each unit and expiry month stays separate.',
                        style: TextStyle(
                          color: ExpiryDashboard.muted,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              if (compact)
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Monthly review',
                      style: TextStyle(
                        color: ExpiryDashboard.ink,
                        fontSize: 23,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Duplicates appear first. Each unit and expiry month stays separate.',
                      style: TextStyle(
                        color: ExpiryDashboard.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              if (compact) const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  ExpiryDashboard.button(
                    label: _hasPendingSave
                        ? 'Check last save'
                        : _loading
                        ? 'Refreshing…'
                        : 'Refresh',
                    icon: Icons.refresh_rounded,
                    outlined: true,
                    onPressed: _busy || _loading
                        ? null
                        : _hasPendingSave
                        ? _recoverSave
                        : () => _load(),
                  ),
                  Tooltip(
                    message:
                        'Download an Excel report for reference or sharing',
                    child: ExpiryDashboard.button(
                      key: const ValueKey('expiry-export'),
                      label: 'Export report',
                      icon: Icons.file_download_outlined,
                      onPressed: _busy || _loading || _visibleGroups(s).isEmpty
                          ? null
                          : _exportReview,
                    ),
                  ),
                  // Temporarily hidden at the user's request; keep Excel editing for later.
                  /*
                  if (_editingAllowed)
                    PopupMenuButton<bool>(
                      tooltip: 'Download a file to edit or import your changes',
                      enabled: !_busy && !_loading,
                      onSelected: (download) {
                        if (download) {
                          _downloadEditWorkbook();
                        } else {
                          _importExcel();
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: true,
                          enabled: s.entries.isNotEmpty,
                          child: const ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.file_download_outlined),
                            title: Text('Download edit workbook'),
                            subtitle: Text(
                              'Add entries, change quantities or expiry, and mark rows for deletion.',
                            ),
                          ),
                        ),
                        const PopupMenuItem(
                          value: false,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.file_upload_outlined),
                            title: Text('Import edited workbook'),
                            subtitle: Text(
                              'Preview your changes before saving them.',
                            ),
                          ),
                        ),
                      ],
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: ExpiryDashboard.line),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Edit via Excel',
                              style: TextStyle(
                                color: ExpiryDashboard.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(width: 4),
                            Icon(
                              Icons.expand_more,
                              size: 18,
                              color: ExpiryDashboard.ink,
                            ),
                          ],
                        ),
                      ),
                    ),
                  */
                  if (!s.confirmed && s.backendReady && !_history)
                    ExpiryDashboard.button(
                      key: const ValueKey('expiry-confirm'),
                      label: compact ? 'Confirm' : 'Confirm month',
                      icon: Icons.lock_outline,
                      onPressed: canConfirm ? _confirm : null,
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (_, c) {
              final search = TextField(
                controller: _search,
                decoration: ExpiryDashboard.input(
                  'Search product, barcode or project',
                  Icons.search_rounded,
                ),
                onChanged: (v) => setState(() {
                  _query = v.toLowerCase().trim();
                  _selectedIds.clear();
                }),
              );
              final project = DropdownButtonFormField<String>(
                key: ValueKey(_project),
                focusNode: _projectFocus,
                initialValue: _project,
                isExpanded: true,
                decoration: ExpiryDashboard.input(
                  'All projects',
                  Icons.folder_outlined,
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('All projects'),
                  ),
                  ...s.projects.map(
                    (p) => DropdownMenuItem(
                      value: '${p['id']}',
                      child: Text(
                        '${p['name']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: _busy || _loading || _deleteProjectOpen
                    ? null
                    : (v) => setState(() {
                        _project = v;
                        _selectedIds.clear();
                      }),
              );
              final projectSelection = Row(
                children: [
                  Expanded(child: project),
                  if (_project != null &&
                      s.projectDeleteReady &&
                      _editingAllowed) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('expiry-delete-project'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFB63742),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed:
                          _busy ||
                              _loading ||
                              _deleteProjectOpen ||
                              _projectWriteNeedsRefresh ||
                              _hasPendingSave
                          ? null
                          : _deleteProject,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Delete project'),
                    ),
                  ],
                ],
              );
              final projectControls = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  projectSelection,
                  if (s.projectDeleteReady &&
                      _editingAllowed &&
                      s.projects.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, left: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.info_outline,
                            size: 14,
                            color: ExpiryStyle.teal,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              _project == null
                                  ? 'To delete a project, select it here first.'
                                  : 'Click Delete project to remove this project and its products.',
                              key: const ValueKey('expiry-project-delete-hint'),
                              style: const TextStyle(
                                color: ExpiryStyle.ink,
                                fontSize: 12,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
              return compact
                  ? Column(
                      children: [
                        search,
                        const SizedBox(height: 10),
                        projectControls,
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: search),
                        const SizedBox(width: 12),
                        Expanded(flex: 2, child: projectControls),
                      ],
                    );
            },
          ),
          if (_projectError != null)
            Container(
              key: const ValueKey('expiry-project-error'),
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF1F2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _projectError!,
                      style: const TextStyle(
                        color: Color(0xFF9B3038),
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    key: const ValueKey('expiry-project-refresh'),
                    onPressed: _busy || _loading
                        ? null
                        : () => _hasPendingSave ? _recoverSave() : _load(),
                    style: TextButton.styleFrom(foregroundColor: Colors.black),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(
                      _hasPendingSave ? 'Check saved changes' : 'Refresh',
                    ),
                  ),
                ],
              ),
            ),
          if (s.projectUndo != null && s.projectDeleteReady && _editingAllowed)
            Container(
              key: const ValueKey('expiry-deleted-project-banner'),
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFECF6FD),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ExpiryStyle.line),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.history_rounded,
                    color: ExpiryStyle.teal,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Project "${s.projectUndo!.name}" deleted · ${s.projectUndo!.productCount} ${s.projectUndo!.productCount == 1 ? 'product' : 'products'} removed.',
                      style: const TextStyle(
                        color: ExpiryStyle.ink,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    key: const ValueKey('expiry-undo-project'),
                    style: TextButton.styleFrom(
                      foregroundColor: ExpiryStyle.ink,
                    ),
                    onPressed:
                        _busy ||
                            _loading ||
                            _projectWriteNeedsRefresh ||
                            _hasPendingSave
                        ? null
                        : () => _undoProject(s.projectUndo!, s.month),
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Undo'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!_historyReadOnly && !s.confirmed) ...[
                if (s.backendReady)
                  FilledButton.icon(
                    key: const ValueKey('expiry-review-duplicates'),
                    style: FilledButton.styleFrom(
                      backgroundColor: ExpiryStyle.primary,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFB6CBD8),
                      disabledForegroundColor: Colors.white,
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed:
                        _busy ||
                            _loading ||
                            _duplicateReviewOpen ||
                            !s.groups.any(
                              (group) => group.duplicate && !group.reviewed,
                            )
                        ? null
                        : _openConfirmationReview,
                    icon: const Icon(Icons.fact_check_outlined, size: 19),
                    label: Text(
                      'Review duplicates (${s.groups.where((group) => group.duplicate && !group.reviewed).length})',
                    ),
                  ),
                if (_selectedRows.isNotEmpty) ...[
                  Text(
                    '${_selectedRows.length} selected',
                    style: const TextStyle(
                      color: ExpiryDashboard.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('expiry-delete-selected'),
                    onPressed: _busy || _loading ? null : _deleteSelected,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFB33F47),
                    ),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Delete selected'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('expiry-merge-selected'),
                    onPressed: !_canMergeSelected || _busy || _loading
                        ? null
                        : _mergeSelected,
                    icon: const Icon(Icons.merge_rounded, size: 18),
                    label: const Text('Merge quantities'),
                  ),
                ],
                Tooltip(
                  message:
                      'Keep one row for identical product, unit, quantity, barcode and expiry. Applies to the whole month.',
                  child: OutlinedButton.icon(
                    key: const ValueKey('expiry-remove-duplicates'),
                    onPressed: _busy || _loading || s.redundantExactCount == 0
                        ? null
                        : _removeExactDuplicates,
                    icon: const Icon(Icons.auto_delete_outlined, size: 18),
                    label: Text(
                      'Remove all duplicates (${s.redundantExactCount})',
                    ),
                  ),
                ),
              ],
              ChoiceChip(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
                backgroundColor: const Color(0xFFF4FAFF),
                label: const Text('All entries'),
                selectedColor: ExpiryDashboard.blue,
                labelStyle: TextStyle(
                  color: !_duplicatesOnly ? Colors.white : ExpiryDashboard.ink,
                  fontSize: 14,
                ),
                checkmarkColor: Colors.white,
                side: BorderSide(
                  color: !_duplicatesOnly
                      ? ExpiryDashboard.blue
                      : ExpiryDashboard.line,
                ),
                selected: !_duplicatesOnly,
                onSelected: (_) => setState(() {
                  _duplicatesOnly = false;
                  _needsReviewOnly = false;
                  _selectedIds.clear();
                }),
              ),
              ChoiceChip(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
                backgroundColor: const Color(0xFFF4FAFF),
                selectedColor: ExpiryDashboard.blue,
                labelStyle: TextStyle(
                  color: _duplicatesOnly && !_needsReviewOnly
                      ? Colors.white
                      : ExpiryDashboard.ink,
                  fontSize: 14,
                ),
                checkmarkColor: Colors.white,
                side: BorderSide(
                  color: _duplicatesOnly && !_needsReviewOnly
                      ? ExpiryDashboard.blue
                      : ExpiryDashboard.line,
                ),
                label: Text(
                  'Duplicates (${s.groups.where((g) => g.duplicate).length})',
                ),
                selected: _duplicatesOnly && !_needsReviewOnly,
                onSelected: (_) => setState(() {
                  _duplicatesOnly = true;
                  _needsReviewOnly = false;
                  _selectedIds.clear();
                }),
              ),
              if (_needsReviewOnly)
                InputChip(
                  label: const Text('Pending review'),
                  backgroundColor: const Color(0xFFDCF5ED),
                  onDeleted: () => setState(() => _needsReviewOnly = false),
                ),
              if (_project != null)
                const ExpiryBadge(
                  'Full duplicate groups stay visible',
                  color: ExpiryDashboard.muted,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _groupsSliver(BranchExpirySnapshot s, bool compact, double gutter) {
    final groups = _visibleGroups(s);
    final grid = Container(
      margin: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
      padding: EdgeInsets.fromLTRB(
        compact ? 16 : 26,
        0,
        compact ? 16 : 26,
        compact ? 20 : 30,
      ),
      decoration:
          ExpiryDashboard.panel(
            radius: const BorderRadius.vertical(bottom: Radius.circular(26)),
          ).copyWith(
            border: const Border(
              left: BorderSide(color: Color(0xFFE0EFFF)),
              right: BorderSide(color: Color(0xFFE0EFFF)),
              bottom: BorderSide(color: Color(0xFFE0EFFF)),
            ),
          ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: ExpiryDashboard.line),
            borderRadius: BorderRadius.circular(14),
          ),
          child: BranchExpiryReviewGrid(
            key: _gridKey,
            emptyMessage: s.total == 0
                ? 'Your monthly Near Check starts here'
                : 'No matching entries',
            groups: groups,
            products: _products,
            selectedIds: _selectedIds,
            onSelectionChanged: (ids) => setState(() {
              _selectedIds
                ..clear()
                ..addAll(ids);
            }),
            readOnly: _historyReadOnly || s.confirmed,
            busy: _busy || _loading,
            onEditQuantity: (entry) =>
                _edit(entry, field: BranchExpiryEditField.quantity),
            onEditExpiry: (entry) =>
                _edit(entry, field: BranchExpiryEditField.expiry),
            onEdit: _edit,
            onDelete: _deleteSingleEntry,
            onDeleteUnits: _deleteUnits,
            onReview: _reviewGroup,
            onReviewUnits: _reviewUnitGroups,
          ),
        ),
      ),
    );
    return compact
        ? SliverToBoxAdapter(child: SizedBox(height: 440, child: grid))
        : SliverFillRemaining(hasScrollBody: true, child: grid);
  }

  Future<void> _reviewUnitGroups(List<BranchExpiryGroup> groups) async {
    final action = await showDialog<Object>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Project entries by unit'),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  groups.first.first.itemName,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                for (final group in groups) ...[
                  Text(
                    '${group.first.unit} · ${DateFormat('MM/yyyy').format(group.first.expiry)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  for (final entry in group.entries)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(entry.projectName),
                      subtitle: Text(
                        '${ExpiryStyle.qty(entry.quantity)} ${entry.unit}${entry.batch.isEmpty ? '' : ' · Batch ${entry.batch}'}',
                      ),
                      trailing: _editingAllowed
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Edit source entry',
                                  onPressed: () => Navigator.pop(
                                    dialogContext,
                                    ('edit', entry),
                                  ),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    color: ExpiryDashboard.blue,
                                    size: 18,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Delete source entry',
                                  onPressed: () => Navigator.pop(
                                    dialogContext,
                                    ('delete', entry),
                                  ),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Color(0xFFB94D53),
                                    size: 18,
                                  ),
                                ),
                              ],
                            )
                          : null,
                    ),
                  if (group.duplicate)
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, group),
                      child: Text(
                        'Review ${group.first.unit} repeated entries (${group.entries.length})',
                      ),
                    ),
                  const Divider(),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action is BranchExpiryGroup) {
      await _reviewGroup(action);
    } else if (action is (String, BranchExpiryEntry)) {
      if (action.$1 == 'edit') {
        await _edit(action.$2);
      } else {
        await _deleteSingleEntry(action.$2);
      }
    }
  }

  Future<void> _reviewGroup(BranchExpiryGroup group) async {
    final entry = group.first;
    final action = await showDialog<Object>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(group.duplicate ? 'Duplicate review' : 'Project entries'),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.itemName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${entry.itemCode} · ${entry.unit} · ${DateFormat('MM/yyyy').format(entry.expiry)}',
                  style: const TextStyle(
                    color: ExpiryDashboard.muted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 16),
                for (final row in group.entries)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(row.projectName),
                    subtitle: Text(row.barcode),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${ExpiryStyle.qty(row.quantity)} ${row.unit}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (_editingAllowed) ...[
                          IconButton(
                            tooltip: 'Edit source entry',
                            onPressed: () =>
                                Navigator.pop(dialogContext, ('edit', row)),
                            icon: const Icon(
                              Icons.edit_outlined,
                              color: ExpiryDashboard.blue,
                              size: 18,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Delete source entry',
                            onPressed: () =>
                                Navigator.pop(dialogContext, ('delete', row)),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Color(0xFFB94D53),
                              size: 18,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                const Divider(),
                Text(
                  'Total: ${ExpiryStyle.qty(group.quantity)} ${entry.unit}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          if (group.duplicate &&
              !_historyReadOnly &&
              !_snapshot!.confirmed &&
              _snapshot!.backendReady &&
              !_busy &&
              !_loading) ...[
            OutlinedButton.icon(
              onPressed: group.entries.map((e) => e.batch).toSet().length > 1
                  ? null
                  : () => Navigator.pop(dialogContext, 'merge'),
              icon: const Icon(Icons.merge_rounded, size: 18),
              label: const Text('Merge entries'),
            ),
            FilledButton(
              onPressed: group.reviewed
                  ? null
                  : () => Navigator.pop(dialogContext, 'review'),
              child: Text(
                group.reviewed ? 'Reviewed' : 'Keep separate · reviewed',
              ),
            ),
          ],
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action is (String, BranchExpiryEntry)) {
      if (action.$1 == 'edit') {
        await _edit(action.$2);
      } else {
        await _deleteSingleEntry(action.$2);
      }
      return;
    }
    if (action is! String) return;
    if (action == 'merge' &&
        !await _ask(
          'Merge repeated entries?',
          'Combine ${group.entries.length} entries into ${ExpiryStyle.qty(group.quantity)} ${entry.unit} for ${DateFormat('MMM yyyy').format(entry.expiry)}? Original references remain in the audit history.',
          'Merge entries',
        )) {
      return;
    }
    await _mutate(action, {'key': group.key});
  }

  Widget _errorPanel() => Container(
    padding: const EdgeInsets.all(18),
    decoration: ExpiryStyle.card(color: const Color(0xFFFFF2EF)),
    child: Row(
      children: [
        const Icon(Icons.info_outline, color: Color(0xFFAC4939)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            _error!,
            style: const TextStyle(color: Color(0xFFAC4939), height: 1.5),
          ),
        ),
        TextButton(
          onPressed: _busy || _loading
              ? null
              : _hasPendingSave
              ? _recoverSave
              : () => _load(),
          child: Text(_hasPendingSave ? 'Check last save' : 'Retry'),
        ),
      ],
    ),
  );
}
