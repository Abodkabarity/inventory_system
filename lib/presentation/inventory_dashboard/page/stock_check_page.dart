import '../../widgets/inventory_dropdown.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/stock_check_excel_exporter.dart';
import '../../../domain/entities/stock_check_task.dart';
import '../../../domain/entities/stock_check_campaign.dart';
import '../../../data/datasources/remote/stock_check_workspace_remote_ds.dart';
import '../../../data/datasources/remote/stock_check_kpi_adjustment_remote_ds.dart';
import '../../../domain/entities/stock_check_kpi_adjustment.dart';
import '../../orders/widgets/branch_stock_check_page.dart';
import '../../widgets/app_date_range_picker_dialog.dart';
import '../widgets/stock_check_kpi_analysis_panel.dart';
import '../widgets/stock_check_kind_selector.dart';

const _storeStockCheckDestination = 'STORE';
const double _stockCheckAccuracyTolerance = 0.01;

class _BranchEmailContact {
  final String email;
  final String zoneManager;
  final String zoneManagerEmail;

  const _BranchEmailContact({
    required this.email,
    required this.zoneManager,
    required this.zoneManagerEmail,
  });
}

class StockCheckPage extends StatefulWidget {
  final String runDate;
  final SupabaseClient? client;
  final String source;
  final String sourceTitle;
  final int storeInboxPendingCount;
  final int storeInboxOverdueCount;
  final bool initialShowStoreInbox;

  const StockCheckPage({
    super.key,
    required this.runDate,
    this.client,
    this.source = 'inventory',
    this.sourceTitle = 'Stock Check',
    this.storeInboxPendingCount = 0,
    this.storeInboxOverdueCount = 0,
    this.initialShowStoreInbox = false,
  });

  @override
  State<StockCheckPage> createState() => _StockCheckPageState();
}

class _StockCheckPageState extends State<StockCheckPage> {
  late final _client = widget.client ?? Supabase.instance.client;
  late final _workspace = StockCheckWorkspaceRemoteDs(_client);
  late final _adjustmentSource = StockCheckKpiAdjustmentRemoteDs(_client);
  final _titleController = TextEditingController();

  final _items = <_StockCheckItem>[];
  final _importRows = <_StockCheckDraftRow>[];
  final _selectedBranches = <String>{};
  bool _showStoreInbox = false;
  bool _showComposer = false;
  String _sentSourceFilter = 'inventory';
  String _checkKindFilter = 'regular';
  bool _canCreateKpi = false;
  bool _isKpi = false;
  late int _kpiYear;
  late int _kpiQuarter;
  List<String> _branches = [];
  Map<String, _BranchEmailContact> _branchContacts = {};
  List<StockCheckCampaign> _campaigns = [];
  final Map<String, List<StockCheckTask>> _detailRows = {};
  String? _loadingBatchId;
  String _detailError = '';
  bool _analysisLoading = false;
  String _analysisError = '';
  int _analysisRequest = 0;
  List<StockCheckTask> _visibleDetailRows = [];
  int _sentRowsVersion = 0;
  int? _batchesCacheKey;
  List<_StockCheckBatch>? _batchesCache;
  String? _selectedBatchId;
  bool _showAnalysis = false;
  final _analysisBatchIds = <String>{};
  late DateTime _sentFrom;
  late DateTime _sentTo;
  late DateTime _deadlineFrom;
  late DateTime _deadlineTo;
  bool _loading = true;
  bool _sending = false;
  bool _refreshing = false;
  String? _editingBatchId;
  bool _exporting = false;
  String? _deletingBatchId;
  bool _includeBarcodeStickerCheck = false;
  bool _includeItemStatus = false;
  List<String> _itemStatusOptions = [];
  String _message = '';
  String _error = '';

