import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../core/utils/stock_excel_export.dart';
import '../../core/utils/store_branch_identity_registry.dart';
import '../../data/repositories/branch_near_expiry_repository.dart';
import '../../domain/entities/branch_near_expiry.dart';
import 'branch_expiry_count_form.dart';
import 'branch_expiry_style.dart';
import 'branch_expiry_count_ui.dart';
import 'branch_expiry_dashboard_ui.dart';

List<Map<String, dynamic>> branchExpiryCountExportRows(
  String rawBranchName,
  List<BranchExpiryEntry> entries, {
  required List<BranchExpiryProduct> products,
}) {
  final groups = BranchExpiryUnitSummary.group(
    entries,
    products,
    combineProjects: true,
  );
  return [for (final group in groups) _unitExportRow(rawBranchName, group)];
}

Map<String, dynamic> _unitExportRow(
  String branch,
  BranchExpiryUnitSummary group,
) {
  final quantity = group.mainQuantity;
  if (quantity == null || !quantity.isFinite) {
    throw StateError(
      'Cannot export ${group.first.itemCode}: the unit conversion is missing or invalid. Ask Inventory to check this product\'s main unit and subunit quantity, then try again.',
    );
  }
  final e = group.first;
  return {
    'Branch': StoreBranchIdentityRegistry.exportValue('Branch', branch),
    'Project': group.entries
        .map((entry) => entry.projectName)
        .toSet()
        .join('; '),
    'Item Code': e.itemCode,
    'Item Name': e.itemName,
    'Barcode': group.entries
        .map((entry) => entry.barcode)
        .where((code) => code.isNotEmpty)
        .toSet()
        .join(', '),
    'Unit': group.product!.unit.toUpperCase(),
    'Quantity': quantity,
    'Expiry Month': DateFormat('MM/yyyy').format(e.expiry),
  };
}

class BranchExpiryCountPage extends StatefulWidget {
  final String branchName;
  final BranchNearExpiryRepository repository;
  final String? initialProjectId;
  final BranchExpirySnapshot Function() snapshot;
  final BranchExpiryDatePolicy Function() expiryPolicy;
  final Future<bool> Function(Map<String, dynamic>) onSave;
  final Future<void> Function(BranchExpiryEntry) onEdit, onDelete;
  final Future<void> Function(List<BranchExpiryEntry>) onDeleteUnits;
  final Future<String?> Function() onNewProject;
  final Future<void> Function() onRefresh;
  final String? Function() errorMessage;
  const BranchExpiryCountPage({
    super.key,
    required this.branchName,
    required this.repository,
    this.initialProjectId,
    required this.snapshot,
    required this.expiryPolicy,
    required this.onSave,
    required this.onEdit,
    required this.onDelete,
    required this.onDeleteUnits,
    required this.onNewProject,
    required this.onRefresh,
    required this.errorMessage,
  });
  @override
  State<BranchExpiryCountPage> createState() => _BranchExpiryCountPageState();
}

class _BranchExpiryCountPageState extends State<BranchExpiryCountPage> {
  String? _project, _actionError, _lastSavedId;
  String _query = '';
  bool _busy = false, _saving = false;
  List<BranchExpiryProduct> _products = const [];
  final _search = TextEditingController();
  GlobalKey _formKey = GlobalKey();
  bool get _blocked => _busy || _saving;
  bool get _hasPendingSave =>
      widget.repository is SupabaseBranchNearExpiryRepository &&
      (widget.repository as SupabaseBranchNearExpiryRepository).hasPendingSave;
  List<Map<String, dynamic>> get _projects => widget
      .snapshot()
      .projects
      .where((p) => const ['draft', 'imported'].contains(p['status']))
      .toList();
  List<BranchExpiryEntry> get _entries =>
      widget.snapshot().entries.where((e) => e.sessionId == _project).toList()
        ..sort(
          (a, b) => '${b.data['updated_at'] ?? b.id}'.compareTo(
            '${a.data['updated_at'] ?? a.id}',
          ),
        );
  @override
  void initState() {
    super.initState();
    _project = _projects.any((p) => p['id'] == widget.initialProjectId)
        ? widget.initialProjectId
        : _projects.firstOrNull?['id']?.toString();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(
      const AssetImage('assets/images/near_expiry_scanner_empty.png'),
      context,
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_blocked) return;
    final recoveryEpoch =
        widget.repository is SupabaseBranchNearExpiryRepository
        ? (widget.repository as SupabaseBranchNearExpiryRepository)
              .recoveredSaveEpoch
        : 0;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(
          () => _actionError = error is StateError
              ? error.message.toString()
              : 'Could not complete this action. Please retry.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (widget.repository is SupabaseBranchNearExpiryRepository &&
              (widget.repository as SupabaseBranchNearExpiryRepository)
                      .recoveredSaveEpoch !=
                  recoveryEpoch) {
            _formKey = GlobalKey();
          }
          if (!_projects.any((p) => p['id'] == _project)) {
            _project = _projects.firstOrNull?['id']?.toString();
            _query = '';
            _search.clear();
            _lastSavedId = null;
          }
        });
      }
    }
  }

  Future<void> _newProject() => _run(() async {
    final createdId = await widget.onNewProject();
    if (!mounted) return;
    final added = _projects.where((p) => p['id'] == createdId).firstOrNull;
    if (added != null) setState(() => _project = '${added['id']}');
  });
  Future<void> _export() => _run(() async {
    if (widget.repository case SupabaseBranchNearExpiryRepository source) {
      await StoreBranchIdentityRegistry.load(source.client);
    }
    final products = await widget.repository.catalog();
    if (mounted) setState(() => _products = products);
    final rows = branchExpiryCountExportRows(
      widget.branchName,
      _entries,
      products: products,
    );
    await saveStockExcel(
      rows,
      'near_expiry_count_${DateFormat('yyyy_MM').format(widget.snapshot().month)}_$_project.xlsx',
    );
  });

  void _selectProject(String? value) => setState(() {
    _project = value;
    _query = '';
    _search.clear();
    _lastSavedId = null;
  });

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot();
    final entries = BranchExpiryUnitSummary.group(_entries, _products);
    final compact = MediaQuery.sizeOf(context).width < 680;
    final filtered = entries
        .where(
          (e) =>
              _query.isEmpty ||
              '${e.first.itemName} ${e.first.itemCode} ${e.entries.map((row) => row.barcode).join(' ')}'
                  .toLowerCase()
                  .contains(_query),
        )
        .toList();
    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: ColorScheme.fromSeed(seedColor: CountUi.accent),
        scaffoldBackgroundColor: CountUi.background,
        textTheme: Theme.of(context).textTheme.apply(
          fontFamily: 'Roboto',
          bodyColor: CountUi.ink,
          displayColor: CountUi.ink,
        ),
      ),
      child: PopScope(
        canPop: !_blocked,
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            foregroundColor: CountUi.ink,
            elevation: 0,
            toolbarHeight: compact ? 68 : 88,
            leadingWidth: compact ? 44 : 64,
            titleSpacing: compact ? 0 : 8,
            flexibleSpace: const CustomPaint(
              painter: ExpiryDashboardWaves(header: true),
              child: SizedBox.expand(),
            ),
            leading: Center(
              child: IconButton(
                tooltip: 'Back to monthly review',
                onPressed: _blocked ? null : () => Navigator.pop(context),
                style: IconButton.styleFrom(
                  foregroundColor: CountUi.ink,
                  backgroundColor: Colors.white.withValues(alpha: .86),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
              ),
            ),
            title: Row(
              children: [
                if (!compact) ...[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF62C5EF), CountUi.accent],
                      ),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.qr_code_scanner_rounded,
                      color: Colors.white,
                      size: 23,
                    ),
                  ),
                  const SizedBox(width: 13),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Near Expiry',
                        style: TextStyle(
                          color: CountUi.ink,
                          fontSize: compact ? 22 : 26,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.6,
                        ),
                      ),
                      const Text(
                        'Branch inventory',
                        style: TextStyle(
                          color: CountUi.muted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              if (MediaQuery.sizeOf(context).width > 1050)
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(right: 22),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .82),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFD4E5F1)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.storefront_outlined,
                          color: CountUi.primaryDeep,
                          size: 18,
                        ),
                        const SizedBox(width: 9),
                        ValueListenableBuilder<Map<String, String>>(
                          valueListenable: StoreBranchIdentityRegistry.groups,
                          builder: (_, _, _) => ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 240),
                            child: Text(
                              StoreBranchIdentityRegistry.displayName(
                                widget.branchName,
                              ),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: CountUi.ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (compact) ...[
                IconButton(
                  tooltip: _hasPendingSave ? 'Check last save' : 'Upload',
                  onPressed: _blocked ? null : () => _run(widget.onRefresh),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 21),
                ),
                IconButton(
                  tooltip: 'Download Near Check products',
                  onPressed: _blocked || entries.isEmpty ? null : _export,
                  style: IconButton.styleFrom(
                    disabledForegroundColor: const Color(0xFF8199AA),
                  ),
                  icon: const Icon(Icons.file_download_outlined, size: 21),
                ),
              ] else ...[
                OutlinedButton.icon(
                  onPressed: _blocked ? null : () => _run(widget.onRefresh),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: CountUi.ink,
                    backgroundColor: Colors.white.withValues(alpha: .82),
                    disabledForegroundColor: const Color(0xFF8199AA),
                    side: const BorderSide(color: Color(0xFFC6DDEC)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 18,
                    ),
                  ),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                  label: Text(
                    _hasPendingSave ? 'Check last save' : 'Upload',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: _blocked || entries.isEmpty ? null : _export,
                  style: FilledButton.styleFrom(
                    backgroundColor: CountUi.accent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFFB7DDEC),
                    disabledForegroundColor: Colors.white70,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 18,
                    ),
                  ),
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text(
                    'Export',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              SizedBox(width: compact ? 8 : 24),
            ],
          ),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 1180;
                final padding = wide ? 22.0 : (compact ? 12.0 : 20.0);
                if (wide) {
                  return Padding(
                    padding: EdgeInsets.all(padding),
                    child: Row(
                      textDirection: TextDirection.rtl,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: CustomScrollView(
                            key: const ValueKey('expiry-count-page-scroll'),
                            slivers: [
                              SliverToBoxAdapter(child: _entryPanel(snapshot)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        SizedBox(
                          width: (constraints.maxWidth * .28)
                              .clamp(430.0, 540.0)
                              .toDouble(),
                          child: Container(
                            key: const ValueKey('expiry-count-table'),
                            clipBehavior: Clip.antiAlias,
                            decoration: CountUi.card().copyWith(
                              color: CountUi.panel,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _listHeader(entries, true),
                                const Divider(height: 1, color: CountUi.line),
                                Expanded(
                                  child: filtered.isEmpty
                                      ? Center(child: _empty(entries.isEmpty))
                                      : ListView.builder(
                                          key: const ValueKey(
                                            'expiry-counted-items-scroll',
                                          ),
                                          itemCount: filtered.length,
                                          itemBuilder: (_, i) => _entry(
                                            filtered[i],
                                            snapshot.confirmed,
                                            true,
                                          ),
                                        ),
                                ),
                                _tableFooter(entries.length),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return CustomScrollView(
                  key: const ValueKey('expiry-count-page-scroll'),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        padding,
                        padding,
                        padding,
                        16,
                      ),
                      sliver: SliverToBoxAdapter(child: _entryPanel(snapshot)),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: padding),
                      sliver: SliverToBoxAdapter(
                        child: Container(
                          decoration: CountUi.card(),
                          child: _listHeader(entries, compact),
                        ),
                      ),
                    ),
                    if (filtered.isEmpty)
                      SliverPadding(
                        padding: EdgeInsets.all(padding),
                        sliver: SliverToBoxAdapter(
                          child: _empty(entries.isEmpty),
                        ),
                      ),
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: padding),
                      sliver: SliverList.builder(
                        itemCount: filtered.length,
                        itemBuilder: (_, i) =>
                            _entry(filtered[i], snapshot.confirmed, compact),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _entryPanel(BranchExpirySnapshot snapshot) => Container(
    key: const ValueKey('expiry-count-entry-panel'),
    decoration: CountUi.card(),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (_, constraints) {
            final merged = constraints.maxWidth >= 930;
            if (merged) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(30, 20, 30, 18),
                child: Row(
                  children: [
                    SizedBox(
                      width: 290,
                      child: _entryTitle(snapshot, showStatus: false),
                    ),
                    const SizedBox(width: 26),
                    Expanded(child: _projectBar(snapshot, false)),
                    const SizedBox(width: 16),
                    _countStatus(snapshot),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(30, 20, 30, 18),
                  child: _entryTitle(snapshot, showStatus: true),
                ),
                Container(
                  color: const Color(0xFFF2F9FE),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 30,
                    vertical: 18,
                  ),
                  child: _projectBar(snapshot, constraints.maxWidth < 700),
                ),
              ],
            );
          },
        ),
        const Divider(height: 1, color: CountUi.line),
        Padding(
          padding: const EdgeInsets.fromLTRB(30, 22, 30, 26),
          child: BranchExpiryCountForm(
            key: _formKey,
            repository: widget.repository,
            projectId: _project,
            savedEntries: _entries,
            onProductsLoaded: (products) =>
                setState(() => _products = products),
            countMonth: snapshot.month,
            allowedExpiryMonths: widget.expiryPolicy().optionsFor(
              _project ?? '',
            ),
            readOnly: snapshot.confirmed || _hasPendingSave,
            onSave: widget.onSave,
            onSaved: () {
              if (mounted) {
                setState(() => _lastSavedId = _entries.firstOrNull?.id);
              }
            },
            onSaving: (value) {
              if (mounted) setState(() => _saving = value);
            },
            errorMessage: widget.errorMessage,
          ),
        ),
      ],
    ),
  );

  Widget _entryTitle(
    BranchExpirySnapshot snapshot, {
    required bool showStatus,
  }) => Row(
    children: [
      Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFE1F6FF), Color(0xFFBCEBFF)],
          ),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Icon(
          Icons.add_box_outlined,
          color: CountUi.primaryDeep,
          size: 24,
        ),
      ),
      const SizedBox(width: 13),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: const [
            Text(
              'Add a Near Check',
              style: TextStyle(
                color: CountUi.ink,
                fontSize: 27,
                fontWeight: FontWeight.w700,
                letterSpacing: -.5,
              ),
            ),
            SizedBox(height: 3),
            Text(
              'Scan a product, then enter the Near Check quantity.',
              style: TextStyle(color: CountUi.muted, fontSize: 14),
            ),
          ],
        ),
      ),
      if (showStatus && MediaQuery.sizeOf(context).width >= 680) ...[
        const SizedBox(width: 12),
        _countStatus(snapshot),
      ],
    ],
  );

  Widget _tableFooter(int count) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    decoration: const BoxDecoration(
      color: Color(0xFFF8FCFF),
      border: Border(top: BorderSide(color: Color(0xFFDCEAF4))),
    ),
    child: Row(
      children: [
        Text(
          '$count saved ${count == 1 ? 'entry' : 'entries'}',
          style: const TextStyle(
            fontSize: 12,
            color: CountUi.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const Spacer(),
        const Icon(Icons.cloud_done_outlined, size: 16, color: CountUi.green),
        const SizedBox(width: 7),
        const Text(
          'APG Scanner',
          style: TextStyle(fontSize: 12, color: CountUi.muted),
        ),
      ],
    ),
  );

  Widget _countStatus(BranchExpirySnapshot snapshot) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: const Color(0xFFE4F8ED),
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: const Color(0xFFBDE9CE)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          snapshot.confirmed ? Icons.lock_outline_rounded : Icons.circle,
          color: CountUi.green,
          size: snapshot.confirmed ? 14 : 6,
        ),
        const SizedBox(width: 6),
        Text(
          snapshot.confirmed ? 'Confirmed' : 'Near Check open',
          style: const TextStyle(
            color: CountUi.green,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _projectBar(BranchExpirySnapshot snapshot, bool compact) {
    final picker = DropdownButtonFormField<String>(
      key: ValueKey('count-project:$_project'),
      initialValue: _project,
      isExpanded: true,
      decoration:
          CountUi.input(
            'Select project',
            label: 'Project',
            prefix: const Icon(
              Icons.folder_open_rounded,
              size: 18,
              color: CountUi.accent,
            ),
          ).copyWith(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 11,
            ),
          ),
      items: _projects
          .map(
            (p) => DropdownMenuItem(
              value: '${p['id']}',
              child: Text(
                '${p['name']}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          )
          .toList(),
      onChanged: _blocked || snapshot.confirmed ? null : _selectProject,
    );
    final project = Row(
      children: [
        Expanded(child: picker),
        const SizedBox(width: 6),
        IconButton(
          tooltip: 'New project',
          onPressed: _blocked || snapshot.confirmed ? null : _newProject,
          style: IconButton.styleFrom(
            backgroundColor: CountUi.accent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          icon: const Icon(Icons.create_new_folder_outlined, size: 20),
        ),
      ],
    );
    final period = Container(
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: CountUi.fieldLine),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.calendar_month_outlined,
            size: 22,
            color: CountUi.ink,
          ),
          const SizedBox(width: 10),
          Text(
            DateFormat('MMMM yyyy').format(snapshot.month),
            style: const TextStyle(
              color: CountUi.ink,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
    final branch = ValueListenableBuilder<Map<String, String>>(
      valueListenable: StoreBranchIdentityRegistry.groups,
      builder: (_, _, _) => Text(
        StoreBranchIdentityRegistry.displayName(widget.branchName),
        style: const TextStyle(
          color: CountUi.muted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              project,
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  period,
                  if (MediaQuery.sizeOf(context).width < 680)
                    _countStatus(snapshot),
                  if (MediaQuery.sizeOf(context).width <= 1050) branch,
                ],
              ),
            ],
          )
        : Row(
            children: [
              Expanded(child: project),
              const SizedBox(width: 22),
              period,
              const SizedBox(width: 20),
              if (MediaQuery.sizeOf(context).width <= 1050) branch,
            ],
          );
  }

  Widget _listHeader(List<BranchExpiryUnitSummary> entries, bool compact) {
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: CountUi.soft,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(
            Icons.playlist_add_check_rounded,
            color: CountUi.navy,
            size: 22,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'Scanned products',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -.5,
            color: CountUi.ink,
          ),
        ),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: CountUi.navy,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '${entries.length}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
        ),
      ],
    );
    final search = TextField(
      key: const ValueKey('expiry-search-scanned'),
      controller: _search,
      decoration:
          CountUi.input(
            'Search Scanned Products',
            prefix: const Icon(
              Icons.search_rounded,
              color: CountUi.muted,
              size: 20,
            ),
            suffix: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear scanned search',
                    onPressed: () {
                      _search.clear();
                      setState(() => _query = '');
                    },
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
          ).copyWith(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
      onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(17)),
            border: Border(bottom: BorderSide(color: CountUi.line)),
          ),
          child: LayoutBuilder(
            builder: (_, constraints) {
              if (constraints.maxWidth >= 640) {
                return Row(
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: 16),
                    SizedBox(width: 300, child: search),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [title, const SizedBox(height: 16), search],
              );
            },
          ),
        ),
        if (!compact)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            color: CountUi.soft,
            child: const Row(
              children: [
                Expanded(child: _CountColumnLabel('PRODUCT / ITEM CODE')),
                SizedBox(
                  width: 110,
                  child: _CountColumnLabel('NEAR CHECK QTY'),
                ),
                SizedBox(width: 120, child: _CountColumnLabel('EXPIRY MONTH')),
                SizedBox(width: 96, child: _CountColumnLabel('ACTIONS')),
              ],
            ),
          ),
        if (_actionError != null || widget.errorMessage() != null)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              _actionError ?? widget.errorMessage()!,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget _empty(bool noEntries) => SizedBox(
    width: double.infinity,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 250,
            height: 190,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const RadialGradient(
                colors: [Color(0xFFF3FCFF), Color(0x00DFF4FF)],
              ),
            ),
            child: noEntries
                ? Image.asset(
                    'assets/images/near_expiry_scanner_empty.png',
                    fit: BoxFit.contain,
                  )
                : Icon(
                    Icons.search_off_rounded,
                    size: 72,
                    color: CountUi.primaryDeep,
                  ),
          ),
          const SizedBox(height: 24),
          Text(
            noEntries
                ? 'No scanned products yet.'
                : 'No matching scanned products.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: CountUi.ink,
            ),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 330),
            child: Text(
              noEntries
                  ? 'Scan a barcode or choose a product. Your approved Near Check entries will appear in this table.'
                  : 'Try another product name, code or barcode.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: CountUi.muted,
                height: 1.6,
              ),
            ),
          ),
          if (noEntries) ...[
            const SizedBox(height: 24),
            const Wrap(
              spacing: 16,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _CountEmptyStep('1', 'Scan'),
                _CountEmptyStep('2', 'Near Check'),
                _CountEmptyStep('3', 'Approve'),
              ],
            ),
          ],
        ],
      ),
    ),
  );

  Widget _entry(BranchExpiryUnitSummary summary, bool confirmed, bool compact) {
    final e = summary.first;
    final breakdown = summary.quantities.entries
        .map((entry) => '${ExpiryStyle.qty(entry.value)} ${entry.key}')
        .join(' + ');
    final total = summary.mainQuantity;
    final quantity = total == null
        ? breakdown
        : '${ExpiryStyle.qty(total)} ${summary.product!.unit}';
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!confirmed) ...[
          IconButton(
            tooltip: 'Edit Near Check entry',
            onPressed: _blocked ? null : () => _run(() => widget.onEdit(e)),
            icon: const Icon(Icons.edit_outlined, size: 18, color: CountUi.ink),
          ),
          IconButton(
            tooltip: 'Delete Near Check entry',
            onPressed: _blocked
                ? null
                : () => _run(
                    () => summary.entries.length == 1
                        ? widget.onDelete(e)
                        : widget.onDeleteUnits(summary.entries),
                  ),
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: Color(0xFFBD3E53),
            ),
          ),
        ] else
          const Icon(
            Icons.lock_outline_rounded,
            size: 16,
            color: CountUi.muted,
          ),
      ],
    );
    final product = Row(
      children: [
        if (!compact) ...[
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: CountUi.soft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.medication_outlined,
              size: 20,
              color: CountUi.blue,
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                e.itemName,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: CountUi.ink,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                e.itemCode,
                style: const TextStyle(
                  color: CountUi.muted,
                  fontSize: 12,
                  letterSpacing: .3,
                ),
              ),
              if (summary.quantities.length > 1 ||
                  (total != null &&
                      summary.quantities.keys.single !=
                          summary.product!.unit.toUpperCase())) ...[
                const SizedBox(height: 5),
                Text(
                  breakdown,
                  style: const TextStyle(color: CountUi.muted, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      margin: compact
          ? const EdgeInsets.fromLTRB(12, 12, 12, 0)
          : EdgeInsets.zero,
      padding: EdgeInsets.fromLTRB(compact ? 16 : 20, 16, 12, 16),
      decoration: BoxDecoration(
        color: summary.entries.any((row) => row.id == _lastSavedId)
            ? CountUi.soft
            : Colors.white,
        borderRadius: compact ? BorderRadius.circular(12) : null,
        border: compact
            ? Border.all(color: CountUi.line)
            : const Border(bottom: BorderSide(color: CountUi.line)),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                product,
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ExpiryBadge(quantity, color: CountUi.primaryDeep),
                          ExpiryBadge(
                            DateFormat('MM/yyyy').format(e.expiry),
                            color: CountUi.muted,
                            icon: Icons.calendar_month_outlined,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    actions,
                  ],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: product),
                const SizedBox(width: 18),
                SizedBox(
                  width: 110,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: CountUi.soft,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        quantity,
                        style: const TextStyle(
                          color: CountUi.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 120,
                  child: Row(
                    children: [
                      const Icon(
                        Icons.calendar_month_outlined,
                        size: 15,
                        color: CountUi.blue,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        DateFormat('MM/yyyy').format(e.expiry),
                        style: const TextStyle(
                          color: CountUi.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 96, child: actions),
              ],
            ),
    );
  }
}

class _CountColumnLabel extends StatelessWidget {
  final String text;
  const _CountColumnLabel(this.text);
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      color: CountUi.muted,
      fontSize: 10,
      fontWeight: FontWeight.w800,
      letterSpacing: .7,
    ),
  );
}

class _CountEmptyStep extends StatelessWidget {
  final String number, label;
  const _CountEmptyStep(this.number, this.label);
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFEAF0FA),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          number,
          style: const TextStyle(
            color: CountUi.muted,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: const TextStyle(
          color: CountUi.muted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}