  bool get _canSendToStore => widget.source.trim().toLowerCase() == 'inventory';
  bool get _hasStoreInbox => widget.source.trim().toLowerCase() == 'store';

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _kpiYear = now.year;
    _kpiQuarter = (now.month - 1) ~/ 3 + 1;
    _sentFrom = DateTime(now.year, 1, 1);
    _sentTo = DateTime(now.year, now.month, now.day, 23, 59, 59);
    _deadlineFrom = DateTime(now.year, now.month, now.day);
    _deadlineTo = DateTime(
      now.year,
      now.month,
      now.day,
      23,
      59,
      59,
    ).add(const Duration(days: 1));
    _showStoreInbox = _hasStoreInbox && widget.initialShowStoreInbox;
    _sentSourceFilter = widget.source.trim().toLowerCase();
    final titleDate = DateTime.tryParse(widget.runDate);
    final formattedTitleDate = titleDate == null
        ? widget.runDate
        : '${titleDate.day.toString().padLeft(2, '0')}-${titleDate.month.toString().padLeft(2, '0')}-${titleDate.year}';
    _titleController.text = '${widget.sourceTitle} $formattedTitleDate';
    StoreBranchIdentityRegistry.groups.addListener(_branchDisplayChanged);
    _load();
  }

  void _branchDisplayChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant StockCheckPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_hasStoreInbox &&
        widget.initialShowStoreInbox &&
        !oldWidget.initialShowStoreInbox) {
      _showStoreInbox = true;
    }
  }

  @override
  void dispose() {
    StoreBranchIdentityRegistry.groups.removeListener(_branchDisplayChanged);
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _refreshing = true;
      _error = '';
    });
    try {
      final branchesFuture = _fetchBranches();
      final kpiAccessFuture = _canSendToStore
          ? _workspace.isInventoryUser()
          : Future<bool>.value(false);
      final campaignsFuture = _workspace.campaigns(
        _canSendToStore ? ['inventory', 'store'] : [widget.source],
      );
      final branchesRes = await branchesFuture;
      final canCreateKpi = await kpiAccessFuture;
      String tableError = '';
      var campaigns = <StockCheckCampaign>[];
      try {
        campaigns = await campaignsFuture;
      } catch (e) {
        tableError =
            'Stock check summaries are not ready. Apply the stock check workspace migration first.';
      }

      if (!mounted) return;
      setState(() {
        final destinations = List<Map<String, dynamic>>.from(branchesRes)
            .map((e) => (e['branch_name'] ?? '').toString())
            .where((e) => e.trim().isNotEmpty)
            .toList();
        final branchContacts = <String, _BranchEmailContact>{};
        for (final branch in List<Map<String, dynamic>>.from(branchesRes)) {
          final name = (branch['branch_name'] ?? '').toString().trim();
          final email = (branch['email'] ?? '').toString().trim();
          if (name.isNotEmpty && email.isNotEmpty) {
            branchContacts[name] = _BranchEmailContact(
              email: email,
              zoneManager: (branch['zone_manager'] ?? '').toString().trim(),
              zoneManagerEmail: (branch['zone_manager_email'] ?? '')
                  .toString()
                  .trim(),
            );
          }
        }
        if (_canSendToStore &&
            !destinations.contains(_storeStockCheckDestination)) {
          destinations.add(_storeStockCheckDestination);
        }
        destinations.sort((a, b) {
          if (a == _storeStockCheckDestination) return -1;
          if (b == _storeStockCheckDestination) return 1;
          return a.toLowerCase().compareTo(b.toLowerCase());
        });
        _branches = destinations;
        _canCreateKpi = canCreateKpi;
        if (!canCreateKpi) {
          _isKpi = false;
          _checkKindFilter = 'regular';
        }
        _branchContacts = branchContacts;
        _campaigns = campaigns;
        _workspace.invalidate();
        _detailRows.clear();
        _loadingBatchId = null;
        _detailError = '';
        _sentRowsVersion++;
        _batchesCacheKey = null;
        _batchesCache = null;
        _selectedBatchId = null;
        _clearAnalysisSelection();
        _error = tableError;
        _loading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Future<List<dynamic>> _fetchBranches() async {
    try {
      return await _client
          .from('branches')
          .select('branch_name,email,zone_manager,zone_manager_email')
          .eq('is_active', true)
          .order('branch_name');
    } catch (_) {
      return _client
          .from('branches')
          .select('branch_name,email')
          .eq('is_active', true)
          .order('branch_name');
    }
  }

  Future<void> _importProductsFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv'],
      withData: true,
    );
    final file = result?.files.single;
    final bytes = file?.bytes;
    if (file == null) return;
    if (bytes == null) {
      setState(() {
        _error = 'Could not read the selected import file.';
        _message = '';
      });
      return;
    }

    try {
      final importData = _readStockCheckProductsImport(
        bytes,
        file.extension?.toLowerCase() ?? '',
      );
      final importedRows = importData.rows;
      final importedProducts = importData.products;
      if (importedRows.isNotEmpty) _addImportRows(importedRows);
      if (importedProducts.isNotEmpty) _addProducts(importedProducts);
      setState(() {
        _message = 'Imported ${importedProducts.length} item(s).';
      });
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  static String _headerKey(String value) {
    return value.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
  }

  void _addImportRows(List<_StockCheckDraftRow> rows) {
    final existing = _importRows
        .map(
          (e) => '${e.branchName.toLowerCase()}::${e.itemCode.toLowerCase()}',
        )
        .toSet();
    for (final row in rows) {
      final key =
          '${row.branchName.toLowerCase()}::${row.itemCode.toLowerCase()}';
      if (existing.add(key)) {
        _importRows.add(row);
      }
    }
    setState(() {});
  }

  void _addProducts(List<_StockCheckItem> items) {
    final existing = _items.map((e) => e.itemCode.toLowerCase()).toSet();
    for (final item in items) {
      if (existing.add(item.itemCode.toLowerCase())) {
        _items.add(item);
      }
    }
    setState(() {});
  }

  List<_StockCheckDraftRow> _buildDraftRows() {
    final rows = <_StockCheckDraftRow>[..._importRows];
    for (final branch in _selectedBranches) {
      for (final item in _items) {
        rows.add(
          _StockCheckDraftRow(
            branchName: branch,
            itemCode: item.itemCode,
            itemName: item.itemName,
          ),
        );
      }
    }

    final seen = <String>{};
    return rows.where((row) {
      final key =
          '${row.branchName.toLowerCase()}::${row.itemCode.toLowerCase()}';
      return seen.add(key);
    }).toList();
  }

  Future<void> _send() async {
    if (_sending) return;
    if (_isKpi && (!_canSendToStore || !_canCreateKpi)) {
      setState(() => _error = 'Only Inventory can create a KPI Stock Check.');
      return;
    }
    final title = _titleController.text.trim();
    final draftRows = _buildDraftRows();
    if (title.isEmpty || draftRows.isEmpty) {
      setState(() {
        _error =
            'Add a title, choose branches, and choose/import products. CSV requires item_code,item_name; branch is optional.';
      });
      return;
    }
    if (!_deadlineTo.isAfter(DateTime.now())) {
      setState(() {
        _error = 'Choose a completion window that ends in the future.';
      });
      return;
    }
    if (_includeItemStatus && _itemStatusOptions.length < 2) {
      setState(() {
        _error =
            'Add at least two Item Status options before sending the stock check.';
      });
      return;
    }

    setState(() {
      _sending = true;
      _error = '';
      _message = '';
    });
    try {
      if (_isKpi && !await _workspace.isInventoryUser()) {
        throw StateError('Only Inventory can create a KPI Stock Check.');
      }
      final sender = await StockCheckWorkspaceRemoteDs(_client).currentSender();
      final batchId = const Uuid().v4();
      final now = DateTime.now().toIso8601String();
      final expiresAt = _deadlineTo.toIso8601String();
      final sentBranchCount = draftRows.map((e) => e.branchName).toSet().length;
      final payload = <Map<String, dynamic>>[];
      for (final row in draftRows) {
        payload.add({
          'batch_id': batchId,
          'title': title,
          'source': widget.source,
          'check_kind': _isKpi ? 'kpi' : 'regular',
          if (_isKpi) ...{'kpi_year': _kpiYear, 'kpi_quarter': _kpiQuarter},
          if (sender.name.isNotEmpty) ...{
            'sender_user_id': sender.id,
            'sender_name': sender.name,
          },
          'run_date': widget.runDate,
          'branch_name': row.branchName,
          'item_code': row.itemCode,
          'item_name': row.itemName,
          'system_qty': null,
          'include_barcode_sticker_check': _includeBarcodeStickerCheck,
          'barcode_sticker_is_correct': null,
          'include_item_status': _includeItemStatus,
          'item_status_options': _includeItemStatus
              ? _itemStatusOptions
              : const <String>[],
          'item_status_value': null,
          'item_status_breakdown': const <String, num>{},
          'status': 'pending',
          'sent_at': now,
          'expires_at': expiresAt,
          'updated_at': now,
        });
      }
      await _client.from('stock_check_tasks').insert(payload);
      if (!mounted) return;
      setState(() {
        _items.clear();
        _importRows.clear();
        _campaigns.insert(
          0,
          StockCheckCampaign({
            'batch_id': batchId,
            'title': title,
            'source': widget.source,
            'check_kind': _isKpi ? 'kpi' : 'regular',
            if (_isKpi) ...{'kpi_year': _kpiYear, 'kpi_quarter': _kpiQuarter},
            'sent_at': now,
            'expires_at': expiresAt,
            'total': draftRows.length,
            'submitted': 0,
            'branches': sentBranchCount,
            'products': draftRows.map((row) => row.itemCode).toSet().length,
            'sender_user_id': sender.id,
            'sender_name': sender.name,
          }),
        );
        _sentRowsVersion++;
        _checkKindFilter = _isKpi ? 'kpi' : 'regular';
        _isKpi = false;
        _batchesCacheKey = null;
        _batchesCache = null;
        _message = 'Stock check sent to $sentBranchCount branch(es).';
        _sending = false;
        _showComposer = false;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Stock check sent to $sentBranchCount branch(es).'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _sending = false;
      });
    }
  }

  Future<void> _configureItemStatus() async {
    final result = await showDialog<_ItemStatusConfiguration>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black45,
      builder: (_) => _StockCheckStatusOptionsDialog(
        enabled: _includeItemStatus,
        initialOptions: _itemStatusOptions,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _includeItemStatus = result.enabled;
      _itemStatusOptions = result.options;
      _error = '';
    });
  }

  Future<void> _deleteBatch(_StockCheckBatch batch) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black26,
      builder: (_) => _DeleteStockCheckDialog(batch: batch),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _deletingBatchId = batch.id;
      _error = '';
      _message = '';
    });

    try {
      await _client.from('stock_check_tasks').delete().eq('batch_id', batch.id);
      if (!mounted) return;
      setState(() {
        _campaigns.removeWhere((campaign) => campaign.id == batch.id);
        _detailRows.remove(batch.id);
        _workspace.invalidate();
        _sentRowsVersion++;
        _batchesCacheKey = null;
        _batchesCache = null;
        if (_selectedBatchId == batch.id) {
          _selectedBatchId = null;
        }
        if (_analysisBatchIds.remove(batch.id)) {
          _analysisRequest++;
          _analysisLoading = false;
          _analysisError = '';
        }
        _message = 'Stock check "${batch.title}" deleted.';
        _deletingBatchId = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _deletingBatchId = null;
      });
    }
  }

  Future<void> _editBatchDeadline(_StockCheckBatch batch) async {
    if (_editingBatchId != null) return;
    final now = DateTime.now();
    final initialStart = batch.sentAt ?? now;
    final initialEnd =
        batch.expiresAt ??
        DateTime(
          now.year,
          now.month,
          now.day,
          23,
          59,
          59,
        ).add(const Duration(days: 1));
    final result = await showDialog<DateTimeRange>(
      context: context,
      barrierColor: Colors.black26,
      builder: (_) => StockCheckDateRangePickerDialog(
        initialRange: DateTimeRange(start: initialStart, end: initialEnd),
        mode: StockCheckDateRangePickerMode.deadline,
      ),
    );
    if (result == null || !mounted) return;
    final expiresAt = DateTime(
      result.end.year,
      result.end.month,
      result.end.day,
      23,
      59,
      59,
    );
    if (!expiresAt.isAfter(DateTime.now())) {
      setState(() {
        _error = 'Choose a new deadline that ends in the future.';
        _message = '';
      });
      return;
    }
    setState(() {
      _editingBatchId = batch.id;
      _error = '';
    });
    try {
      await _client
          .from('stock_check_tasks')
          .update({
            'expires_at': expiresAt.toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('batch_id', batch.id);
      if (!mounted) return;
      setState(() {
        final index = _campaigns.indexWhere((c) => c.id == batch.id);
        if (index >= 0) {
          _campaigns[index] = StockCheckCampaign({
            ..._campaigns[index].data,
            'expires_at': expiresAt.toIso8601String(),
          });
        }
        if (_detailRows.containsKey(batch.id)) {
          _detailRows[batch.id] = _detailRows[batch.id]!
              .map((row) => row.copyWith(expiresAt: expiresAt))
              .toList();
        }
        _sentRowsVersion++;
        _batchesCacheKey = null;
        _batchesCache = null;
        _message =
            'Deadline updated for "${batch.title}" to ${_fmtDate(expiresAt)}.';
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _message = '';
      });
    } finally {
      if (mounted) setState(() => _editingBatchId = null);
    }
  }

  List<_StockCheckBatch> _batches() {
    final cacheKey = Object.hash(
      _sentRowsVersion,
      _sentSourceFilter,
      _checkKindFilter,
      _sentFrom.millisecondsSinceEpoch,
      _sentTo.millisecondsSinceEpoch,
    );
    if (_batchesCacheKey == cacheKey && _batchesCache != null) {
      return _batchesCache!;
    }
    final batches = _campaigns
        .where(
          (campaign) =>
              _campaignVisible(campaign, _sentSourceFilter) &&
              (!_canCreateKpi || campaign.kind == _checkKindFilter),
        )
        .map((campaign) => _StockCheckBatch(campaign))
        .toList();
    batches.sort((a, b) {
      final aDate = a.sentAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bDate = b.sentAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bDate.compareTo(aDate);
    });
    _batchesCacheKey = cacheKey;
    _batchesCache = batches;
    return batches;
  }

  bool _campaignVisible(StockCheckCampaign campaign, String source) {
    if (campaign.source.trim().toLowerCase() != source.trim().toLowerCase()) {
      return false;
    }
    final sentAt = campaign.sentAt;
    if (sentAt == null) return false;
    return !sentAt.isBefore(_sentFrom) && !sentAt.isAfter(_sentTo);
  }

  void _selectCheckKind(String kind) {
    if (_checkKindFilter == kind) return;
    setState(() {
      _checkKindFilter = kind;
      _selectedBatchId = null;
      _clearAnalysisSelection();
      _visibleDetailRows = [];
    });
  }

  List<_StockCheckBatch> _sourceBatches(String source) {
    return _campaigns
        .where((campaign) => _campaignVisible(campaign, source))
        .map((campaign) => _StockCheckBatch(campaign))
        .toList();
  }

  int _sourcePendingBatchCount(String source) {
    return _sourceBatches(source).where((batch) => batch.pending > 0).length;
  }

  bool _sourceHasExpiredPendingBatch(String source) {
    return _sourceBatches(
      source,
    ).any((batch) => batch.pending > 0 && batch.isExpired);
  }

  List<StockCheckTask> _selectedBatchRows(List<_StockCheckBatch> batches) {
    return _detailRows[_selectedBatchId] ?? const [];
  }

  List<StockCheckTask> _selectedAnalysisRows(List<_StockCheckBatch> batches) {
    if (batches.isEmpty) return const [];
    return _analysisBatchIds
        .expand((id) => _detailRows[id] ?? const <StockCheckTask>[])
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final visibleCampaigns = _campaigns.where(
      (campaign) =>
          _campaignVisible(campaign, _sentSourceFilter) &&
          (!_canCreateKpi || campaign.kind == _checkKindFilter),
    );
    final pending = visibleCampaigns.fold<int>(0, (sum, c) => sum + c.pending);
    final submitted = visibleCampaigns.fold<int>(
      0,
      (sum, c) => sum + c.submitted,
    );
    final batches = _batches();
    final selectedRows = _selectedBatchRows(batches);
    final selectedAnalysisRows = _selectedAnalysisRows(batches);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final header = _Header(
                    title: widget.sourceTitle,
                    pending: pending,
                    submitted: submitted,
                    total: pending + submitted,
                    onCreate: _showAnalysis || _showStoreInbox
                        ? null
                        : () => setState(() {
                            _showComposer = true;
                            _message = '';
                            _error = '';
                          }),
                    exporting: _exporting,
                    onExport: selectedRows.isEmpty || _exporting
                        ? null
                        : () => _exportSelectedStockCheckRows(
                            selectedRows: selectedRows,
                            selectedAnalysisRows: selectedAnalysisRows,
                            analysis: _showAnalysis,
                          ),
                  );

                  if (_showStoreInbox && _hasStoreInbox) {
                    return Padding(
                      padding: const EdgeInsets.all(22),
                      child: Column(
                        children: [
                          _StockCheckTopTabs(
                            analysis: _showAnalysis,
                            onChanged: (value) {
                              setState(() => _showAnalysis = value);
                            },
                          ),
                          const SizedBox(height: 16),
                          header,
                          const SizedBox(height: 16),
                          _StoreStockCheckTabs(
                            showInbox: _showStoreInbox,
                            pendingCount: widget.storeInboxPendingCount,
                            overdueCount: widget.storeInboxOverdueCount,
                            onChanged: (value) {
                              setState(() => _showStoreInbox = value);
                            },
                          ),
                          const SizedBox(height: 10),
                          Expanded(
                            child: BranchStockCheckPage(
                              branchName: _storeStockCheckDestination,
                              embedded: true,
                              onBack: () =>
                                  setState(() => _showStoreInbox = false),
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  final workspaceHeight = math.max(
                    680.0,
                    constraints.maxHeight * .76,
                  );
                  final analysisHeight = math.max(
                    760.0,
                    constraints.maxHeight - 150,
                  );
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      children: [
                        _StockCheckTopTabs(
                          analysis: _showAnalysis,
                          onChanged: (value) {
                            setState(() => _showAnalysis = value);
                          },
                        ),
                        const SizedBox(height: 16),
                        if (!_showAnalysis) ...[
                          header,
                          const SizedBox(height: 16),
                        ],
                        if (_hasStoreInbox) ...[
                          _StoreStockCheckTabs(
                            showInbox: _showStoreInbox,
                            pendingCount: widget.storeInboxPendingCount,
                            overdueCount: widget.storeInboxOverdueCount,
                            onChanged: (value) {
                              setState(() => _showStoreInbox = value);
                            },
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_canCreateKpi &&
                            _sentSourceFilter == 'inventory') ...[
                          StockCheckKindSelector(
                            value: _checkKindFilter,
                            onChanged: _selectCheckKind,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_showAnalysis)
                          SizedBox(
                            height: analysisHeight,
                            child: _analysisLoading && _checkKindFilter != 'kpi'
                                ? _detailWaiting('Loading selected projects...')
                                : _StockCheckAnalysisPanel(
                                    preserveBranchLabels: _hasStoreInbox,
                                    isKpi:
                                        _canCreateKpi &&
                                        _checkKindFilter == 'kpi',
                                    isLoading: _analysisLoading,
                                    loadError: _analysisError,
                                    loadedProjects: _analysisBatchIds
                                        .where(_detailRows.containsKey)
                                        .length,
                                    onRetry: () => _loadAnalysisSelection(
                                      batches,
                                      Set.of(_analysisBatchIds),
                                    ),
                                    batches: batches,
                                    selectedBatchIds: _analysisBatchIds,
                                    rows: selectedAnalysisRows,
                                    loadAdjustments: _adjustmentSource.load,
                                    branchContacts: _branchContacts,
                                    onSelectBatches: () =>
                                        _openAnalysisBatchPicker(batches),
                                  ),
                          )
                        else ...[
                          SizedBox(
                            height: workspaceHeight,
                            child: _buildWorkspace(
                              batches,
                              selectedRows,
                              selectedAnalysisRows,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                reverseDuration: const Duration(milliseconds: 180),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position:
                        Tween<Offset>(
                          begin: const Offset(.18, 0),
                          end: Offset.zero,
                        ).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOutCubic,
                          ),
                        ),
                    child: child,
                  ),
                ),
                child: _showComposer
                    ? _buildComposerOverlay()
                    : const SizedBox.shrink(key: ValueKey('composer-closed')),
              ),
            ),
            if (_refreshing || _sending || _editingBatchId != null) ...[
              const Positioned.fill(
                child: ModalBarrier(
                  color: Color(0x66F4F7FB),
                  dismissible: false,
                ),
              ),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 18,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(color: Color(0x220F172A), blurRadius: 24),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      const SizedBox(width: 14),
                      Text(
                        _sending
                            ? 'Sending stock check...'
                            : _editingBatchId != null
                            ? 'Updating deadline...'
                            : _loading
                            ? 'Opening stock checks...'
                            : 'Refreshing stock checks...',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_exporting)
              const Positioned.fill(child: _StockCheckExportOverlay()),
          ],
        ),
      ),
    );
  }

  Future<void> _exportSelectedStockCheckRows({
    required List<StockCheckTask> selectedRows,
    required List<StockCheckTask> selectedAnalysisRows,
    required bool analysis,
  }) async {
    if (_exporting || selectedRows.isEmpty) return;
    setState(() {
      _exporting = true;
      _error = '';
    });

    // Let Flutter paint the loading overlay before the Excel workbook is built.
    await Future<void>.delayed(const Duration(milliseconds: 80));

    try {
      if (analysis) {
        await StockCheckExcelExporter.exportAnalysis(
          preserveBranchLabels: _hasStoreInbox,
          rows: selectedAnalysisRows,
          title: 'Stock Check Accuracy Analysis',
        );
      } else {
        await StockCheckExcelExporter.export(
          preserveBranchLabels: _hasStoreInbox,
          rows: _visibleDetailRows.isEmpty ? selectedRows : _visibleDetailRows,
          title: selectedRows.first.title,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _buildComposerOverlay() {
    final size = MediaQuery.sizeOf(context);
    final panelWidth = size.width >= 1000
        ? math.min(size.width * .52, 920.0)
        : size.width * .94;
    return Stack(
      key: const ValueKey('composer-open'),
      children: [
        Positioned.fill(
          child: ModalBarrier(
            color: const Color(0x300F172A),
            dismissible: !_sending,
            onDismiss: _sending
                ? null
                : () => setState(() => _showComposer = false),
          ),
        ),
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: panelWidth,
          child: Material(
            key: const ValueKey('create-stock-check-side-panel'),
            color: Colors.white,
            elevation: 20,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              bottomLeft: Radius.circular(18),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 14),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.fact_check_rounded,
                        color: AppColors.primaryColor,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Create New Stock Check',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF111827),
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Set the branches, items and completion window.',
                              style: TextStyle(color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      Tooltip(
                        message:
                            'CSV or XLSX: item_code, item_name; branch is optional',
                        child: panelWidth < 560
                            ? IconButton.filled(
                                tooltip: 'Import Items',
                                onPressed: _importProductsFile,
                                style: IconButton.styleFrom(
                                  backgroundColor: AppColors.primaryColor,
                                  foregroundColor: Colors.white,
                                ),
                                icon: const Icon(Icons.upload_file_rounded),
                              )
                            : FilledButton.icon(
                                onPressed: _importProductsFile,
                                icon: const Icon(Icons.upload_file_rounded),
                                label: const Text('Import Items'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.primaryColor,
                                  foregroundColor: Colors.white,
                                  textStyle: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 13,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Close create stock check',
                        onPressed: _sending
                            ? null
                            : () => setState(() => _showComposer = false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: _buildComposer(),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: _sending
                              ? null
                              : () => setState(() => _showComposer = false),
                          child: const Text(
                            'Close',
                            style: TextStyle(
                              color: AppColors.secondaryColor,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _sending ? null : _send,
                          icon: const Icon(Icons.send_rounded),
                          label: const Text('Send Stock Check'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primaryColor,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildComposer() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_canCreateKpi) ...[
          Material(
            key: const ValueKey('stock-check-kpi-option'),
            color: const Color(0xFFF0F7FF),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFFBFDBFE)),
            ),
            child: Column(
              children: [
                CheckboxListTile(
                  title: const Text('KPI Stock Check'),
                  subtitle: const Text(
                    'Track quarterly inventory accuracy separately.',
                  ),
                  value: _isKpi,
                  onChanged: (value) => setState(() => _isKpi = value ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
                if (_isKpi)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: InventoryDropdownFormField<int>(
                            key: const ValueKey('stock-check-kpi-year'),
                            initialValue: _kpiYear,
                            decoration: const InputDecoration(
                              labelText: 'KPI year',
                            ),
                            items: [
                              for (
                                var year = DateTime.now().year - 5;
                                year <= DateTime.now().year + 2;
                                year++
                              )
                                DropdownMenuItem(
                                  value: year,
                                  child: Text('$year'),
                                ),
                            ],
                            onChanged: (value) =>
                                setState(() => _kpiYear = value ?? _kpiYear),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: InventoryDropdownFormField<int>(
                            key: const ValueKey('stock-check-kpi-quarter'),
                            initialValue: _kpiQuarter,
                            decoration: const InputDecoration(
                              labelText: 'Quarter',
                            ),
                            items: [
                              for (var quarter = 1; quarter <= 4; quarter++)
                                DropdownMenuItem(
                                  value: quarter,
                                  child: Text('Q$quarter'),
                                ),
                            ],
                            onChanged: (value) => setState(
                              () => _kpiQuarter = value ?? _kpiQuarter,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
        const Text(
          'Stock Check title',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _titleController,
          decoration: _decoration('Stock check title'),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 22),
        const Text(
          'Branches and items',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final destinations = KeyedSubtree(
              key: const ValueKey('stock-check-destinations'),
              child: _BranchPickerField(
                selectedCount: _selectedBranches.length,
                totalCount: _branches.length,
                preview: _branchPreviewText(),
                onTap: _branches.isEmpty ? () {} : _openBranchPicker,
              ),
            );
            final items = KeyedSubtree(
              key: const ValueKey('stock-check-items'),
              child: _ProductPickerField(
                productCount: _items.length,
                importCount: _importRows.length,
                preview: _productPreviewText(),
                onTap: _openProductPicker,
              ),
            );
            if (constraints.maxWidth < 560) {
              return Column(
                children: [destinations, const SizedBox(height: 12), items],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: destinations),
                const SizedBox(width: 12),
                Expanded(child: items),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        _DeadlinePickerField(
          label: '${_fmtDate(_deadlineFrom)}  to  ${_fmtDate(_deadlineTo)}',
          onTap: _pickDeadlineRange,
        ),
        const SizedBox(height: 22),
        const Divider(height: 1),
        const SizedBox(height: 18),
        const Text(
          'Additional options',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final barcode = _BarcodeStickerOption(
              value: _includeBarcodeStickerCheck,
              onChanged: (value) =>
                  setState(() => _includeBarcodeStickerCheck = value),
            );
            final status = _ItemStatusOption(
              enabled: _includeItemStatus,
              optionCount: _itemStatusOptions.length,
              onTap: _configureItemStatus,
            );
            if (constraints.maxWidth < 560) {
              return Column(
                children: [barcode, const SizedBox(height: 10), status],
              );
            }
            return Row(
              children: [
                Expanded(child: barcode),
                const SizedBox(width: 10),
                Expanded(child: status),
              ],
            );
          },
        ),
        if (_importRows.isNotEmpty) ...[
          const SizedBox(height: 12),
          _ImportPreview(
            rows: _importRows,
            onClear: () => setState(() => _importRows.clear()),
          ),
        ],
        if (_message.isNotEmpty || _error.isNotEmpty) ...[
          const SizedBox(height: 12),
          if (_message.isNotEmpty) _Banner(message: _message, ok: true),
          if (_error.isNotEmpty) _Banner(message: _error, ok: false),
        ],
      ],
    );
  }

  Widget _buildWorkspace(
    List<_StockCheckBatch> batches,
    List<StockCheckTask> selectedRows,
    List<StockCheckTask> selectedAnalysisRows,
  ) {
    if (batches.isEmpty) {
      return const _EmptyState();
    }
    final effectiveSelectedBatchId = selectedRows.isEmpty
        ? _selectedBatchId
        : selectedRows.first.batchId;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 365,
          child: _Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _PanelTitle(
                  icon: Icons.view_agenda_rounded,
                  title: 'Sent Stock Checks',
                ),
                const SizedBox(height: 10),
                if (_canSendToStore) ...[
                  _SentSourceToggle(
                    value: _sentSourceFilter,
                    inventoryCount: _sourcePendingBatchCount('inventory'),
                    storeCount: _sourcePendingBatchCount('store'),
                    inventoryDanger: _sourceHasExpiredPendingBatch('inventory'),
                    storeDanger: _sourceHasExpiredPendingBatch('store'),
                    onChanged: (value) {
                      setState(() {
                        _sentSourceFilter = value;
                        if (value != 'inventory') _checkKindFilter = 'regular';
                        _selectedBatchId = null;
                        _clearAnalysisSelection();
                        _visibleDetailRows = [];
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                _DateRangeFilterButton(
                  label: '${_fmtDate(_sentFrom)}  to  ${_fmtDate(_sentTo)}',
                  onPressed: _pickSentDateRange,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView.separated(
                    itemCount: batches.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final batch = batches[index];
                      return _StockCheckBatchCard(
                        batch: batch,
                        selected: batch.id == effectiveSelectedBatchId,
                        deleting: _deletingBatchId == batch.id,
                        onTap: () => _selectBatch(batch),
                        canManage:
                            _sentSourceFilter == widget.source.toLowerCase(),
                        onEditDeadline: () => _editBatchDeadline(batch),
                        onDelete: () => _deleteBatch(batch),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: _showAnalysis
              ? _StockCheckAnalysisPanel(
                  preserveBranchLabels: _hasStoreInbox,
                  isKpi: _canCreateKpi && _checkKindFilter == 'kpi',
                  isLoading: _analysisLoading,
                  loadError: _analysisError,
                  loadedProjects: _analysisBatchIds
                      .where(_detailRows.containsKey)
                      .length,
                  onRetry: () => _loadAnalysisSelection(
                    batches,
                    Set.of(_analysisBatchIds),
                  ),
                  batches: batches,
                  selectedBatchIds: _analysisBatchIds,
                  rows: selectedAnalysisRows,
                  loadAdjustments: _adjustmentSource.load,
                  branchContacts: _branchContacts,
                  onSelectBatches: () => _openAnalysisBatchPicker(batches),
                )
              : _selectedBatchId == null
              ? _detailWaiting(
                  'Select a stock check to load its details.',
                  loading: false,
                )
              : _loadingBatchId == _selectedBatchId
              ? _detailWaiting('Loading stock check details...')
              : _detailError.isNotEmpty
              ? _Panel(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_detailError),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () => _selectBatch(
                            batches.firstWhere((b) => b.id == _selectedBatchId),
                          ),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : _StockCheckResultTable(
                  rows: selectedRows,
                  onFilteredRowsChanged: (rows) {
                    _visibleDetailRows = rows;
                  },
                  onRowUpdated: _replaceSentRow,
                ),
        ),
      ],
    );
  }

  void _replaceSentRow(StockCheckTask updated) {
    setState(() {
      final rows = _detailRows[updated.batchId];
      if (rows == null) return;
      final index = rows.indexWhere((row) => row.id == updated.id);
      if (index >= 0) {
        rows[index] = updated;
        final campaignIndex = _campaigns.indexWhere(
          (c) => c.id == updated.batchId,
        );
        if (campaignIndex >= 0) {
          final counted = rows.where(
            (r) => r.isSubmitted && r.systemQty != null && r.actualQty != null,
          );
          _campaigns[campaignIndex] = StockCheckCampaign({
            ..._campaigns[campaignIndex].data,
            'submitted': rows.where((r) => r.isSubmitted).length,
            'counted': counted.length,
            'correct': counted
                .where(
                  (r) =>
                      (r.variance ?? 0).abs() <= _stockCheckAccuracyTolerance,
                )
                .length,
          });
        }
        _sentRowsVersion++;
        _batchesCacheKey = null;
        _batchesCache = null;
      }
    });
  }

  Widget _detailWaiting(String message, {bool loading = true}) => _Panel(
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading) ...[
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
          ],
          Text(message, style: const TextStyle(fontWeight: FontWeight.w800)),
        ],
      ),
    ),
  );

  Future<void> _selectBatch(_StockCheckBatch batch) async {
    setState(() {
      _selectedBatchId = batch.id;
      _clearAnalysisSelection();
      _analysisBatchIds.add(batch.id);
      _visibleDetailRows = [];
      _detailError = '';
      _loadingBatchId = _detailRows.containsKey(batch.id) ? null : batch.id;
    });
    if (_detailRows.containsKey(batch.id)) return;
    try {
      final rows = await _workspace.details(batch.id, batch.total);
      if (!mounted) return;
      setState(() {
        _detailRows[batch.id] = rows;
        if (_selectedBatchId == batch.id) _loadingBatchId = null;
      });
    } catch (e) {
      if (!mounted || _selectedBatchId != batch.id) return;
      setState(() {
        _loadingBatchId = null;
        _detailError = e.toString();
      });
    }
  }

  Future<void> _openAnalysisBatchPicker(List<_StockCheckBatch> batches) async {
    if (_analysisLoading) return;
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _AnalysisBatchPickerDialog(
        batches: batches,
        selectedBatchIds: _analysisBatchIds,
      ),
    );
    if (selected == null || !mounted) return;
    await _loadAnalysisSelection(batches, selected);
  }

  void _clearAnalysisSelection() {
    _analysisRequest++;
    _analysisLoading = false;
    _analysisError = '';
    _analysisBatchIds.clear();
  }

  Future<void> _loadAnalysisSelection(
    List<_StockCheckBatch> batches,
    Set<String> selected,
  ) async {
    final request = ++_analysisRequest;
    setState(() {
      _analysisBatchIds
        ..clear()
        ..addAll(selected);
      _analysisLoading = selected.any((id) => !_detailRows.containsKey(id));
      _analysisError = '';
    });
    try {
      for (final batch in batches.where(
        (batch) => selected.contains(batch.id),
      )) {
        if (_detailRows.containsKey(batch.id)) continue;
        final rows = await _workspace.details(batch.id, batch.total);
        if (!mounted || request != _analysisRequest) return;
        setState(() => _detailRows[batch.id] = rows);
      }
      if (mounted && request == _analysisRequest) {
        setState(() => _analysisLoading = false);
      }
    } catch (e) {
      if (!mounted || request != _analysisRequest) return;
      setState(() {
        _analysisLoading = false;
        _analysisError = e.toString();
      });
      if (_checkKindFilter != 'kpi') {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load selected projects: $e')),
        );
      }
    }
  }

  InputDecoration _decoration(String hint) {
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: AppColors.backgroundWidget,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primaryColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primaryColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primaryColor),
      ),
    );
  }

  String _branchPreviewText() {
    if (_branches.isEmpty) return 'No branches loaded';
    if (_selectedBranches.isEmpty) return '';
    if (_selectedBranches.length == _branches.length) return 'All branches';
    return _selectedBranches
            .take(3)
            .map((branch) => StoreBranchIdentityRegistry.displayName(branch))
            .join(', ') +
        (_selectedBranches.length > 3
            ? ' +${_selectedBranches.length - 3} more'
            : '');
  }

  String _productPreviewText() {
    if (_items.isEmpty && _importRows.isEmpty) return 'Choose Items';
    final parts = <String>[];
    if (_items.isNotEmpty) parts.add('${_items.length} item(s)');
    if (_importRows.isNotEmpty) {
      parts.add('${_importRows.length} imported item(s)');
    }
    return parts.join(' + ');
  }

  Future<void> _openBranchPicker() async {
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _BranchPickerDialog(
        branches: _branches,
        selectedBranches: _selectedBranches,
      ),
    );

    if (selected == null || !mounted) return;
    setState(() {
      _selectedBranches
        ..clear()
        ..addAll(selected);
    });
  }

  Future<void> _openProductPicker() async {
    final selected = await showDialog<List<_StockCheckItem>>(
      context: context,
      builder: (_) =>
          _ProductPickerDialog(client: _client, initiallySelected: _items),
    );

    if (selected == null || !mounted) return;
    setState(() {
      _items
        ..clear()
        ..addAll(selected);
    });
  }

  Future<void> _pickSentDateRange() async {
    final result = await showDialog<DateTimeRange>(
      context: context,
      barrierColor: Colors.black26,
      builder: (_) => StockCheckDateRangePickerDialog(
        initialRange: DateTimeRange(start: _sentFrom, end: _sentTo),
        mode: StockCheckDateRangePickerMode.history,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _sentFrom = DateTime(
        result.start.year,
        result.start.month,
        result.start.day,
      );
      _sentTo = DateTime(
        result.end.year,
        result.end.month,
        result.end.day,
        23,
        59,
        59,
      );
      _selectedBatchId = null;
      _clearAnalysisSelection();
    });
    await _load();
  }

  Future<void> _pickDeadlineRange() async {
    final result = await showDialog<DateTimeRange>(
      context: context,
      barrierColor: Colors.black26,
      builder: (_) => StockCheckDateRangePickerDialog(
        initialRange: DateTimeRange(start: _deadlineFrom, end: _deadlineTo),
        mode: StockCheckDateRangePickerMode.deadline,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _deadlineFrom = DateTime(
        result.start.year,
        result.start.month,
        result.start.day,
      );
      _deadlineTo = DateTime(
        result.end.year,
        result.end.month,
        result.end.day,
        23,
        59,
        59,
      );
    });
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _StockCheckResultTable extends StatefulWidget {
  final List<StockCheckTask> rows;
  final ValueChanged<List<StockCheckTask>>? onFilteredRowsChanged;
  final ValueChanged<StockCheckTask>? onRowUpdated;

  const _StockCheckResultTable({
    required this.rows,
    this.onFilteredRowsChanged,
    this.onRowUpdated,
  });

  @override
  State<_StockCheckResultTable> createState() => _StockCheckResultTableState();
}

class _StockCheckAnalysisPanel extends StatefulWidget {
  final bool preserveBranchLabels;
  final Future<StockCheckKpiAdjustments> Function(List<StockCheckCampaign>)?
  loadAdjustments;
  final bool isKpi;
  final bool isLoading;
  final String loadError;
  final int loadedProjects;
  final VoidCallback? onRetry;
  final List<_StockCheckBatch> batches;
  final Set<String> selectedBatchIds;
  final List<StockCheckTask> rows;
  final Map<String, _BranchEmailContact> branchContacts;
  final VoidCallback onSelectBatches;

  const _StockCheckAnalysisPanel({
    this.preserveBranchLabels = false,
    this.loadAdjustments,
    this.isKpi = false,
    this.isLoading = false,
    this.loadError = '',
    this.loadedProjects = 0,
    this.onRetry,
    required this.batches,
    required this.selectedBatchIds,
    required this.rows,
    required this.branchContacts,
    required this.onSelectBatches,
  });

  @override
  State<_StockCheckAnalysisPanel> createState() =>
      _StockCheckAnalysisPanelState();
}

class _StockCheckAnalysisPanelState extends State<_StockCheckAnalysisPanel> {
  final _searchController = TextEditingController();
  List<StockCheckTask>? _cachedRows;
  _StockCheckAnalysisReport? _cachedReport;
  String _search = '';
  String _status = 'ALL';
  String _accuracyBand = 'ALL';
  String _analysisBranch = 'ALL';
  String _sortBy = 'accuracy';
  bool _sortDescending = false;
  bool _exporting = false;
  bool _exportingComparison = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  _StockCheckAnalysisReport _reportFor(List<StockCheckTask> rows) {
    if (identical(_cachedRows, rows) && _cachedReport != null) {
      return _cachedReport!;
    }
    _cachedRows = rows;
    _cachedReport = _StockCheckAnalysisReport(rows);
    return _cachedReport!;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isKpi) {
      return StockCheckKpiAnalysisPanel(
        loadAdjustments: widget.loadAdjustments,
        isLoading: widget.isLoading,
        loadError: widget.loadError,
        loadedProjects: widget.loadedProjects,
        onRetry: widget.onRetry,
        projects: widget.batches
            .where((batch) => widget.selectedBatchIds.contains(batch.id))
            .map((batch) => batch.campaign)
            .toList(),
        rows: widget.rows,
        onSelectProjects: widget.onSelectBatches,
      );
    }
    final report = _reportFor(widget.rows);
    final availableBranches = report.branches.map((e) => e.branch).toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final selectedBranch = availableBranches.contains(_analysisBranch)
        ? _analysisBranch
        : 'ALL';
    var branches = report.branches;
    final needle = _search.trim().toLowerCase();
    branches = branches.where((branch) {
      final branchOk =
          selectedBranch == 'ALL' || branch.branch == selectedBranch;
      final statusOk = switch (_status) {
        'warning' => branch.hasDeadlineRisk,
        'incomplete' => branch.pending > 0,
        'complete' => branch.pending == 0,
        _ => true,
      };
      final accuracyOk = switch (_accuracyBand) {
        'gte75' => branch.accuracyRate >= 75,
        'lt75' => branch.accuracyRate < 75,
        _ => true,
      };
      final searchOk =
          needle.isEmpty ||
          StoreBranchIdentityRegistry.displayName(
            branch.branch,
          ).toLowerCase().contains(needle);
      return branchOk && statusOk && accuracyOk && searchOk;
    }).toList();
    branches.sort((a, b) {
      final aValue = _sortBy == 'completion'
          ? a.completionRate
          : a.accuracyRate;
      final bValue = _sortBy == 'completion'
          ? b.completionRate
          : b.accuracyRate;
      final primary = aValue.compareTo(bValue);
      if (primary != 0) return _sortDescending ? -primary : primary;
      if (a.hasDeadlineRisk != b.hasDeadlineRisk) {
        return a.hasDeadlineRisk ? -1 : 1;
      }
      return a.branch.toLowerCase().compareTo(b.branch.toLowerCase());
    });
    final notStartedReminderBranches = report.branches
        .where((branch) => branch.submitted == 0 && branch.pending > 0)
        .toList();
    final notFinishedReminderBranches = report.branches
        .where((branch) => branch.submitted > 0 && branch.pending > 0)
        .toList();

    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Expanded(
                child: _AnalysisHeaderSummary(
                  report: report,
                  selectedProjects: widget.selectedBatchIds.length,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.onSelectBatches,
                      icon: const Icon(
                        Icons.rule_folder_rounded,
                        color: AppColors.secondaryColor,
                      ),
                      label: Text(
                        '${widget.selectedBatchIds.length} Project(s)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: AppColors.secondaryColor,
                        ),
                      ),
                    ),
                    _BulkReminderButton(
                      label: 'Email Not Started',
                      count: notStartedReminderBranches.length,
                      icon: Icons.forward_to_inbox_rounded,
                      color: const Color(0xFFEA580C),
                      onPressed: notStartedReminderBranches.isEmpty
                          ? null
                          : () => _openBulkReminderEmail(
                              branches: notStartedReminderBranches,
                              type: _BulkReminderType.notStarted,
                            ),
                    ),
                    _BulkReminderButton(
                      label: 'Email Not Finished',
                      count: notFinishedReminderBranches.length,
                      icon: Icons.mark_email_unread_rounded,
                      color: const Color(0xFFDC2626),
                      onPressed: notFinishedReminderBranches.isEmpty
                          ? null
                          : () => _openBulkReminderEmail(
                              branches: notFinishedReminderBranches,
                              type: _BulkReminderType.notFinished,
                            ),
                    ),
                    FilledButton.icon(
                      onPressed: widget.rows.isEmpty || _exporting
                          ? null
                          : _exportAnalysis,
                      icon: _exporting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.download_rounded),
                      label: Text(
                        _exporting ? 'Preparing...' : 'Export Report',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primaryColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _AnalysisProjectStrip(
                  batches: widget.batches
                      .where(
                        (batch) => widget.selectedBatchIds.contains(batch.id),
                      )
                      .toList(),
                  onTap: widget.onSelectBatches,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 320,
                child: _AnalysisBranchPicker(
                  value: selectedBranch,
                  branches: availableBranches,
                  onChanged: (value) {
                    setState(() {
                      _analysisBranch = value;
                      _search = '';
                      _searchController.clear();
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _AnalysisMetricCard(
                label: 'Overall accuracy',
                value: '${report.accuracyRate.toStringAsFixed(1)}%',
                icon: Icons.verified_rounded,
                color: _scoreColor(report.accuracyRate),
              ),
              const SizedBox(width: 10),
              _AnalysisMetricCard(
                label: 'Completion',
                value: '${report.completionRate.toStringAsFixed(1)}%',
                icon: Icons.task_alt_rounded,
                color: AppColors.primaryColor,
              ),
              const SizedBox(width: 10),
              _AnalysisMetricCard(
                label: 'Different items',
                value: report.different.toString(),
                icon: Icons.troubleshoot_rounded,
                color: const Color(0xFFF97316),
              ),
              const SizedBox(width: 10),
              _AnalysisMetricCard(
                label: 'Branches at risk',
                value: report.riskyBranches.toString(),
                icon: Icons.warning_amber_rounded,
                color: const Color(0xFFDC2626),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _AnalysisMetricCard(
                label: 'Not started branches',
                value: report.notStartedBranches.toString(),
                icon: Icons.flag_circle_rounded,
                color: const Color(0xFF64748B),
              ),
              const SizedBox(width: 10),
              _AnalysisMetricCard(
                label: 'Completed branches',
                value: report.completedBranches.toString(),
                icon: Icons.verified_user_rounded,
                color: const Color(0xFF16A34A),
              ),
              const SizedBox(width: 10),
              _AnalysisMetricCard(
                label: 'Non-zero checked',
                value: report.nonZeroCounted.toString(),
                icon: Icons.dataset_rounded,
                color: const Color(0xFF7C3AED),
              ),
              const SizedBox(width: 10),
              _AnalysisMetricCard(
                label: 'Below 75%',
                value: report.below75Branches.toString(),
                icon: Icons.trending_down_rounded,
                color: const Color(0xFFEA580C),
              ),
            ],
          ),
          _AnalysisToolbar(
            searchController: _searchController,
            status: _status,
            accuracyBand: _accuracyBand,
            sortBy: _sortBy,
            sortDescending: _sortDescending,
            onSearchChanged: (value) => setState(() => _search = value),
            onStatusChanged: (value) => setState(() => _status = value),
            onAccuracyBandChanged: (value) {
              setState(() => _accuracyBand = value);
            },
            onSortChanged: (value) => setState(() => _sortBy = value),
            onDirectionToggle: () {
              setState(() => _sortDescending = !_sortDescending);
            },
          ),
          const SizedBox(height: 12),
          if (report.comparisonRows.isNotEmpty) ...[
            _ComparisonSummary(
              rows: report.comparisonRows
                  .where(
                    (row) =>
                        selectedBranch == 'ALL' || row.branch == selectedBranch,
                  )
                  .toList(),
              exporting: _exportingComparison,
              onExport: () => _exportComparison(report.allComparisonRows),
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: branches.isEmpty
                ? const Center(
                    child: Text(
                      'No branch analysis available for the selected projects.',
                      style: TextStyle(
                        color: AppColors.subText,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: branches.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      return _BranchAccuracyCard(
                        rank: index + 1,
                        row: branches[index],
                        contact: widget.branchContacts[branches[index].branch],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Color _scoreColor(double value) {
    if (value >= 95) return const Color(0xFF16A34A);
    if (value >= 85) return AppColors.primaryColor;
    if (value >= 70) return const Color(0xFFF97316);
    return const Color(0xFFDC2626);
  }

  Future<void> _exportAnalysis() async {
    setState(() => _exporting = true);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    try {
      await StockCheckExcelExporter.exportAnalysis(
        preserveBranchLabels: widget.preserveBranchLabels,
        rows: widget.rows,
        title: 'Stock Check Accuracy Analysis',
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportComparison(
    List<_StockCheckComparisonRow> comparisons,
  ) async {
    if (comparisons.isEmpty || _exportingComparison) return;
    setState(() => _exportingComparison = true);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    try {
      final rows = <StockCheckProjectComparisonExportRow>[];
      for (final comparison in comparisons) {
        for (final item in comparison.comparableItems) {
          rows.add(
            StockCheckProjectComparisonExportRow(
              branch: comparison.branch,
              itemCode: item.itemCode,
              itemName: item.itemName,
              firstProject: comparison.firstTitle,
              firstIncluded: item.first != null,
              firstSystemQty: item.first?.systemQty,
              firstActualQty: item.first?.actualQty,
              secondProject: comparison.lastTitle,
              secondIncluded: item.last != null,
              secondSystemQty: item.last?.systemQty,
              secondActualQty: item.last?.actualQty,
            ),
          );
        }
      }
      await StockCheckExcelExporter.exportProjectComparison(
        preserveBranchLabels: widget.preserveBranchLabels,
        rows: rows,
        title: 'Stock Check Project Comparison',
      );
    } finally {
      if (mounted) setState(() => _exportingComparison = false);
    }
  }

  Future<void> _openBulkReminderEmail({
    required List<_StockCheckBranchAnalysis> branches,
    required _BulkReminderType type,
  }) async {
    final branchContacts = branches
        .map((branch) => widget.branchContacts[branch.branch])
        .whereType<_BranchEmailContact>()
        .where((contact) => contact.email.trim().isNotEmpty)
        .toList();
    final toEmails = _distinctEmails(
      branchContacts.map((contact) => contact.email),
    );
    if (toEmails.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No branch emails found for the selected reminder.'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
      return;
    }

    final ccEmails = _distinctEmails([
      'Inventory@alain-pharmacy.com',
      'ahmad.alkouz@alain-pharmacy.com',
      ...branchContacts.map((contact) => contact.zoneManagerEmail),
    ]);
    final projectLabel =
        widget.selectedBatchIds.length == 1 && widget.rows.isNotEmpty
        ? widget.rows.first.title
        : '${widget.selectedBatchIds.length} stock check projects';
    final timeRemaining = _stockCheckTimeRemaining(
      branches.expand((branch) => branch.rows).map((row) => row.expiresAt),
    );
    final subject = switch (type) {
      _BulkReminderType.notStarted =>
        'Stock Check Reminder - Not Started - $projectLabel',
      _BulkReminderType.notFinished =>
        'Stock Check Reminder - Not Finished - $projectLabel',
    };
    final body = switch (type) {
      _BulkReminderType.notStarted =>
        'Dear Team,\n\n'
            'Your branch has not started the assigned Stock Check.\n'
            '$timeRemaining\n\n'
            'Please open Stock Check, enter System Qty and Actual Qty, then submit your completed items.\n\n'
            'Thank you.',
      _BulkReminderType.notFinished =>
        'Dear Team,\n\n'
            'Your branch has started the assigned Stock Check but still has pending items.\n'
            '$timeRemaining\n\n'
            'Please complete the remaining items and submit them from the Stock Check page.\n\n'
            'Thank you.',
    };
    final subjectEncoded = Uri.encodeComponent(subject);
    final bodyEncoded = Uri.encodeComponent(body);
    final ccEncoded = Uri.encodeComponent(ccEmails.join(';'));
    final mailto =
        'mailto:${toEmails.join(';')}'
        '?subject=$subjectEncoded'
        '&body=$bodyEncoded'
        '&cc=$ccEncoded';
    final opened = await launchUrl(
      Uri.parse(mailto),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open the email app.'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
    }
  }

  List<String> _distinctEmails(Iterable<String> emails) {
    final seen = <String>{};
    final result = <String>[];
    for (final email in emails) {
      final value = email.trim();
      if (value.isEmpty) continue;
      final key = value.toLowerCase();
      if (seen.add(key)) result.add(value);
    }
    return result;
  }
}

class _AnalysisProjectStrip extends StatelessWidget {
  final List<_StockCheckBatch> batches;
  final VoidCallback onTap;

  const _AnalysisProjectStrip({required this.batches, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final label = batches.isEmpty
        ? 'Choose projects to compare'
        : batches.map((batch) => batch.title).take(3).join(' - ');
    return Material(
      color: const Color(0xFFF0FDFA),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF99F6E4)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.compare_arrows_rounded,
                color: Color(0xFF0F766E),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF0F766E),
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnalysisBranchPicker extends StatelessWidget {
  final String value;
  final List<String> branches;
  final ValueChanged<String> onChanged;

  const _AnalysisBranchPicker({
    required this.value,
    required this.branches,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final label = value == 'ALL'
        ? 'All branches'
        : StoreBranchIdentityRegistry.displayName(value);
    return InkWell(
      onTap: () async {
        final selected = await showDialog<String>(
          context: context,
          builder: (_) =>
              _AnalysisBranchSearchDialog(branches: branches, selected: value),
        );
        if (selected != null) onChanged(selected);
      },
      borderRadius: BorderRadius.circular(14),
      child: InputDecorator(
        decoration: _StockCheckResultTableState._filterDecoration(
          'Branch Filter',
          icon: Icons.storefront_rounded,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
            const Icon(Icons.search_rounded, color: AppColors.subText),
          ],
        ),
      ),
    );
  }
}

class _AnalysisBranchSearchDialog extends StatefulWidget {
  final List<String> branches;
  final String selected;

  const _AnalysisBranchSearchDialog({
    required this.branches,
    required this.selected,
  });

  @override
  State<_AnalysisBranchSearchDialog> createState() =>
      _AnalysisBranchSearchDialogState();
}

class _AnalysisBranchSearchDialogState
    extends State<_AnalysisBranchSearchDialog> {
  final _controller = TextEditingController();
  String _search = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needle = _search.trim().toLowerCase();
    final options = [
      'ALL',
      ...widget.branches.where(
        (branch) =>
            needle.isEmpty ||
            StoreBranchIdentityRegistry.displayName(
              branch,
            ).toLowerCase().contains(needle),
      ),
    ];
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 430.w,
        height: 800.h,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.primaryColor.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.storefront_rounded,
                      color: AppColors.primaryColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Filter on branch',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                decoration: _StockCheckResultTableState._filterDecoration(
                  'Search branch',
                  icon: Icons.search_rounded,
                ),
                onChanged: (value) => setState(() => _search = value),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.separated(
                  itemCount: options.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: AppColors.border),
                  itemBuilder: (context, index) {
                    final branch = options[index];
                    final selected = branch == widget.selected;
                    return ListTile(
                      selected: selected,
                      selectedTileColor: AppColors.primaryColor.withValues(
                        alpha: .08,
                      ),
                      leading: Icon(
                        selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: selected
                            ? AppColors.primaryColor
                            : AppColors.subText,
                      ),
                      title: Text(
                        branch == 'ALL'
                            ? 'All branches'
                            : StoreBranchIdentityRegistry.displayName(branch),
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      onTap: () => Navigator.pop(context, branch),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnalysisHeaderSummary extends StatelessWidget {
  final _StockCheckAnalysisReport report;
  final int selectedProjects;

  const _AnalysisHeaderSummary({
    required this.report,
    required this.selectedProjects,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: AppColors.primaryColor.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Icon(
            Icons.analytics_rounded,
            color: AppColors.primaryColor,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Stock Check Accuracy Analysis',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 3),
              Text(
                '$selectedProjects project(s) • ${report.branches.length} branch(es) • ${report.submitted} submitted item(s)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.subText,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AnalysisToolbar extends StatelessWidget {
  final TextEditingController searchController;
  final String status;
  final String accuracyBand;
  final String sortBy;
  final bool sortDescending;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String> onStatusChanged;
  final ValueChanged<String> onAccuracyBandChanged;
  final ValueChanged<String> onSortChanged;
  final VoidCallback onDirectionToggle;

  const _AnalysisToolbar({
    required this.searchController,
    required this.status,
    required this.accuracyBand,
    required this.sortBy,
    required this.sortDescending,
    required this.onSearchChanged,
    required this.onStatusChanged,
    required this.onAccuracyBandChanged,
    required this.onSortChanged,
    required this.onDirectionToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 320,
            height: 44,
            child: TextField(
              controller: searchController,
              decoration: InputDecoration(
                hintText: 'Search branch',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFD9E8F5)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFD9E8F5)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: AppColors.primaryColor,
                    width: 1.4,
                  ),
                ),
              ),
              onChanged: onSearchChanged,
            ),
          ),
          const SizedBox(width: 12),
          _ToolbarGroup(
            label: 'View',
            children: [
              _ToolbarChip(
                label: 'All',
                icon: Icons.grid_view_rounded,
                selected: status == 'ALL',
                onTap: () => onStatusChanged('ALL'),
              ),
              _ToolbarChip(
                label: 'Attention',
                icon: Icons.warning_amber_rounded,
                selected: status == 'warning',
                danger: true,
                onTap: () => onStatusChanged('warning'),
              ),
              _ToolbarChip(
                label: 'Pending',
                icon: Icons.hourglass_bottom_rounded,
                selected: status == 'incomplete',
                onTap: () => onStatusChanged('incomplete'),
              ),
              _ToolbarChip(
                label: 'Completed',
                icon: Icons.check_circle_outline_rounded,
                selected: status == 'complete',
                onTap: () => onStatusChanged('complete'),
              ),
            ],
          ),
          const SizedBox(width: 12),
          _ToolbarGroup(
            label: 'Accuracy',
            children: [
              _ToolbarChip(
                label: 'All',
                icon: Icons.all_inclusive_rounded,
                selected: accuracyBand == 'ALL',
                onTap: () => onAccuracyBandChanged('ALL'),
              ),
              _ToolbarChip(
                label: '75%+',
                icon: Icons.trending_up_rounded,
                selected: accuracyBand == 'gte75',
                onTap: () => onAccuracyBandChanged('gte75'),
              ),
              _ToolbarChip(
                label: 'Below 75%',
                icon: Icons.trending_down_rounded,
                selected: accuracyBand == 'lt75',
                danger: true,
                onTap: () => onAccuracyBandChanged('lt75'),
              ),
            ],
          ),
          const Spacer(),
          _ToolbarGroup(
            label: 'Sort',
            children: [
              _ToolbarChip(
                label: 'Accuracy',
                icon: Icons.verified_rounded,
                selected: sortBy == 'accuracy',
                onTap: () => onSortChanged('accuracy'),
              ),
              _ToolbarChip(
                label: 'Completion',
                icon: Icons.task_alt_rounded,
                selected: sortBy == 'completion',
                onTap: () => onSortChanged('completion'),
              ),
              Tooltip(
                message: sortDescending
                    ? 'Showing highest values first'
                    : 'Showing lowest values first',
                child: InkWell(
                  onTap: onDirectionToggle,
                  borderRadius: BorderRadius.circular(13),
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: AppColors.secondaryColor,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          sortDescending
                              ? Icons.south_rounded
                              : Icons.north_rounded,
                          color: Colors.white,
                          size: 17,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          sortDescending ? 'High first' : 'Low first',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToolbarGroup extends StatelessWidget {
  final String label;
  final List<Widget> children;

  const _ToolbarGroup({required this.label, required this.children});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.subText,
            fontSize: 12,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: const Color(0xFFD9E8F5)),
          ),
          child: Row(children: children),
        ),
      ],
    );
  }
}

class _ToolbarChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool danger;
  final VoidCallback onTap;

  const _ToolbarChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final selectedColor = danger
        ? const Color(0xFFDC2626)
        : AppColors.primaryColor;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: selected
                ? selectedColor.withValues(alpha: .12)
                : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? selectedColor : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? selectedColor : AppColors.subText,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: selected ? selectedColor : AppColors.secondaryColor,
                  fontWeight: FontWeight.w900,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnalysisMetricCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _AnalysisMetricCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: .35)),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.subText,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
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
}

class _ComparisonSummary extends StatelessWidget {
  final List<_StockCheckComparisonRow> rows;
  final bool exporting;
  final VoidCallback onExport;

  const _ComparisonSummary({
    required this.rows,
    required this.exporting,
    required this.onExport,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.primaryColor.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.compare_arrows_rounded,
                  color: AppColors.primaryColor,
                  size: 21,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Project comparison by branch',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Only products checked in both projects are compared, using Difference only.',
                      style: TextStyle(
                        color: AppColors.subText,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: exporting ? null : onExport,
                icon: exporting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      )
                    : const Icon(Icons.download_rounded, size: 18),
                label: Text(exporting ? 'Preparing...' : 'Export comparison'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.secondaryColor,
                  side: const BorderSide(color: AppColors.secondaryColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'No difference changes were found between these projects.',
                style: TextStyle(
                  color: AppColors.subText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 8.0;
                final columns = constraints.maxWidth >= 1180
                    ? 4
                    : constraints.maxWidth >= 860
                    ? 3
                    : constraints.maxWidth >= 560
                    ? 2
                    : 1;
                final width =
                    (constraints.maxWidth - (spacing * (columns - 1))) /
                    columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final row in rows)
                      SizedBox(
                        width: width,
                        child: _ComparisonBranchChip(
                          row: row,
                          onTap: () => showDialog<void>(
                            context: context,
                            builder: (_) =>
                                _ProjectComparisonDialog(comparison: row),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}
/*
          ...rows.map(
            (row) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(
              StoreBranchIdentityRegistry.displayName(row.branch),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${row.firstAccuracy.toStringAsFixed(1)}% → ${row.lastAccuracy.toStringAsFixed(1)}%',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${row.delta >= 0 ? '+' : ''}${row.delta.toStringAsFixed(1)} pts',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: row.delta >= 0
                            ? const Color(0xFF16A34A)
                            : const Color(0xFFDC2626),
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open detailed comparison',
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => _ProjectComparisonDialog(comparison: row),
                    ),
                    icon: const Icon(
                      Icons.open_in_new_rounded,
                      color: AppColors.primaryColor,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Common ${row.commonItems} • Improved ${row.improved} • Worse ${row.worsened}',
                    style: const TextStyle(
                      color: AppColors.subText,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

*/

class _ComparisonBranchChip extends StatelessWidget {
  final _StockCheckComparisonRow row;
  final VoidCallback onTap;

  const _ComparisonBranchChip({required this.row, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final attention = row.worsened + row.directionChanged;
    final color = attention > 0
        ? const Color(0xFFF97316)
        : row.improved > 0
        ? const Color(0xFF16A34A)
        : AppColors.primaryColor;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: .35)),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: .06),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .11),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.storefront_rounded, color: color, size: 21),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    StoreBranchIdentityRegistry.displayName(row.branch),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${row.changedCount} changed  |  ${attention > 0 ? '$attention review' : '${row.improved} improved'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 3),
                  const Text(
                    'Open detailed comparison',
                    style: TextStyle(
                      color: AppColors.subText,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_rounded, color: color, size: 18),
          ],
        ),
      ),
    );
  }
}

class _ProjectComparisonDialog extends StatefulWidget {
  final _StockCheckComparisonRow comparison;

  const _ProjectComparisonDialog({required this.comparison});

  @override
  State<_ProjectComparisonDialog> createState() =>
      _ProjectComparisonDialogState();
}

class _ProjectComparisonDialogState extends State<_ProjectComparisonDialog> {
  final _searchController = TextEditingController();
  String _filter = 'all';
  String _search = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final comparison = widget.comparison;
    final needle = _search.trim().toLowerCase();
    final items = comparison.changedItems.where((item) {
      final filterMatches = switch (_filter) {
        'changed' => item.isChanged,
        'improved' => item.kind == _ComparisonItemKind.improved,
        'review' => item.requiresReview,
        _ => true,
      };
      final searchMatches =
          needle.isEmpty ||
          item.itemCode.toLowerCase().contains(needle) ||
          item.itemName.toLowerCase().contains(needle);
      return filterMatches && searchMatches;
    }).toList();

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1420, maxHeight: 860),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 18, 16, 18),
              decoration: BoxDecoration(
                color: const Color(0xFFF4F9FD),
                border: Border(
                  bottom: BorderSide(
                    color: AppColors.primaryColor.withValues(alpha: .24),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: AppColors.primaryColor,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.compare_arrows_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${StoreBranchIdentityRegistry.displayName(comparison.branch)} detailed comparison',
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Expanded(
                              child: _ProjectNamePill(
                                caption: 'BASELINE',
                                title: comparison.firstTitle,
                                color: AppColors.secondaryColor,
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8),
                              child: Icon(
                                Icons.arrow_forward_rounded,
                                size: 17,
                                color: AppColors.subText,
                              ),
                            ),
                            Expanded(
                              child: _ProjectNamePill(
                                caption: 'LATEST',
                                title: comparison.lastTitle,
                                color: AppColors.primaryColor,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: _ComparisonMetric(
                      'Changed items',
                      comparison.changedCount,
                      Icons.sync_alt_rounded,
                      AppColors.primaryColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ComparisonMetric(
                      'Improved',
                      comparison.improved,
                      Icons.check_circle_rounded,
                      const Color(0xFF16A34A),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ComparisonMetric(
                      'Difference increased',
                      comparison.worsened,
                      Icons.warning_amber_rounded,
                      const Color(0xFFDC2626),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ComparisonMetric(
                      'Direction reversed',
                      comparison.directionChanged,
                      Icons.swap_horiz_rounded,
                      const Color(0xFFF97316),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 20),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (value) => setState(() => _search = value),
                      decoration: InputDecoration(
                        hintText: 'Search item code or item name',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _ComparisonFilterChip('All items', _filter == 'all', () {
                    setState(() => _filter = 'all');
                  }),
                  _ComparisonFilterChip('Changed', _filter == 'changed', () {
                    setState(() => _filter = 'changed');
                  }),
                  _ComparisonFilterChip('Resolved', _filter == 'improved', () {
                    setState(() => _filter = 'improved');
                  }),
                  _ComparisonFilterChip(
                    'Needs review',
                    _filter == 'review',
                    () {
                      setState(() => _filter = 'review');
                    },
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${items.length} item(s)',
                    style: const TextStyle(
                      color: AppColors.subText,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      _ComparisonTableHeader(
                        firstProjectTitle: comparison.firstTitle,
                        lastProjectTitle: comparison.lastTitle,
                      ),
                      Expanded(
                        child: items.isEmpty
                            ? const Center(
                                child: Text(
                                  'No items match the current filter.',
                                  style: TextStyle(
                                    color: AppColors.subText,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              )
                            : ListView.separated(
                                itemCount: items.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, index) =>
                                    _ProjectComparisonItemRow(
                                      item: items[index],
                                      firstProjectTitle: comparison.firstTitle,
                                      lastProjectTitle: comparison.lastTitle,
                                    ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ComparisonMetric extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  final Color color;

  const _ComparisonMetric(this.label, this.value, this.icon, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 72),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: .22)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value.toString(),
                  style: TextStyle(
                    color: color,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.subText,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectNamePill extends StatelessWidget {
  final String caption;
  final String title;
  final Color color;

  const _ProjectNamePill({
    required this.caption,
    required this.title,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            caption,
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.subText,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}

class _ComparisonTableHeader extends StatelessWidget {
  final String firstProjectTitle;
  final String lastProjectTitle;

  const _ComparisonTableHeader({
    required this.firstProjectTitle,
    required this.lastProjectTitle,
  });

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: Color(0xFF334155),
      fontSize: 11,
      fontWeight: FontWeight.w900,
    );
    return Container(
      color: const Color(0xFFEFF6FF),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          const SizedBox(width: 44),
          const Expanded(flex: 4, child: Text('PRODUCT', style: style)),
          SizedBox(
            width: 162,
            child: Text(
              firstProjectTitle.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 162,
            child: Text(
              lastProjectTitle.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: 12),
          const SizedBox(width: 250, child: Text('ASSESSMENT', style: style)),
        ],
      ),
    );
  }
}

class _ComparisonFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ComparisonFilterChip(this.label, this.selected, this.onTap);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: AppColors.primaryColor.withValues(alpha: .14),
        labelStyle: TextStyle(
          color: selected ? AppColors.primaryColor : AppColors.subText,
          fontWeight: FontWeight.w800,
        ),
        side: BorderSide(
          color: selected ? AppColors.primaryColor : AppColors.border,
        ),
      ),
    );
  }
}

class _ProjectComparisonItemRow extends StatelessWidget {
  final _StockCheckItemComparison item;
  final String firstProjectTitle;
  final String lastProjectTitle;

  const _ProjectComparisonItemRow({
    required this.item,
    required this.firstProjectTitle,
    required this.lastProjectTitle,
  });

  @override
  Widget build(BuildContext context) {
    final style = item.style;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: style.color.withValues(alpha: .025),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: style.color.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(style.icon, color: style.color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.itemName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 3),
                Text(
                  item.itemCode,
                  style: const TextStyle(
                    color: AppColors.subText,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          _ProjectQtyColumn(label: firstProjectTitle, row: item.first),
          const SizedBox(width: 8),
          _ProjectQtyColumn(label: lastProjectTitle, row: item.last),
          const SizedBox(width: 12),
          SizedBox(
            width: 250,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  style.label,
                  style: TextStyle(
                    color: style.color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  style.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.subText,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectQtyColumn extends StatelessWidget {
  final String label;
  final StockCheckTask? row;

  const _ProjectQtyColumn({required this.label, required this.row});

  @override
  Widget build(BuildContext context) {
    final hasValues = row?.systemQty != null && row?.actualQty != null;
    final difference = row?.variance;
    return SizedBox(
      width: 162,
      child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.subText,
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              row == null
                  ? 'Not included'
                  : !hasValues
                  ? 'Not checked'
                  : 'System ${_comparisonNumber(row!.systemQty)} | Actual ${_comparisonNumber(row!.actualQty)}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
            ),
            if (hasValues) ...[
              const SizedBox(height: 3),
              Text(
                'Difference ${_comparisonNumber(difference)}',
                style: TextStyle(
                  color: (difference ?? 0).abs() <= _stockCheckAccuracyTolerance
                      ? const Color(0xFF16A34A)
                      : const Color(0xFFDC2626),
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _comparisonNumber(num? value) {
  if (value == null) return '-';
  final number = value.toDouble();
  return number == number.roundToDouble()
      ? number.toInt().toString()
      : number.toStringAsFixed(2);
}

class _BranchAccuracyCard extends StatelessWidget {
  final int rank;
  final _StockCheckBranchAnalysis row;
  final _BranchEmailContact? contact;

  const _BranchAccuracyCard({
    required this.rank,
    required this.row,
    required this.contact,
  });

  @override
  Widget build(BuildContext context) {
    final accuracyColor = row.accuracyRate >= 95
        ? const Color(0xFF16A34A)
        : row.accuracyRate >= 80
        ? AppColors.primaryColor
        : row.accuracyRate >= 60
        ? const Color(0xFFF97316)
        : const Color(0xFFDC2626);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: row.hasDeadlineRisk ? const Color(0xFFFFF1F2) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: row.hasDeadlineRisk
              ? const Color(0xFFFCA5A5)
              : const Color(0xFFD9E8F5),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accuracyColor.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Text(
              '#$rank',
              style: TextStyle(
                color: accuracyColor,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  StoreBranchIdentityRegistry.displayName(row.branch),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${row.submitted} submitted / ${row.pending} pending • ${row.nonZeroCounted} non-zero • ${row.toleranceCorrect} within tolerance',
                  style: const TextStyle(
                    color: AppColors.subText,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: _AnalysisBar(
              label: 'Accuracy',
              value: row.accuracyRate / 100,
              text:
                  '${row.accuracyRate.toStringAsFixed(1)}% (${row.correct}/${row.counted})',
              color: accuracyColor,
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            flex: 2,
            child: _AnalysisBar(
              label: 'Completion',
              value: row.completionRate / 100,
              text: '${row.completionRate.toStringAsFixed(1)}%',
              color: row.hasDeadlineRisk
                  ? const Color(0xFFDC2626)
                  : AppColors.primaryColor,
            ),
          ),
          const SizedBox(width: 18),
          SizedBox(
            width: 178,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${row.different} different',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Text(
                  row.hasDeadlineRisk
                      ? 'Needs action within 2 days'
                      : 'On track',
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    color: row.hasDeadlineRisk
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF16A34A),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if ((contact?.email ?? '').trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _EmailReminderButton(
                    branch: row.branch,
                    contact: contact!,
                    timeRemaining: _stockCheckTimeRemaining(
                      row.rows.map((task) => task.expiresAt),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmailReminderButton extends StatelessWidget {
  final String branch;
  final _BranchEmailContact contact;
  final String timeRemaining;

  const _EmailReminderButton({
    required this.branch,
    required this.contact,
    required this.timeRemaining,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Open Outlook reminder email',
      child: InkWell(
        onTap: () => _openReminderEmail(context),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: AppColors.primaryColor.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: AppColors.primaryColor.withValues(alpha: .28),
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.mark_email_unread_rounded,
                size: 15,
                color: AppColors.primaryColor,
              ),
              SizedBox(width: 5),
              Text(
                'Email reminder',
                style: TextStyle(
                  color: AppColors.primaryColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openReminderEmail(BuildContext context) async {
    final cc = <String>[
      'Inventory@alain-pharmacy.com',
      'ahmad.alkouz@alain-pharmacy.com',
      if (contact.zoneManagerEmail.trim().isNotEmpty)
        contact.zoneManagerEmail.trim(),
    ];
    final body =
        'Dear $branch Team,\n\n'
        'This is a reminder to complete your pending Stock Check.\n'
        '$timeRemaining\n\n'
        'Please enter System Qty and Actual Qty, then submit the completed items.\n\n'
        'Thank you.';
    final subject = Uri.encodeComponent('Stock Check Reminder - $branch');

    final bodyEncoded = Uri.encodeComponent(body);

    final ccEncoded = Uri.encodeComponent(cc.join(';'));

    final mailto =
        'mailto:${contact.email}'
        '?subject=$subject'
        '&body=$bodyEncoded'
        '&cc=$ccEncoded';

    final opened = await launchUrl(
      Uri.parse(mailto),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open email app for ${contact.email}'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }
}

enum _BulkReminderType { notStarted, notFinished }

String _stockCheckTimeRemaining(Iterable<DateTime?> deadlines) {
  final now = DateTime.now();
  final values = deadlines.whereType<DateTime>().map(
    (value) => value.toLocal(),
  );
  final upcoming = values.where((value) => value.isAfter(now)).toList()..sort();
  if (upcoming.isEmpty) {
    return 'The deadline has passed.';
  }

  final remaining = upcoming.first.difference(now);
  final hours = (remaining.inMinutes / 60).ceil().clamp(1, 999999);
  if (hours >= 24) {
    final days = (hours / 24).ceil();
    return 'Time remaining: $days ${days == 1 ? 'day' : 'days'}.';
  }
  return 'Time remaining: $hours ${hours == 1 ? 'hour' : 'hours'}.';
}

class _BulkReminderButton extends StatelessWidget {
  final String label;
  final int count;
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;

  const _BulkReminderButton({
    required this.label,
    required this.count,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18, color: onPressed == null ? null : color),
      label: Text(
        '$label ($count)',
        style: TextStyle(
          fontWeight: FontWeight.w900,
          color: onPressed == null ? null : color,
        ),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: const Color(0xFF94A3B8),
        side: BorderSide(
          color: onPressed == null
              ? const Color(0xFFE2E8F0)
              : color.withValues(alpha: .55),
        ),
        backgroundColor: onPressed == null
            ? const Color(0xFFF8FAFC)
            : color.withValues(alpha: .07),
      ),
    );
  }
}

class _AnalysisBar extends StatelessWidget {
  final String label;
  final double value;
  final String text;
  final Color color;

  const _AnalysisBar({
    required this.label,
    required this.value,
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                color: AppColors.subText,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            const Spacer(),
            Text(text, style: const TextStyle(fontWeight: FontWeight.w900)),
          ],
        ),
        const SizedBox(height: 7),
        LinearProgressIndicator(
          value: value.clamp(0, 1),
          minHeight: 8,
          borderRadius: BorderRadius.circular(999),
          backgroundColor: const Color(0xFFE2E8F0),
          color: color,
        ),
      ],
    );
  }
}

class _StockCheckResultTableState extends State<_StockCheckResultTable> {
  final _searchController = TextEditingController();
  final _gridController = DataGridController();
  String _search = '';
  final _branchFilters = <String>{};
  String _statusFilter = 'ALL';
  String _sortColumn = 'branch';
  bool _sortAscending = true;
  List<String> _branches = const [];
  List<StockCheckTask> _filteredRows = const [];
  bool _showBarcodeSticker = false;
  int? _lastNotifiedRowsHash;
  int? _rowIndexCacheKey;
  List<String> _cachedBranches = const [];
  bool _cachedShowBarcodeSticker = false;

  @override
  void initState() {
    super.initState();
    _rebuildIndexes();
  }

  @override
  void didUpdateWidget(covariant _StockCheckResultTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_batchId(oldWidget.rows) != _batchId(widget.rows)) {
      _searchController.clear();
      _search = '';
      _branchFilters.clear();
      _statusFilter = 'ALL';
      _sortColumn = 'branch';
      _sortAscending = true;
      _lastNotifiedRowsHash = null;
    }
    _rebuildIndexes();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _gridController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelTitle(
            icon: Icons.table_chart_rounded,
            title: widget.rows.isEmpty
                ? 'Stock Check Details'
                : widget.rows.first.title,
          ),
          if (widget.rows.isNotEmpty) ...[
            const SizedBox(height: 8),
            _ResultDeadlineStrip(
              expiresAt: widget.rows.first.expiresAt,
              completed: widget.rows.every((row) => row.isSubmitted),
            ),
          ],
          const SizedBox(height: 12),
          if (widget.rows.isNotEmpty) ...[
            Row(
              children: [
                SizedBox(
                  width: 300.w,
                  child: _SearchableBranchFilter(
                    selectedBranches: _branchFilters,
                    branches: _branches,
                    onChanged: (value) {
                      setState(() {
                        _branchFilters
                          ..clear()
                          ..addAll(value);
                        _rebuildIndexes();
                      });
                    },
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 180,
                  child: InventoryDropdownFormField<String>(
                    initialValue: _statusFilter,
                    decoration: _filterDecoration('Status'),
                    items: const [
                      DropdownMenuItem(value: 'ALL', child: Text('All status')),
                      DropdownMenuItem(
                        value: 'pending',
                        child: Text('Pending'),
                      ),
                      DropdownMenuItem(
                        value: 'submitted',
                        child: Text('Submitted'),
                      ),
                    ],
                    onChanged: (value) {
                      setState(() {
                        _statusFilter = value ?? 'ALL';
                        _rebuildIndexes();
                      });
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    decoration: _filterDecoration(
                      'Search branch, item code, or item name',
                      icon: Icons.search_rounded,
                    ),
                    onChanged: (value) {
                      setState(() {
                        _search = value;
                        _rebuildIndexes();
                      });
                    },
                  ),
                ),
                const SizedBox(width: 12),
                if (_filteredRows.isNotEmpty) ...[
                  _TablePanButton(
                    icon: Icons.keyboard_arrow_left_rounded,
                    tooltip: 'Scroll table left',
                    onPressed: () => _scrollTableHorizontally(-420),
                  ),
                  const SizedBox(width: 6),
                  _TablePanButton(
                    icon: Icons.keyboard_arrow_right_rounded,
                    tooltip: 'Scroll table right',
                    onPressed: () => _scrollTableHorizontally(420),
                  ),
                  const SizedBox(width: 12),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Text(
                    '${_filteredRows.length} row(s)',
                    style: const TextStyle(
                      color: Color(0xFF2563EB),
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: widget.rows.isEmpty
                ? const Center(
                    child: Text(
                      'Select a stock check card to view its table.',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  )
                : _FastStockCheckResultsTable(
                    controller: _gridController,
                    rows: _filteredRows,
                    showBarcodeSticker: _showBarcodeSticker,
                    onVisibleRowsChanged: widget.onFilteredRowsChanged,
                    onRowTap: _openNoteDialog,
                  ),
          ),
        ],
      ),
    );
  }

  static String _batchId(List<StockCheckTask> rows) {
    return rows.isEmpty ? '' : rows.first.batchId;
  }

  void _scrollTableHorizontally(double delta) {
    final next = math.max(0.0, _gridController.horizontalOffset + delta);
    _gridController.scrollToHorizontalOffset(next, canAnimate: true);
  }

  void _rebuildIndexes() {
    final rowIndexKey = _rowsIndexKey(widget.rows);
    if (_rowIndexCacheKey != rowIndexKey) {
      _rowIndexCacheKey = rowIndexKey;
      _cachedBranches =
          widget.rows
              .map((row) => row.branchName.trim())
              .where((branch) => branch.isNotEmpty)
              .toSet()
              .toList()
            ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      _cachedShowBarcodeSticker = widget.rows.any(
        (row) => row.includeBarcodeStickerCheck,
      );
    }
    final branches = _cachedBranches;

    _branchFilters.removeWhere((branch) => !branches.contains(branch));

    final needle = _search.trim().toLowerCase();
    final filtered =
        widget.rows.where((row) {
          final branchOk =
              _branchFilters.isEmpty ||
              _branchFilters.contains(row.branchName.trim());
          final statusOk =
              _statusFilter == 'ALL' ||
              (_statusFilter == 'submitted' && row.isSubmitted) ||
              (_statusFilter == 'pending' && row.isPending);
          final searchOk =
              needle.isEmpty ||
              StoreBranchIdentityRegistry.displayName(
                row.branchName,
              ).toLowerCase().contains(needle) ||
              row.itemCode.toLowerCase().contains(needle) ||
              row.itemName.toLowerCase().contains(needle);
          return branchOk && statusOk && searchOk;
        }).toList()..sort((a, b) {
          final primary = _compareColumn(a, b, _sortColumn);
          if (primary != 0) return _sortAscending ? primary : -primary;
          final branch = _compareColumn(a, b, 'branch');
          if (branch != 0) return branch;
          final name = _compareColumn(a, b, 'itemName');
          if (name != 0) return name;
          return _compareColumn(a, b, 'itemCode');
        });

    _branches = branches;
    _filteredRows = filtered;
    _showBarcodeSticker = _cachedShowBarcodeSticker;
    final rowsHash = Object.hashAll(_filteredRows.map((row) => row.id));
    if (_lastNotifiedRowsHash != rowsHash) {
      _lastNotifiedRowsHash = rowsHash;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFilteredRowsChanged?.call(_filteredRows);
      });
    }
  }

  int _rowsIndexKey(List<StockCheckTask> rows) {
    if (rows.isEmpty) return 0;
    return Object.hash(
      rows.length,
      rows.first.id,
      rows.last.id,
      rows.first.batchId,
    );
  }

  static InputDecoration _filterDecoration(String label, {IconData? icon}) {
    return InputDecoration(
      labelText: label,
      prefixIcon: icon == null ? null : Icon(icon),
      filled: true,
      fillColor: AppColors.backgroundWidget,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primaryColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primaryColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primaryColor),
      ),
    );
  }

  static String _yesNo(bool? value) {
    if (value == null) return '';
    return value ? 'Yes' : 'No';
  }

  int _compareColumn(StockCheckTask a, StockCheckTask b, String column) {
    if (column == 'system' || column == 'actual' || column == 'diff') {
      num? number(StockCheckTask row) => switch (column) {
        'system' => row.systemQty,
        'actual' => row.actualQty,
        _ => row.variance,
      };
      final av = number(a);
      final bv = number(b);
      if (av == null && bv == null) return 0;
      if (av == null) return -1;
      if (bv == null) return 1;
      return av.compareTo(bv);
    }
    return _columnValue(
      a,
      column,
    ).toLowerCase().compareTo(_columnValue(b, column).toLowerCase());
  }

  String _columnValue(StockCheckTask row, String column) {
    return switch (column) {
      'branch' => row.branchName,
      'itemCode' => row.itemCode,
      'itemName' => row.itemName,
      'system' => row.systemQty?.toString() ?? '',
      'actual' => row.actualQty?.toString() ?? '',
      'diff' => row.variance?.toString() ?? '',
      'barcode' =>
        row.includeBarcodeStickerCheck
            ? _yesNo(row.barcodeStickerIsCorrect)
            : '',
      'submittedByName' => row.submittedByName,
      'submittedByEmployeeId' => row.submittedByEmployeeId,
      'note' => row.note,
      'status' => row.isSubmitted ? 'Submitted' : 'Pending',
      _ => '',
    };
  }

  Future<void> _openNoteDialog(StockCheckTask row) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _StockCheckNoteDialog(row: row),
    );
    if (note == null || !mounted) return;
    try {
      await Supabase.instance.client
          .from('stock_check_tasks')
          .update({
            'note': note,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', row.id);
      final updated = row.copyWith(note: note);
      widget.onRowUpdated?.call(updated);
      setState(() {
        final index = _filteredRows.indexWhere((item) => item.id == row.id);
        if (index >= 0) _filteredRows[index] = updated;
        _rebuildIndexes();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save note: $e'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }
}

class _StockCheckItem {
  final String itemCode;
  final String itemName;

  const _StockCheckItem({required this.itemCode, required this.itemName});
}

class _SearchableBranchFilter extends StatelessWidget {
  final Set<String> selectedBranches;
  final List<String> branches;
  final ValueChanged<Set<String>> onChanged;

  const _SearchableBranchFilter({
    required this.selectedBranches,
    required this.branches,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final label = selectedBranches.isEmpty
        ? 'All Branches'
        : selectedBranches.length == 1
        ? selectedBranches.first
        : '${selectedBranches.length} branches selected';
    return InkWell(
      onTap: () async {
        final selected = await showDialog<Set<String>>(
          context: context,
          builder: (_) => _BranchFilterSearchDialog(
            branches: branches,
            selected: selectedBranches,
          ),
        );
        if (selected != null) onChanged(selected);
      },
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: _StockCheckResultTableState._filterDecoration('Branch'),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const Icon(Icons.search_rounded, color: AppColors.subText),
          ],
        ),
      ),
    );
  }
}

class _BranchFilterSearchDialog extends StatefulWidget {
  final List<String> branches;
  final Set<String> selected;

  const _BranchFilterSearchDialog({
    required this.branches,
    required this.selected,
  });

  @override
  State<_BranchFilterSearchDialog> createState() =>
      _BranchFilterSearchDialogState();
}

class _BranchFilterSearchDialogState extends State<_BranchFilterSearchDialog> {
  final _controller = TextEditingController();
  late final Set<String> _selected;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.from(widget.selected);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needle = _search.trim().toLowerCase();
    final options = widget.branches
        .where(
          (branch) =>
              needle.isEmpty ||
              StoreBranchIdentityRegistry.displayName(
                branch,
              ).toLowerCase().contains(needle),
        )
        .toList();
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 420,
        height: 520,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.store_rounded,
                    color: AppColors.primaryColor,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Select branches',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _controller,
                decoration: _StockCheckResultTableState._filterDecoration(
                  'Search branch',
                  icon: Icons.search_rounded,
                ),
                onChanged: (value) => setState(() => _search = value),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      _selected
                        ..clear()
                        ..addAll(widget.branches);
                    }),
                    child: const Text(
                      'Select all',
                      style: TextStyle(
                        color: AppColors.secondaryColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _selected.clear()),
                    child: const Text(
                      'Clear',
                      style: TextStyle(
                        color: AppColors.secondaryColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _selected.isEmpty
                        ? 'All branches'
                        : '${_selected.length} selected',
                    style: const TextStyle(
                      color: AppColors.subText,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: ListView.separated(
                  itemCount: options.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: AppColors.border),
                  itemBuilder: (context, index) {
                    final branch = options[index];
                    final selected = _selected.contains(branch);
                    return ListTile(
                      dense: true,
                      selected: selected,
                      selectedTileColor: AppColors.primaryColor.withValues(
                        alpha: .08,
                      ),
                      leading: Icon(
                        selected
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded,
                        color: selected
                            ? AppColors.primaryColor
                            : AppColors.subText,
                      ),
                      title: Text(
                        StoreBranchIdentityRegistry.displayName(branch),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      onTap: () => setState(() {
                        if (selected) {
                          _selected.remove(branch);
                        } else {
                          _selected.add(branch);
                        }
                      }),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        color: AppColors.secondaryColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, _selected),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryColor,
                    ),
                    child: const Text('Apply'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StockCheckNoteDialog extends StatefulWidget {
  final StockCheckTask row;

  const _StockCheckNoteDialog({required this.row});

  @override
  State<_StockCheckNoteDialog> createState() => _StockCheckNoteDialogState();
}

class _StockCheckNoteDialogState extends State<_StockCheckNoteDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.row.note);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.backgroundWidget,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.edit_note_rounded,
              color: AppColors.primaryColor,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Stock check note',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.row.itemName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              '${StoreBranchIdentityRegistry.displayName(widget.row.branchName)} - ${widget.row.itemCode}',
              style: const TextStyle(
                color: AppColors.subText,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              minLines: 4,
              maxLines: 7,
              decoration: _StockCheckResultTableState._filterDecoration(
                'Write note for this branch item',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(
            'Cancel',
            style: TextStyle(
              color: AppColors.secondaryColor,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          icon: const Icon(Icons.cloud_done_rounded),
          label: const Text('Save note'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primaryColor,
          ),
        ),
      ],
    );
  }
}

class _StockCheckProductsImport {
  final List<_StockCheckItem> products;
  final List<_StockCheckDraftRow> rows;

  const _StockCheckProductsImport({required this.products, required this.rows});
}

_StockCheckProductsImport _readStockCheckProductsImport(
  Uint8List bytes,
  String extension,
) {
  final table = extension == 'csv'
      ? _readStockCheckProductsCsv(bytes)
      : _readStockCheckProductsXlsx(bytes);
  return _stockCheckProductsFromTable(table);
}

List<List<dynamic>> _readStockCheckProductsCsv(Uint8List bytes) {
  String text;
  try {
    text = utf8.decode(bytes);
  } catch (_) {
    text = latin1.decode(bytes);
  }
  return const CsvToListConverter().convert(text);
}

List<List<dynamic>> _readStockCheckProductsXlsx(Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  String fileText(String name) {
    final file = archive.findFile(name);
    if (file == null) return '';
    return utf8.decode(file.content);
  }

  final sharedStrings = <String>[];
  final sharedXml = fileText('xl/sharedStrings.xml');
  if (sharedXml.isNotEmpty) {
    final doc = XmlDocument.parse(sharedXml);
    for (final si in doc.findAllElements('si')) {
      sharedStrings.add(si.findAllElements('t').map((e) => e.innerText).join());
    }
  }

  var sheetPath = 'xl/worksheets/sheet1.xml';
  final workbookXml = fileText('xl/workbook.xml');
  final relsXml = fileText('xl/_rels/workbook.xml.rels');
  if (workbookXml.isNotEmpty && relsXml.isNotEmpty) {
    final workbook = XmlDocument.parse(workbookXml);
    final firstSheet = workbook.findAllElements('sheet').firstOrNull;
    final relId = firstSheet?.getAttribute('r:id');
    if (relId != null) {
      final rels = XmlDocument.parse(relsXml);
      final rel = rels
          .findAllElements('Relationship')
          .where((e) => e.getAttribute('Id') == relId)
          .firstOrNull;
      final target = rel?.getAttribute('Target');
      if (target != null && target.trim().isNotEmpty) {
        sheetPath = target.startsWith('worksheets/')
            ? 'xl/$target'
            : target.startsWith('/xl/')
            ? target.substring(1)
            : 'xl/$target';
      }
    }
  }

  final sheetXml = fileText(sheetPath);
  if (sheetXml.isEmpty) {
    throw Exception('Could not read the first worksheet from the XLSX file.');
  }
  final doc = XmlDocument.parse(sheetXml);
  final table = <List<dynamic>>[];
  for (final rowNode in doc.findAllElements('row')) {
    final cells = <int, String>{};
    var maxIndex = -1;
    for (final cell in rowNode.findElements('c')) {
      final index = _xlsxColumnIndex(cell.getAttribute('r') ?? '');
      if (index < 0) continue;
      maxIndex = index > maxIndex ? index : maxIndex;
      final type = cell.getAttribute('t');
      final valueNode = cell.findElements('v').firstOrNull;
      final inlineText = cell
          .findAllElements('t')
          .map((e) => e.innerText)
          .join();
      var value = valueNode?.innerText ?? inlineText;
      if (type == 's') {
        final sharedIndex = int.tryParse(value) ?? -1;
        value = sharedIndex >= 0 && sharedIndex < sharedStrings.length
            ? sharedStrings[sharedIndex]
            : '';
      }
      cells[index] = value;
    }
    if (maxIndex >= 0) {
      table.add(List.generate(maxIndex + 1, (index) => cells[index] ?? ''));
    }
  }
  return table;
}

int _xlsxColumnIndex(String cellRef) {
  final letters = RegExp(
    r'^[A-Z]+',
    caseSensitive: false,
  ).stringMatch(cellRef)?.toUpperCase();
  if (letters == null || letters.isEmpty) return -1;
  var value = 0;
  for (final unit in letters.codeUnits) {
    value = value * 26 + (unit - 64);
  }
  return value - 1;
}

_StockCheckProductsImport _stockCheckProductsFromTable(
  List<List<dynamic>> table,
) {
  if (table.isEmpty) {
    return const _StockCheckProductsImport(products: [], rows: []);
  }
  final headers = table.first
      .map((e) => _StockCheckPageState._headerKey(e.toString()))
      .toList();

  int findColumn(List<String> names) {
    for (final name in names.map(_StockCheckPageState._headerKey)) {
      final index = headers.indexOf(name);
      if (index >= 0) return index;
    }
    return -1;
  }

  final branchIndex = findColumn(['branch', 'branch_name', 'branch name']);
  final codeIndex = findColumn(['item_code', 'item code', 'itemcode']);
  final nameIndex = findColumn(['item_name', 'item name', 'itemname']);
  if (codeIndex < 0 || nameIndex < 0) {
    throw Exception(
      'Import file must include item_code and item_name. branch is optional.',
    );
  }

  final rows = <_StockCheckDraftRow>[];
  final products = <_StockCheckItem>[];
  for (final raw in table.skip(1)) {
    String cell(int index) =>
        index >= 0 && index < raw.length ? raw[index].toString().trim() : '';
    final branch = cell(branchIndex);
    final code = cell(codeIndex);
    final name = cell(nameIndex);
    if (code.isEmpty || name.isEmpty) continue;
    if (branchIndex >= 0 && branch.isNotEmpty) {
      rows.add(
        _StockCheckDraftRow(branchName: branch, itemCode: code, itemName: name),
      );
    } else {
      products.add(_StockCheckItem(itemCode: code, itemName: name));
    }
  }
  return _StockCheckProductsImport(products: products, rows: rows);
}

class _FastStockCheckResultsTable extends StatefulWidget {
  final DataGridController controller;
  final List<StockCheckTask> rows;
  final bool showBarcodeSticker;
  final ValueChanged<List<StockCheckTask>>? onVisibleRowsChanged;
  final ValueChanged<StockCheckTask> onRowTap;

  const _FastStockCheckResultsTable({
    required this.controller,
    required this.rows,
    required this.showBarcodeSticker,
    required this.onVisibleRowsChanged,
    required this.onRowTap,
  });

  @override
  State<_FastStockCheckResultsTable> createState() =>
      _FastStockCheckResultsTableState();
}

class _FastStockCheckResultsTableState
    extends State<_FastStockCheckResultsTable> {
  static const _baseOrder = <String>[
    'branch',
    'itemCode',
    'itemName',
    'system',
    'actual',
    'diff',
    'itemStatus',
    'barcode',
    'submittedByName',
    'submittedByEmployeeId',
    'note',
    'status',
  ];
  static const _titles = <String, String>{
    'branch': 'Branch',
    'itemCode': 'Item Code',
    'itemName': 'Item Name',
    'system': 'System Qty',
    'actual': 'Actual Qty',
    'diff': 'Difference',
    'itemStatus': 'Item Status',
    'barcode': 'Barcode Sticker is Correct',
    'submittedByName': 'Submitted By',
    'submittedByEmployeeId': 'Employee ID',
    'note': 'Note',
    'status': 'Status',
  };
  final _widths = <String, double>{
    'branch': 180,
    'itemCode': 145,
    'itemName': 470,
    'system': 120,
    'actual': 120,
    'diff': 105,
    'itemStatus': 180,
    'barcode': 225,
    'submittedByName': 190,
    'submittedByEmployeeId': 150,
    'note': 240,
    'status': 145,
  };
  late List<String> _columnOrder;
  late _StockCheckResultsGridSource _source;

  @override
  void initState() {
    super.initState();
    _columnOrder = _visibleBaseOrder();
    _source = _StockCheckResultsGridSource(
      rows: widget.rows,
      columns: _columnOrder,
      onNotePressed: widget.onRowTap,
    );
  }

  @override
  void didUpdateWidget(covariant _FastStockCheckResultsTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showBarcodeSticker != widget.showBarcodeSticker) {
      if (widget.showBarcodeSticker && !_columnOrder.contains('barcode')) {
        final submittedIndex = _columnOrder.indexOf('submittedByName');
        _columnOrder.insert(
          submittedIndex < 0 ? _columnOrder.length : submittedIndex,
          'barcode',
        );
      } else if (!widget.showBarcodeSticker) {
        _columnOrder.remove('barcode');
      }
    }
    final oldShowItemStatus = oldWidget.rows.any(
      (row) => row.includeItemStatus,
    );
    final showItemStatus = widget.rows.any((row) => row.includeItemStatus);
    if (oldShowItemStatus != showItemStatus) {
      if (showItemStatus && !_columnOrder.contains('itemStatus')) {
        final barcodeIndex = _columnOrder.indexOf('barcode');
        final submittedIndex = _columnOrder.indexOf('submittedByName');
        final insertAt = barcodeIndex >= 0
            ? barcodeIndex
            : submittedIndex >= 0
            ? submittedIndex
            : _columnOrder.length;
        _columnOrder.insert(insertAt, 'itemStatus');
      } else if (!showItemStatus) {
        _columnOrder.remove('itemStatus');
      }
    }
    _source.update(rows: widget.rows, columns: _columnOrder);
  }

  List<String> _visibleBaseOrder() => _baseOrder
      .where(
        (column) =>
            (column != 'barcode' || widget.showBarcodeSticker) &&
            (column != 'itemStatus' ||
                widget.rows.any((row) => row.includeItemStatus)),
      )
      .toList();

  void _notifyVisibleRows() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onVisibleRowsChanged?.call(_source.visibleTasks);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SfDataGridTheme(
        data: SfDataGridThemeData(
          headerColor: AppColors.backgroundWidget,
          gridLineColor: AppColors.border.withValues(alpha: .9),
          filterIconColor: AppColors.secondaryColor,
          sortIconColor: AppColors.primaryColor,
          selectionColor: AppColors.primaryColor.withValues(alpha: .08),
        ),
        child: SfDataGrid(
          controller: widget.controller,
          source: _source,
          allowFiltering: true,
          allowSorting: true,
          allowMultiColumnSorting: true,
          allowTriStateSorting: true,
          allowColumnsResizing: true,
          columnResizeMode: ColumnResizeMode.onResize,
          allowColumnsDragging: true,
          isScrollbarAlwaysShown: true,
          gridLinesVisibility: GridLinesVisibility.both,
          headerGridLinesVisibility: GridLinesVisibility.both,
          columnWidthMode: ColumnWidthMode.none,
          frozenColumnsCount: 1,
          rowHeight: 58,
          headerRowHeight: 62,
          onFilterChanged: (_) => _notifyVisibleRows(),
          onColumnResizeUpdate: (details) {
            setState(() {
              _widths[details.column.columnName] = details.width;
            });
            return true;
          },
          onColumnDragging: (details) {
            if (details.action != DataGridColumnDragAction.dropping ||
                details.to == null ||
                details.from == details.to) {
              return true;
            }
            setState(() {
              final column = _columnOrder.removeAt(details.from);
              _columnOrder.insert(details.to!, column);
              _source.update(rows: widget.rows, columns: _columnOrder);
            });
            return true;
          },
          columnDragFeedbackBuilder: (context, column) => Material(
            color: Colors.transparent,
            child: Container(
              width: _widths[column.columnName] ?? 160,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.primaryColor),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.drag_indicator_rounded,
                    color: AppColors.primaryColor,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _titles[column.columnName] ?? column.columnName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                ],
              ),
            ),
          ),
          columns: _columnOrder.map(_gridColumn).toList(),
        ),
      ),
    );
  }

  GridColumn _gridColumn(String name) {
    return GridColumn(
      columnName: name,
      width: _widths[name] ?? 150,
      minimumWidth: name == 'itemName' ? 240 : 90,
      label: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Tooltip(
          message:
              '${_titles[name] ?? name} - drag to move, drag edge to resize',
          child: Text(
            _titles[name] ?? name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.headerText,
              fontSize: 13,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ),
    );
  }
}

class _StockCheckResultsGridSource extends DataGridSource {
  List<String> _columns;
  List<DataGridRow> _rows = const [];
  final _tasksByRow = <DataGridRow, StockCheckTask>{};
  final ValueChanged<StockCheckTask> onNotePressed;

  _StockCheckResultsGridSource({
    required List<StockCheckTask> rows,
    required List<String> columns,
    required this.onNotePressed,
  }) : _columns = List<String>.from(columns) {
    update(rows: rows, columns: columns, notify: false);
  }

  void update({
    required List<StockCheckTask> rows,
    required List<String> columns,
    bool notify = true,
  }) {
    _columns = List<String>.from(columns);
    _tasksByRow.clear();
    _rows = rows.map((task) {
      final row = DataGridRow(
        cells: _columns
            .map(
              (column) => DataGridCell<dynamic>(
                columnName: column,
                value: _value(task, column),
              ),
            )
            .toList(),
      );
      _tasksByRow[row] = task;
      return row;
    }).toList();
    if (notify) notifyListeners();
  }

  @override
  List<DataGridRow> get rows => _rows;

  List<StockCheckTask> get visibleTasks => effectiveRows
      .map((row) => _tasksByRow[row])
      .whereType<StockCheckTask>()
      .toList(growable: false);

  dynamic _value(StockCheckTask row, String column) {
    return switch (column) {
      'branch' => row.branchName,
      'itemCode' => row.itemCode,
      'itemName' => row.itemName,
      'system' => row.systemQty,
      'actual' => row.actualQty,
      'diff' => row.variance,
      'itemStatus' => row.includeItemStatus ? row.itemStatusDisplay : '',
      'barcode' =>
        row.includeBarcodeStickerCheck
            ? _StockCheckResultTableState._yesNo(row.barcodeStickerIsCorrect)
            : '',
      'submittedByName' => row.submittedByName,
      'submittedByEmployeeId' => row.submittedByEmployeeId,
      'note' => row.note,
      'status' => row.isSubmitted ? 'Submitted' : 'Pending',
      _ => '',
    };
  }

  @override
  DataGridRowAdapter buildRow(DataGridRow row) {
    final task = _tasksByRow[row]!;
    final submitted = task.isSubmitted;
    return DataGridRowAdapter(
      color: submitted
          ? const Color(0xFF16A34A).withValues(alpha: .035)
          : Colors.white,
      cells: row.getCells().map((cell) {
        if (cell.columnName == 'itemName') {
          return _StockCheckItemNameGridCell(
            task: task,
            onNotePressed: onNotePressed,
          );
        }
        if (cell.columnName == 'status') {
          return Center(child: _StatusChip(done: submitted));
        }
        if (cell.columnName == 'note') {
          final note = task.note.trim();
          return _StockCheckGridTextCell(
            text: note.isEmpty ? 'No note' : note,
            color: note.isEmpty ? AppColors.subText : AppColors.secondaryColor,
          );
        }
        return _StockCheckGridTextCell(
          text: cell.columnName == 'branch'
              ? StoreBranchIdentityRegistry.displayName(_display(cell.value))
              : _display(cell.value),
          strong: cell.columnName == 'branch' || cell.columnName == 'itemCode',
        );
      }).toList(),
    );
  }

  static String _display(dynamic value) {
    if (value == null) return '';
    if (value is num) return value.toString();
    return value.toString();
  }
}

class _StockCheckGridTextCell extends StatelessWidget {
  final String text;
  final bool strong;
  final Color? color;

  const _StockCheckGridTextCell({
    required this.text,
    this.strong = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SelectableText(
        text,
        maxLines: 2,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: color ?? AppColors.headerText,
          fontSize: 12.5,
          fontWeight: strong ? FontWeight.w900 : FontWeight.w700,
        ),
      ),
    );
  }
}

class _StockCheckItemNameGridCell extends StatelessWidget {
  final StockCheckTask task;
  final ValueChanged<StockCheckTask> onNotePressed;

  const _StockCheckItemNameGridCell({
    required this.task,
    required this.onNotePressed,
  });

  @override
  Widget build(BuildContext context) {
    final hasNote = task.note.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              task.itemName,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.headerText,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: hasNote ? 'Edit note' : 'Add note',
            child: IconButton(
              onPressed: () => onNotePressed(task),
              icon: Icon(
                hasNote ? Icons.sticky_note_2_rounded : Icons.note_add_outlined,
                size: 18,
              ),
              style: IconButton.styleFrom(
                foregroundColor: hasNote
                    ? AppColors.secondaryColor
                    : AppColors.primaryColor,
                backgroundColor: AppColors.primaryColor.withValues(alpha: .08),
                minimumSize: const Size(32, 32),
                maximumSize: const Size(32, 32),
                padding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TablePanButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _TablePanButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 42,
          height: 48,
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Icon(icon, color: const Color(0xFF2563EB), size: 24),
        ),
      ),
    );
  }
}

class _ResultDeadlineStrip extends StatelessWidget {
  final DateTime? expiresAt;
  final bool completed;

  const _ResultDeadlineStrip({
    required this.expiresAt,
    required this.completed,
  });

  @override
  Widget build(BuildContext context) {
    final expired =
        !completed &&
        expiresAt != null &&
        DateTime.now().isAfter(expiresAt!.toLocal());
    final color = expired ? const Color(0xFFDC2626) : const Color(0xFF0F766E);
    final bg = expired ? const Color(0xFFFFF1F2) : const Color(0xFFF0FDFA);
    final border = expired ? const Color(0xFFFCA5A5) : const Color(0xFF99F6E4);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(
            completed
                ? Icons.check_circle_rounded
                : expired
                ? Icons.lock_clock_rounded
                : Icons.timer_outlined,
            color: color,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _StockCheckBatchCard._deadlineText(
                expiresAt,
                completed: completed,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StockCheckDraftRow {
  final String branchName;
  final String itemCode;
  final String itemName;

  const _StockCheckDraftRow({
    required this.branchName,
    required this.itemCode,
    required this.itemName,
  });
}

class _StockCheckBatch {
  final StockCheckCampaign campaign;

  _StockCheckBatch(this.campaign);

  String get id => campaign.id;
  String get title => campaign.title;
  String get kind => campaign.kind;
  String get period => campaign.period;
  String get creatorName =>
      {'inventory', 'store'}.contains(campaign.source.trim().toLowerCase())
      ? campaign.senderName
      : '';
  DateTime? get sentAt => campaign.sentAt;
  DateTime? get expiresAt => campaign.expiresAt;
  bool get isExpired =>
      expiresAt != null && DateTime.now().isAfter(expiresAt!.toLocal());
  int get total => campaign.total;
  int get submitted => campaign.submitted;
  int get pending => total - submitted;
  int get branches => campaign.branches;
  int get products => campaign.products;
}

class _StockCheckRowStats {
  final int total;
  final int submitted;
  final int counted;
  final int correct;
  final int nonZero;

  const _StockCheckRowStats({
    required this.total,
    required this.submitted,
    required this.counted,
    required this.correct,
    required this.nonZero,
  });

  factory _StockCheckRowStats.fromRows(List<StockCheckTask> rows) {
    var submitted = 0;
    var counted = 0;
    var correct = 0;
    var nonZero = 0;
    for (final row in rows) {
      if (row.isSubmitted) submitted++;
      if (row.systemQty == null || row.actualQty == null) continue;
      counted++;
      if ((row.systemQty ?? 0) != 0 || (row.actualQty ?? 0) != 0) {
        nonZero++;
      }
      final diff = (row.variance ?? 0).toDouble().abs();
      if (diff <= _stockCheckAccuracyTolerance + 1e-9) correct++;
    }
    return _StockCheckRowStats(
      total: rows.length,
      submitted: submitted,
      counted: counted,
      correct: correct,
      nonZero: nonZero,
    );
  }
}

class _StockCheckAnalysisReport {
  final List<StockCheckTask> rows;
  late final _StockCheckRowStats _stats = _StockCheckRowStats.fromRows(rows);
  late final List<_StockCheckBranchAnalysis> branches = _buildBranches();
  late final List<_StockCheckComparisonRow> allComparisonRows =
      _buildComparisonRows();
  late final List<_StockCheckComparisonRow> comparisonRows = allComparisonRows
      .where((row) => row.changedCount > 0)
      .toList(growable: false);

  _StockCheckAnalysisReport(this.rows);

  int get submitted => _stats.submitted;
  int get pending => rows.length - submitted;
  int get counted => _stats.counted;
  int get correct => _stats.correct;
  int get different => counted - correct;
  double get accuracyRate => counted == 0 ? 0 : correct * 100 / counted;
  double get completionRate => rows.isEmpty ? 0 : submitted * 100 / rows.length;
  int get riskyBranches => branches.where((row) => row.hasDeadlineRisk).length;
  int get notStartedBranches =>
      branches.where((row) => row.submitted == 0).length;
  int get completedBranches => branches.where((row) => row.pending == 0).length;
  int get below75Branches =>
      branches.where((row) => row.counted > 0 && row.accuracyRate < 75).length;
  int get nonZeroCounted => _stats.nonZero;

  List<_StockCheckBranchAnalysis> _buildBranches() {
    final byBranch = <String, List<StockCheckTask>>{};
    for (final row in rows) {
      byBranch.putIfAbsent(row.branchName.trim(), () => []).add(row);
    }
    final result = byBranch.entries
        .where((entry) => entry.key.isNotEmpty)
        .map((entry) => _StockCheckBranchAnalysis(entry.key, entry.value))
        .toList();
    result.sort((a, b) {
      if (a.hasDeadlineRisk != b.hasDeadlineRisk) {
        return a.hasDeadlineRisk ? -1 : 1;
      }
      final accuracy = a.accuracyRate.compareTo(b.accuracyRate);
      if (accuracy != 0) return accuracy;
      final completion = a.completionRate.compareTo(b.completionRate);
      if (completion != 0) return completion;
      return a.branch.toLowerCase().compareTo(b.branch.toLowerCase());
    });
    return result;
  }

  List<_StockCheckComparisonRow> _buildComparisonRows() {
    final batchIds = rows.map((row) => row.batchId).toSet();
    if (batchIds.length < 2) return const [];
    final byBatch = <String, List<StockCheckTask>>{};
    for (final row in rows) {
      byBatch.putIfAbsent(row.batchId, () => []).add(row);
    }
    final batches = byBatch.entries.toList()
      ..sort((a, b) {
        final ad =
            a.value.first.sentAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bd =
            b.value.first.sentAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return ad.compareTo(bd);
      });
    final firstByBranch = _groupRowsByBranch(batches.first.value);
    final lastByBranch = _groupRowsByBranch(batches.last.value);
    final branches = {...firstByBranch.keys, ...lastByBranch.keys};

    final result = <_StockCheckComparisonRow>[];
    for (final branch in branches) {
      final firstBranchRows = firstByBranch[branch] ?? const <StockCheckTask>[];
      final lastBranchRows = lastByBranch[branch] ?? const <StockCheckTask>[];
      final comparison = _StockCheckComparisonRow(
        branch: branch,
        firstTitle: batches.first.value.first.title,
        lastTitle: batches.last.value.first.title,
        firstRows: firstBranchRows,
        lastRows: lastBranchRows,
      );
      result.add(comparison);
    }
    result.sort((a, b) {
      final aReview = a.worsened + a.directionChanged;
      final bReview = b.worsened + b.directionChanged;
      final risk = bReview.compareTo(aReview);
      return risk != 0 ? risk : a.branch.compareTo(b.branch);
    });
    return result;
  }

  static Map<String, List<StockCheckTask>> _groupRowsByBranch(
    List<StockCheckTask> rows,
  ) {
    final grouped = <String, List<StockCheckTask>>{};
    for (final row in rows) {
      final branch = row.branchName.trim();
      if (branch.isEmpty) continue;
      grouped.putIfAbsent(branch, () => []).add(row);
    }
    return grouped;
  }
}

class _StockCheckBranchAnalysis {
  final String branch;
  final List<StockCheckTask> rows;
  late final _StockCheckRowStats _stats = _StockCheckRowStats.fromRows(rows);

  _StockCheckBranchAnalysis(this.branch, this.rows);

  int get total => _stats.total;
  int get submitted => _stats.submitted;
  int get pending => total - submitted;
  int get counted => _stats.counted;
  int get correct => _stats.correct;
  int get different => counted - correct;
  int get toleranceCorrect => correct;
  int get nonZeroCounted => _stats.nonZero;
  double get accuracyRate => counted == 0 ? 0 : correct * 100 / counted;
  double get completionRate => total == 0 ? 0 : submitted * 100 / total;
  late final bool hasDeadlineRisk = _computeDeadlineRisk();

  bool _computeDeadlineRisk() {
    if (pending == 0 || completionRate >= 50) return false;
    final now = DateTime.now();
    return rows.any((row) {
      final expiresAt = row.expiresAt?.toLocal();
      if (expiresAt == null || expiresAt.isBefore(now)) return false;
      return expiresAt.difference(now) <= const Duration(days: 2);
    });
  }
}

class _StockCheckComparisonRow {
  final String branch;
  final String firstTitle;
  final String lastTitle;
  final List<StockCheckTask> firstRows;
  final List<StockCheckTask> lastRows;
  _StockCheckComparisonRow({
    required this.branch,
    required this.firstTitle,
    required this.lastTitle,
    required this.firstRows,
    required this.lastRows,
  });

  late final List<_StockCheckItemComparison> items = _buildItems();
  late final List<_StockCheckItemComparison> comparableItems = items
      .where(
        (item) =>
            item.first != null &&
            item.last != null &&
            item.firstCounted &&
            item.lastCounted,
      )
      .toList(growable: false);
  late final List<_StockCheckItemComparison> changedItems = items
      .where((item) => item.isChanged)
      .toList(growable: false);
  int get changedCount => changedItems.length;
  int get commonItems => changedItems
      .where((item) => item.first != null && item.last != null)
      .length;
  int get improved => changedItems
      .where((item) => item.kind == _ComparisonItemKind.improved)
      .length;
  int get worsened => changedItems
      .where((item) => item.kind == _ComparisonItemKind.worsened)
      .length;
  int get directionChanged => changedItems
      .where((item) => item.kind == _ComparisonItemKind.directionChanged)
      .length;

  List<_StockCheckItemComparison> _buildItems() {
    final firstByItem = {
      for (final row in firstRows) row.itemCode.trim().toLowerCase(): row,
    };
    final lastByItem = {
      for (final row in lastRows) row.itemCode.trim().toLowerCase(): row,
    };
    final keys = {...firstByItem.keys, ...lastByItem.keys}.toList();
    final result = keys
        .map(
          (key) => _StockCheckItemComparison(
            first: firstByItem[key],
            last: lastByItem[key],
          ),
        )
        .toList();
    result.sort((a, b) {
      final severity = b.severity.compareTo(a.severity);
      return severity != 0
          ? severity
          : a.itemName.toLowerCase().compareTo(b.itemName.toLowerCase());
    });
    return result;
  }
}

enum _ComparisonItemKind {
  stable,
  improved,
  worsened,
  directionChanged,
  missing,
  pending,
}

class _StockCheckItemComparison {
  final StockCheckTask? first;
  final StockCheckTask? last;

  const _StockCheckItemComparison({required this.first, required this.last});

  String get itemCode => (last ?? first)?.itemCode ?? '-';
  String get itemName => (last ?? first)?.itemName ?? 'Unnamed item';
  bool get firstCounted => first?.systemQty != null && first?.actualQty != null;
  bool get lastCounted => last?.systemQty != null && last?.actualQty != null;
  double get firstDiff => _normalizedDiff(first);
  double get lastDiff => _normalizedDiff(last);
  double get firstAbs => firstDiff.abs();
  double get lastAbs => lastDiff.abs();

  bool get directionChanged =>
      firstCounted &&
      lastCounted &&
      firstAbs > _stockCheckAccuracyTolerance &&
      lastAbs > _stockCheckAccuracyTolerance &&
      ((firstDiff < 0 && lastDiff > 0) || (firstDiff > 0 && lastDiff < 0));

  _ComparisonItemKind get kind {
    if (first == null || last == null) return _ComparisonItemKind.stable;
    if (!firstCounted || !lastCounted) return _ComparisonItemKind.stable;
    if ((lastDiff - firstDiff).abs() <= 1e-9) {
      return _ComparisonItemKind.stable;
    }
    if (directionChanged) return _ComparisonItemKind.directionChanged;
    if (lastAbs < firstAbs) {
      return _ComparisonItemKind.improved;
    }
    if (lastAbs > firstAbs) {
      return _ComparisonItemKind.worsened;
    }
    return _ComparisonItemKind.directionChanged;
  }

  static double _normalizedDiff(StockCheckTask? row) {
    if (row == null || row.systemQty == null || row.actualQty == null) return 0;
    final value = (row.variance ?? 0).toDouble();
    return value.abs() <= _stockCheckAccuracyTolerance + 1e-9 ? 0 : value;
  }

  bool get isChanged => kind != _ComparisonItemKind.stable;
  bool get requiresReview =>
      kind == _ComparisonItemKind.worsened ||
      kind == _ComparisonItemKind.directionChanged ||
      kind == _ComparisonItemKind.missing;

  int get severity => switch (kind) {
    _ComparisonItemKind.directionChanged => 5,
    _ComparisonItemKind.worsened => 4,
    _ComparisonItemKind.missing => 3,
    _ComparisonItemKind.pending => 2,
    _ComparisonItemKind.improved => 1,
    _ComparisonItemKind.stable => 0,
  };

  _ComparisonItemStyle get style => switch (kind) {
    _ComparisonItemKind.improved => const _ComparisonItemStyle(
      label: 'Resolved or improved',
      description: 'The difference is smaller in the second project.',
      color: Color(0xFF16A34A),
      icon: Icons.check_circle_rounded,
    ),
    _ComparisonItemKind.worsened => const _ComparisonItemStyle(
      label: 'Difference increased',
      description:
          'Review counting, receiving, or stock movement for this item.',
      color: Color(0xFFDC2626),
      icon: Icons.trending_down_rounded,
    ),
    _ComparisonItemKind.directionChanged => const _ComparisonItemStyle(
      label: 'Direction reversed',
      description:
          'Shortage changed to surplus, or the reverse. Check transfers or receiving.',
      color: Color(0xFFF97316),
      icon: Icons.swap_horiz_rounded,
    ),
    _ComparisonItemKind.missing => const _ComparisonItemStyle(
      label: 'Only in one project',
      description:
          'This item was not included in both projects, so compare with care.',
      color: Color(0xFF7C3AED),
      icon: Icons.compare_arrows_rounded,
    ),
    _ComparisonItemKind.pending => const _ComparisonItemStyle(
      label: 'Not fully checked',
      description: 'One project does not yet have both quantities entered.',
      color: Color(0xFF64748B),
      icon: Icons.pending_actions_rounded,
    ),
    _ComparisonItemKind.stable => const _ComparisonItemStyle(
      label: 'No material change',
      description:
          'The difference stayed the same within the allowed tolerance.',
      color: AppColors.primaryColor,
      icon: Icons.remove_rounded,
    ),
  };
}

class _ComparisonItemStyle {
  final String label;
  final String description;
  final Color color;
  final IconData icon;

  const _ComparisonItemStyle({
    required this.label,
    required this.description,
    required this.color,
    required this.icon,
  });
}

class _StockCheckTopTabs extends StatelessWidget {
  final bool analysis;
  final ValueChanged<bool> onChanged;

  const _StockCheckTopTabs({required this.analysis, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.border),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ModeButton(
              selected: !analysis,
              icon: Icons.inventory_2_rounded,
              label: 'Stock Checks',
              onTap: () => onChanged(false),
            ),
            const SizedBox(width: 18),
            _ModeButton(
              selected: analysis,
              icon: Icons.analytics_rounded,
              label: 'Accuracy Analysis',
              onTap: () => onChanged(true),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ModeButton({
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? AppColors.primaryColor : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 17,
              color: selected ? AppColors.primaryColor : AppColors.subText,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: selected ? AppColors.primaryColor : AppColors.subText,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnalysisBatchPickerDialog extends StatefulWidget {
  final List<_StockCheckBatch> batches;
  final Set<String> selectedBatchIds;

  const _AnalysisBatchPickerDialog({
    required this.batches,
    required this.selectedBatchIds,
  });

  @override
  State<_AnalysisBatchPickerDialog> createState() =>
      _AnalysisBatchPickerDialogState();
}

class _AnalysisBatchPickerDialogState
    extends State<_AnalysisBatchPickerDialog> {
  late final _selected = {...widget.selectedBatchIds};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.backgroundWidget,
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(
              Icons.compare_arrows_rounded,
              color: AppColors.primaryColor,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Choose projects for analysis',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        height: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.batches.isNotEmpty &&
                      widget.batches.every((batch) => batch.kind == 'kpi')
                  ? 'Select KPI projects. Each product is counted once per branch and earns 100% only when Difference is zero in every selected project containing it.'
                  : 'Select one project for branch accuracy, or multiple projects to compare accuracy changes for the same branch and repeated items.',
              style: const TextStyle(
                color: AppColors.subText,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: widget.batches.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final batch = widget.batches[index];
                  final selected = _selected.contains(batch.id);
                  return CheckboxListTile(
                    value: selected,
                    onChanged: (value) {
                      setState(() {
                        if (value == true) {
                          _selected.add(batch.id);
                        } else {
                          _selected.remove(batch.id);
                        }
                      });
                    },
                    title: Text(
                      batch.title,
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    subtitle: Text(
                      '${batch.period.isEmpty ? '' : '${batch.period} • '}${batch.branches} branches • ${batch.products} products • ${batch.submitted}/${batch.total} submitted',
                    ),
                    activeColor: AppColors.primaryColor,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    tileColor: selected
                        ? AppColors.primaryColor.withValues(alpha: .08)
                        : const Color(0xFFF8FAFC),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(
            'Cancel',
            style: TextStyle(
              color: AppColors.secondaryColor,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, _selected),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primaryColor,
          ),
          child: Text('Apply ${_selected.length} project(s)'),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final int pending;
  final int submitted;
  final int total;
  final bool exporting;
  final VoidCallback? onExport;
  final VoidCallback? onCreate;

  const _Header({
    required this.title,
    required this.pending,
    required this.submitted,
    required this.total,
    required this.exporting,
    required this.onExport,
    required this.onCreate,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD9E8F5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .05),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(
              Icons.inventory_2_rounded,
              color: Color(0xFF2563EB),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  'Send item checks to branches, track actual quantities, and export results.',
                  style: TextStyle(
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          _Metric(
            label: 'Total',
            value: total,
            icon: Icons.layers_rounded,
            color: const Color(0xFF2563EB),
            background: const Color(0xFFEFF6FF),
            border: const Color(0xFFBFDBFE),
          ),
          _Metric(
            label: 'Pending',
            value: pending,
            icon: Icons.schedule_rounded,
            color: const Color(0xFFB45309),
            background: const Color(0xFFFFF7ED),
            border: const Color(0xFFFED7AA),
          ),
          _Metric(
            label: 'Submitted',
            value: submitted,
            icon: Icons.task_alt_rounded,
            color: const Color(0xFF047857),
            background: const Color(0xFFECFDF5),
            border: const Color(0xFFA7F3D0),
          ),
          FilledButton.icon(
            onPressed: exporting ? null : onExport,
            icon: exporting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.download_rounded),
            label: Text(exporting ? 'Exporting...' : 'Export'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primaryColor,
            ),
          ),
          if (onCreate != null) ...[
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add_circle_outline_rounded),
              label: const Text('Create New Stock Check'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primaryColor,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 13,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StockCheckExportOverlay extends StatelessWidget {
  const _StockCheckExportOverlay();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.white.withValues(alpha: .68),
      child: Center(
        child: Container(
          width: 360,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.primaryColor),
            boxShadow: [
              BoxShadow(
                color: AppColors.primaryColor.withValues(alpha: .16),
                blurRadius: 28,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 46,
                height: 46,
                child: CircularProgressIndicator(
                  color: AppColors.primaryColor,
                  strokeWidth: 4,
                ),
              ),
              SizedBox(height: 18),
              Text(
                'Preparing Excel report',
                style: TextStyle(
                  color: AppColors.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              SizedBox(height: 8),
              Text(
                'Please wait while the filtered stock check data is exported.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.subText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final Widget child;

  const _Panel({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD9E8F5)),
      ),
      child: child,
    );
  }
}

class _StoreStockCheckTabs extends StatelessWidget {
  final bool showInbox;
  final int pendingCount;
  final int overdueCount;
  final ValueChanged<bool> onChanged;

  const _StoreStockCheckTabs({
    required this.showInbox,
    required this.pendingCount,
    required this.overdueCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFD9E8F5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StoreStockCheckTabButton(
              selected: !showInbox,
              icon: Icons.send_rounded,
              label: 'Send To Branches',
              onTap: () => onChanged(false),
            ),
            const SizedBox(width: 6),
            _StoreStockCheckTabButton(
              selected: showInbox,
              icon: Icons.inventory_2_rounded,
              label: 'Store Inbox',
              badge: pendingCount,
              dangerBadge: overdueCount > 0,
              onTap: () => onChanged(true),
            ),
          ],
        ),
      ),
    );
  }
}

class _StoreStockCheckTabButton extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String label;
  final int badge;
  final bool dangerBadge;
  final VoidCallback onTap;

  const _StoreStockCheckTabButton({
    required this.selected,
    required this.icon,
    required this.label,
    this.badge = 0,
    this.dangerBadge = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFF2563EB) : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? Colors.white : const Color(0xFF64748B),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : const Color(0xFF334155),
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: dangerBadge
                        ? const Color(0xFFEF4444)
                        : selected
                        ? Colors.white.withValues(alpha: .20)
                        : const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: selected
                          ? Colors.white.withValues(alpha: .35)
                          : dangerBadge
                          ? const Color(0xFFFCA5A5)
                          : const Color(0xFFBFDBFE),
                    ),
                  ),
                  child: Text(
                    badge > 999 ? '999+' : badge.toString(),
                    style: TextStyle(
                      color: selected || dangerBadge
                          ? Colors.white
                          : const Color(0xFF2563EB),
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PanelTitle extends StatelessWidget {
  final IconData icon;
  final String title;

  const _PanelTitle({required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xFF2563EB)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
        ),
      ],
    );
  }
}

class _SentSourceToggle extends StatelessWidget {
  final String value;
  final int inventoryCount;
  final int storeCount;
  final bool inventoryDanger;
  final bool storeDanger;
  final ValueChanged<String> onChanged;

  const _SentSourceToggle({
    required this.value,
    required this.inventoryCount,
    required this.storeCount,
    required this.inventoryDanger,
    required this.storeDanger,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD9E8F5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SentSourceTab(
              selected: value == 'inventory',
              icon: Icons.inventory_2_rounded,
              label: 'Inventory',
              count: inventoryCount,
              danger: inventoryDanger,
              color: const Color(0xFF2563EB),
              onTap: () => onChanged('inventory'),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _SentSourceTab(
              selected: value == 'store',
              icon: Icons.storefront_rounded,
              label: 'Store',
              count: storeCount,
              danger: storeDanger,
              color: const Color(0xFF059669),
              onTap: () => onChanged('store'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SentSourceTab extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String label;
  final int count;
  final bool danger;
  final Color color;
  final VoidCallback onTap;

  const _SentSourceTab({
    required this.selected,
    required this.icon,
    required this.label,
    required this.count,
    required this.danger,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? Colors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: selected
                ? Border.all(color: color.withValues(alpha: .28))
                : null,
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: .10),
                      blurRadius: 12,
                      offset: const Offset(0, 5),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? color : const Color(0xFF64748B),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? color : const Color(0xFF475569),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: danger
                        ? const Color(0xFFDC2626)
                        : selected
                        ? color.withValues(alpha: .12)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: danger
                        ? Border.all(color: const Color(0xFFFCA5A5))
                        : null,
                  ),
                  child: Text(
                    count.toString(),
                    style: TextStyle(
                      color: danger
                          ? Colors.white
                          : selected
                          ? color
                          : const Color(0xFF64748B),
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  final Color color;
  final Color background;
  final Color border;

  const _Metric({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.background,
    required this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 112,
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$value',
              maxLines: 1,
              style: TextStyle(
                color: color,
                fontSize: 18,
                height: 1.15,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DateRangeFilterButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;

  const _DateRangeFilterButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xffF1F5F9),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xffE2E8F0)),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xff64748B),
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ElevatedButton.icon(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xff06B6D4),
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: const Icon(Icons.date_range_rounded, size: 17),
          label: const Text(
            'Date Range',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
          ),
        ),
      ],
    );
  }
}

class _DeadlinePickerField extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _DeadlinePickerField({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFFF0FDFA),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF99F6E4)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF99F6E4)),
                ),
                child: const Icon(
                  Icons.timer_outlined,
                  color: Color(0xFF0F766E),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Completion window',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF0F766E),
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

enum StockCheckDateRangePickerMode { history, deadline }

class StockCheckDateRangePickerDialog extends StatelessWidget {
  final DateTimeRange initialRange;
  final StockCheckDateRangePickerMode mode;

  const StockCheckDateRangePickerDialog({
    super.key,
    required this.initialRange,
    this.mode = StockCheckDateRangePickerMode.history,
  });

  @override
  Widget build(BuildContext context) => AppDateRangePickerDialog(
    initialRange: initialRange,
    mode: mode == StockCheckDateRangePickerMode.deadline
        ? AppDateRangePickerMode.deadline
        : AppDateRangePickerMode.history,
  );
}

class _BarcodeStickerOption extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const _BarcodeStickerOption({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: value ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: value ? const Color(0xFF93C5FD) : const Color(0xFFD9E8F5),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.qr_code_2_rounded,
                  color: Color(0xFF2563EB),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Barcode sticker',
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Check each item sticker',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: value,
                onChanged: onChanged,
                activeThumbColor: Colors.white,
                activeTrackColor: const Color(0xFF2563EB),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ItemStatusConfiguration {
  final bool enabled;
  final List<String> options;

  const _ItemStatusConfiguration({
    required this.enabled,
    required this.options,
  });
}

class _ItemStatusOption extends StatelessWidget {
  final bool enabled;
  final int optionCount;
  final VoidCallback onTap;

  const _ItemStatusOption({
    required this.enabled,
    required this.optionCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: enabled ? const Color(0xFFF0FDFA) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: enabled
                  ? const Color(0xFF99F6E4)
                  : const Color(0xFFD9E8F5),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  enabled ? Icons.task_alt_rounded : Icons.rule_folder_outlined,
                  color: const Color(0xFF0F766E),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Item status',
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      enabled
                          ? '$optionCount choices required'
                          : 'Add optional choices',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: enabled
                            ? const Color(0xFF0F766E)
                            : const Color(0xFF64748B),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Color(0xFF0F766E)),
            ],
          ),
        ),
      ),
    );
  }
}

class _StockCheckStatusOptionsDialog extends StatefulWidget {
  final bool enabled;
  final List<String> initialOptions;

  const _StockCheckStatusOptionsDialog({
    required this.enabled,
    required this.initialOptions,
  });

  @override
  State<_StockCheckStatusOptionsDialog> createState() =>
      _StockCheckStatusOptionsDialogState();
}

class _StockCheckStatusOptionsDialogState
    extends State<_StockCheckStatusOptionsDialog> {
  final _controller = TextEditingController();
  late bool _enabled;
  late List<String> _options;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _enabled = widget.enabled;
    _options = [...widget.initialOptions];
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _addOption() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    if (_options.any((item) => item.toLowerCase() == value.toLowerCase())) {
      setState(() => _error = 'This option already exists.');
      return;
    }
    setState(() {
      _options.add(value);
      _controller.clear();
      _error = '';
    });
  }

  void _apply() {
    if (_enabled && _options.length < 2) {
      setState(() => _error = 'Add at least two choices for the branch.');
      return;
    }
    Navigator.of(
      context,
    ).pop(_ItemStatusConfiguration(enabled: _enabled, options: _options));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.primaryColor.withValues(alpha: .08),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(18),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.primaryColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.fact_check_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Required Item Status',
                          style: TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Create the choices the branch must select for every item.',
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: SwitchListTile.adaptive(
                value: _enabled,
                activeThumbColor: Colors.white,
                activeTrackColor: AppColors.primaryColor,
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Ask the branch to select a status',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: const Text(
                  'When enabled, System Qty, Actual Qty, and Item Status are all required before submission.',
                ),
                onChanged: (value) => setState(() {
                  _enabled = value;
                  _error = '';
                }),
              ),
            ),
            if (_enabled) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        onSubmitted: (_) => _addOption(),
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          labelText: 'New status option',
                          hintText: 'Example: Damaged',
                          prefixIcon: const Icon(Icons.label_outline_rounded),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                              color: AppColors.primaryColor,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filled(
                      tooltip: 'Add option',
                      onPressed: _addOption,
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.primaryColor,
                      ),
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
              ),
              Container(
                constraints: const BoxConstraints(maxHeight: 230),
                margin: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: _options.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            'Add at least two clear choices.',
                            style: TextStyle(color: Color(0xFF64748B)),
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: _options.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, index) => ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: AppColors.primaryColor.withValues(
                              alpha: .12,
                            ),
                            child: Text(
                              '${index + 1}',
                              style: const TextStyle(
                                color: AppColors.primaryColor,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          title: Text(
                            _options[index],
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          trailing: IconButton(
                            tooltip: 'Remove',
                            onPressed: () =>
                                setState(() => _options.removeAt(index)),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              color: Color(0xFFDC2626),
                            ),
                          ),
                        ),
                      ),
              ),
            ],
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(
                  _error,
                  style: const TextStyle(
                    color: Color(0xFFDC2626),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _apply,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryColor,
                    ),
                    icon: const Icon(Icons.check_rounded),
                    label: Text(
                      _enabled ? 'Apply requirement' : 'Save as optional',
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
}

class _BranchPickerField extends StatelessWidget {
  final int selectedCount;
  final int totalCount;
  final String preview;
  final VoidCallback onTap;

  const _BranchPickerField({
    required this.selectedCount,
    required this.totalCount,
    required this.preview,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final none = selectedCount == 0;
    return Material(
      color: none ? const Color(0xFFFFF7ED) : const Color(0xFFEFF6FF),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: none ? const Color(0xFFFED7AA) : const Color(0xFFBFDBFE),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  Icons.storefront_rounded,
                  color: none
                      ? const Color(0xFFEA580C)
                      : const Color(0xFF2563EB),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$selectedCount of $totalCount branches selected',
                      style: TextStyle(
                        color: none
                            ? const Color(0xFF9A3412)
                            : const Color(0xFF1D4ED8),
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (preview.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              const Icon(Icons.keyboard_arrow_down_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class _BranchPickerDialog extends StatefulWidget {
  final List<String> branches;
  final Set<String> selectedBranches;

  const _BranchPickerDialog({
    required this.branches,
    required this.selectedBranches,
  });

  @override
  State<_BranchPickerDialog> createState() => _BranchPickerDialogState();
}

class _BranchPickerDialogState extends State<_BranchPickerDialog> {
  late final Set<String> _selected = {...widget.selectedBranches};
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final visible = widget.branches
        .where(
          (branch) => StoreBranchIdentityRegistry.displayName(
            branch,
          ).toLowerCase().contains(query),
        )
        .toList();

    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        width: 520,
        constraints: const BoxConstraints(maxHeight: 680),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .16),
              blurRadius: 30,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(
                    Icons.storefront_rounded,
                    color: Color(0xFF2563EB),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Select Branches',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        '${_selected.length} of ${widget.branches.length} selected',
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Close',
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: 'Search branch or store...',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: AppColors.backgroundWidget,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.primaryColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.primaryColor),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppColors.primaryColor),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      setState(() {
                        _selected
                          ..clear()
                          ..addAll(widget.branches);
                      });
                    },
                    icon: const Icon(
                      Icons.done_all_rounded,
                      color: AppColors.secondaryColor,
                    ),
                    label: const Text(
                      'Select All',
                      style: TextStyle(color: AppColors.secondaryColor),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => setState(_selected.clear),
                    icon: const Icon(
                      Icons.clear_all_rounded,
                      color: AppColors.secondaryColor,
                    ),
                    label: const Text(
                      'Clear',
                      style: TextStyle(color: AppColors.secondaryColor),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: Material(
                color: const Color(0xFFF8FAFC),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final branch = visible[index];
                    final selected = _selected.contains(branch);
                    final isStore = branch == _storeStockCheckDestination;
                    return CheckboxListTile(
                      value: selected,
                      onChanged: (value) {
                        setState(() {
                          if (value == true) {
                            _selected.add(branch);
                          } else {
                            _selected.remove(branch);
                          }
                        });
                      },
                      controlAffinity: ListTileControlAffinity.leading,
                      secondary: Icon(
                        isStore
                            ? Icons.warehouse_rounded
                            : Icons.storefront_rounded,
                        color: isStore
                            ? const Color(0xFF059669)
                            : const Color(0xFF2563EB),
                      ),
                      title: Text(
                        isStore
                            ? 'Store'
                            : StoreBranchIdentityRegistry.displayName(branch),
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      subtitle: isStore
                          ? const Text(
                              'Send to store team inbox',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            )
                          : null,
                      activeColor: const Color(0xFF2563EB),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        color: AppColors.secondaryColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context, _selected),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Apply'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductPickerField extends StatelessWidget {
  final int productCount;
  final int importCount;
  final String preview;
  final VoidCallback onTap;

  const _ProductPickerField({
    required this.productCount,
    required this.importCount,
    required this.preview,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final empty = productCount == 0 && importCount == 0;
    return Material(
      color: empty ? const Color(0xFFF8FAFC) : const Color(0xFFECFDF5),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: empty ? const Color(0xFFD9E8F5) : const Color(0xFF86EFAC),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  empty ? Icons.add_box_rounded : Icons.check_circle_rounded,
                  color: empty
                      ? const Color(0xFF2563EB)
                      : const Color(0xFF16A34A),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      empty ? 'Items' : 'Products selected',
                      style: TextStyle(
                        color: empty
                            ? const Color(0xFF0F172A)
                            : const Color(0xFF166534),
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProductPickerDialog extends StatefulWidget {
  final SupabaseClient client;
  final List<_StockCheckItem> initiallySelected;

  const _ProductPickerDialog({
    required this.client,
    required this.initiallySelected,
  });

  @override
  State<_ProductPickerDialog> createState() => _ProductPickerDialogState();
}

class _ProductPickerDialogState extends State<_ProductPickerDialog> {
  late final _client = widget.client;
  final _searchController = TextEditingController();
  late final List<_StockCheckItem> _selected = [...widget.initiallySelected];
  List<Map<String, dynamic>> _suggestions = [];
  bool _searching = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _search(String query) async {
    final text = query.trim();
    if (text.length < 2) {
      setState(() => _suggestions = []);
      return;
    }
    setState(() => _searching = true);
    try {
      final safe = text.replaceAll(',', ' ');
      final res = await _client
          .from('v_item_filters_for_orders')
          .select('item_code,item_name')
          .or('item_code.ilike.%$safe%,item_name.ilike.%$safe%')
          .limit(20);
      if (!mounted) return;
      setState(() => _suggestions = List<Map<String, dynamic>>.from(res));
    } catch (_) {
      final safe = text.replaceAll(',', ' ');
      final res = await _client
          .from('item_report')
          .select('item_code,item_name')
          .or('item_code.ilike.%$safe%,item_name.ilike.%$safe%')
          .limit(20);
      if (!mounted) return;
      setState(() => _suggestions = List<Map<String, dynamic>>.from(res));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  bool _selectedHere(String code) {
    final normalized = code.trim().toLowerCase();
    return _selected.any((item) => item.itemCode.toLowerCase() == normalized);
  }

  void _add(String code, String name) {
    if (_selectedHere(code)) return;
    setState(() {
      _selected.add(_StockCheckItem(itemCode: code, itemName: name));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        width: 760,
        constraints: const BoxConstraints(maxHeight: 720),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .16),
              blurRadius: 32,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(
                    Icons.add_box_rounded,
                    color: Color(0xFF2563EB),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Choose Items',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        '${_selected.length} item(s) selected',
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _searchController,
              onChanged: _search,
              decoration: InputDecoration(
                hintText: 'Search item code or item name...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : null,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: _DialogSection(
                      title: 'Search Results',
                      child: _suggestions.isEmpty
                          ? const Center(
                              child: Text(
                                'Search to add items.',
                                style: TextStyle(
                                  color: Color(0xFF64748B),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            )
                          : ListView(
                              children: _suggestions.map((item) {
                                final code = (item['item_code'] ?? '')
                                    .toString();
                                final name = (item['item_name'] ?? '')
                                    .toString();
                                final selected = _selectedHere(code);
                                return _SuggestionTile(
                                  itemCode: code,
                                  itemName: name,
                                  selected: selected,
                                  onTap: selected
                                      ? null
                                      : () => _add(code, name),
                                );
                              }).toList(),
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _DialogSection(
                      title: 'Selected Items',
                      child: _selected.isEmpty
                          ? const Center(
                              child: Text(
                                'No Items selected.',
                                style: TextStyle(
                                  color: Color(0xFF64748B),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            )
                          : ListView(
                              children: _selected
                                  .map(
                                    (item) => _ProductPill(
                                      item: item,
                                      onRemove: () {
                                        setState(() => _selected.remove(item));
                                      },
                                    ),
                                  )
                                  .toList(),
                            ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        color: AppColors.secondaryColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context, _selected),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Apply Items'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogSection extends StatelessWidget {
  final String title;
  final Widget child;

  const _DialogSection({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _StockCheckBatchCard extends StatelessWidget {
  final _StockCheckBatch batch;
  final bool selected;
  final bool deleting;
  final bool canManage;
  final VoidCallback onTap;
  final VoidCallback onEditDeadline;
  final VoidCallback onDelete;

  const _StockCheckBatchCard({
    required this.batch,
    required this.selected,
    required this.deleting,
    required this.canManage,
    required this.onTap,
    required this.onEditDeadline,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final completed = batch.pending == 0;
    final deadlineText = _deadlineText(batch.expiresAt, completed: completed);
    final expired = !completed && batch.isExpired;
    return Material(
      color: selected ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? const Color(0xFF93C5FD)
                  : const Color(0xFFE2E8F0),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      batch.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (canManage) ...[
                    Tooltip(
                      message: 'Edit deadline',
                      child: IconButton(
                        onPressed: onEditDeadline,
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(
                          foregroundColor: const Color(0xFF0F766E),
                          backgroundColor: const Color(0xFFF0FDFA),
                          minimumSize: const Size(32, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'Delete stock check',
                      child: IconButton(
                        onPressed: deleting ? null : onDelete,
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(
                          foregroundColor: const Color(0xFFDC2626),
                          backgroundColor: const Color(0xFFFFF1F2),
                          disabledForegroundColor: const Color(0xFF94A3B8),
                          disabledBackgroundColor: const Color(0xFFF1F5F9),
                          minimumSize: const Size(32, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: deleting
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                              ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  _StatusDot(
                    done: batch.pending == 0,
                    overdue: batch.pending > 0 && batch.isExpired,
                  ),
                ],
              ),
              if (batch.kind == 'kpi') ...[
                const SizedBox(height: 8),
                Text(
                  'KPI  ·  ${batch.period}',
                  style: const TextStyle(
                    color: Color(0xFF1D4ED8),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
              if (batch.creatorName.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.person_outline_rounded,
                      size: 15,
                      color: Color(0xFF475569),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        'Created by ${batch.creatorName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF475569),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: expired
                      ? const Color(0xFFFFF1F2)
                      : const Color(0xFFF0FDFA),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: expired
                        ? const Color(0xFFFCA5A5)
                        : const Color(0xFF99F6E4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      completed
                          ? Icons.check_circle_rounded
                          : expired
                          ? Icons.lock_clock_rounded
                          : Icons.timer_outlined,
                      size: 16,
                      color: expired
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF0F766E),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        deadlineText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: expired
                              ? const Color(0xFFDC2626)
                              : const Color(0xFF0F766E),
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MiniStat(label: 'Branches', value: batch.branches),
                  _MiniStat(label: 'Products', value: batch.products),
                  _MiniStat(label: 'Rows', value: batch.total),
                ],
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: batch.total == 0 ? 0 : batch.submitted / batch.total,
                minHeight: 7,
                borderRadius: BorderRadius.circular(999),
                backgroundColor: const Color(0xFFE2E8F0),
                color: const Color(0xFF16A34A),
              ),
              const SizedBox(height: 8),
              Text(
                '${batch.submitted} submitted / ${batch.pending} pending',
                style: const TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _deadlineText(DateTime? expiresAt, {bool completed = false}) {
    if (completed) return 'Completed - all items submitted';
    if (expiresAt == null) return 'No deadline set';
    final local = expiresAt.toLocal();
    final remaining = local.difference(DateTime.now());
    final date =
        '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    if (remaining.isNegative) return 'Expired - deadline was $date';
    final days = remaining.inDays;
    final hours = remaining.inHours % 24;
    final minutes = remaining.inMinutes % 60;
    final left = days > 0
        ? '${days}d ${hours}h'
        : hours > 0
        ? '${hours}h ${minutes}m'
        : '${minutes}m';
    return 'Deadline $date - $left left';
  }
}

class _DeleteStockCheckDialog extends StatelessWidget {
  final _StockCheckBatch batch;

  const _DeleteStockCheckDialog({required this.batch});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 0),
      contentPadding: const EdgeInsets.fromLTRB(22, 14, 22, 4),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF1F2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.delete_outline_rounded,
              color: Color(0xFFDC2626),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Delete Stock Check',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to delete "${batch.title}"?',
              style: const TextStyle(
                color: Color(0xFF1E293B),
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'This will remove ${batch.total} row(s) for ${batch.branches} branch(es). This action cannot be undone.',
              style: const TextStyle(
                color: Color(0xFF64748B),
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text(
            'Cancel',
            style: TextStyle(
              color: AppColors.secondaryColor,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFDC2626),
            foregroundColor: Colors.white,
          ),
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
          label: const Text('Delete'),
        ),
      ],
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final int value;

  const _MiniStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$label $value',
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final bool done;
  final bool overdue;

  const _StatusDot({required this.done, required this.overdue});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: done
            ? const Color(0xFF16A34A)
            : overdue
            ? const Color(0xFFDC2626)
            : const Color(0xFFF97316),
        shape: BoxShape.circle,
      ),
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  final String itemCode;
  final String itemName;
  final bool selected;
  final VoidCallback? onTap;

  const _SuggestionTile({
    required this.itemCode,
    required this.itemName,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? const Color(0xFF86EFAC)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color(0xFFDCFCE7)
                        : const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.add_circle_rounded,
                    color: selected
                        ? const Color(0xFF16A34A)
                        : const Color(0xFF2563EB),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        itemCode,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        itemName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  selected ? 'Added' : 'Add',
                  style: TextStyle(
                    color: selected
                        ? const Color(0xFF16A34A)
                        : const Color(0xFF2563EB),
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ImportPreview extends StatelessWidget {
  final List<_StockCheckDraftRow> rows;
  final VoidCallback onClear;

  const _ImportPreview({required this.rows, required this.onClear});

  @override
  Widget build(BuildContext context) {
    final branches = rows.map((e) => e.branchName).toSet().length;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.table_chart_rounded, color: Color(0xFF2563EB)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$branches branch(es), ${rows.length} imported item(s)',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
              TextButton(onPressed: onClear, child: const Text('Clear')),
            ],
          ),
          const SizedBox(height: 8),
          ...rows
              .take(5)
              .map(
                (row) => Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Text(
                    '${StoreBranchIdentityRegistry.displayName(row.branchName)}  |  ${row.itemCode}  |  ${row.itemName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          if (rows.length > 5)
            Text(
              '+${rows.length - 5} more',
              style: const TextStyle(
                color: Color(0xFF2563EB),
                fontWeight: FontWeight.w900,
              ),
            ),
        ],
      ),
    );
  }
}

class _ProductPill extends StatelessWidget {
  final _StockCheckItem item;
  final VoidCallback onRemove;

  const _ProductPill({required this.item, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${item.itemCode}  ${item.itemName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            onPressed: onRemove,
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Remove',
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final bool done;

  const _StatusChip({required this.done});

  @override
  Widget build(BuildContext context) {
    final color = done ? const Color(0xFF166534) : const Color(0xFF9A3412);
    final bg = done ? const Color(0xFFDCFCE7) : const Color(0xFFFFF7ED);
    final border = done ? const Color(0xFF86EFAC) : const Color(0xFFFED7AA);

    return Container(
      constraints: const BoxConstraints(minWidth: 96),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Text(
        done ? 'Submitted' : 'Pending',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final String message;
  final bool ok;

  const _Banner({required this.message, required this.ok});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFECFDF5) : const Color(0xFFFFF1F2),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: TextStyle(
          color: ok ? const Color(0xFF047857) : const Color(0xFFBE123C),
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return const _Panel(
      child: Center(
        child: Text(
          'No stock checks sent yet.',
          style: TextStyle(
            color: Color(0xFF64748B),
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}
