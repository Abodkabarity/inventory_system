import 'finish_sections_dialog.dart';
import 'disconnect_device_button.dart';
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'stock_import_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/dashboard_theme.dart';
import 'picking_monitor_controller.dart';
import 'picking_monitor_models.dart';
import 'picking_monitor_repository.dart';
import 'picking_branch_dialog.dart';
import 'picking_excel_save.dart';
import 'picking_export_folders.dart';
import 'picking_transfer_workbook.dart';
import 'transfer_export_row.dart';
import 'picking_depth_surface.dart';
import 'picking_work_cycle.dart';
import 'picking_time_report.dart';
import 'picking_issues_report.dart';
import 'picking_batch_issues_report.dart';
import 'picking_order_summary.dart';

const pickingPalette = DashboardPalette(
  header: [Color(0xff302044), Color(0xff634081), Color(0xff211a38)],
  accent: Color(0xff7354bd),
  wave: Color(0xffb48ed6),
  edge: Color(0xffe3ceff),
  glow: Color(0xffcc9fff),
  surface: Color(0xfff1f3fa),
  border: Color(0xffe4d9ee),
);
String preparationLabel(PreparationStatus s) => switch (s) {
  PreparationStatus.completed => 'Completed',
  PreparationStatus.waitingForScan => 'Waiting for scanning',
  PreparationStatus.scanning => 'Scanning in progress',
  PreparationStatus.reviewRequired => 'Review required',
  PreparationStatus.partiallyCompleted => 'Partially completed',
  PreparationStatus.finished => 'Completed & Exported',
  PreparationStatus.partial => 'Partial preparation',
  PreparationStatus.working => 'Preparing',
  PreparationStatus.paused => 'Paused',
  PreparationStatus.openedOnly => 'Opened only',
  PreparationStatus.notStarted => 'Not started',
};
Color preparationColor(PreparationStatus s) => switch (s) {
  PreparationStatus.completed => const Color(0xff218354),
  PreparationStatus.waitingForScan => const Color(0xffb77712),
  PreparationStatus.scanning => const Color(0xff7354bd),
  PreparationStatus.reviewRequired => const Color(0xffb45309),
  PreparationStatus.partiallyCompleted => const Color(0xff16858a),
  PreparationStatus.finished => const Color(0xff60798c),
  PreparationStatus.partial => const Color(0xffb77712),
  PreparationStatus.working => const Color(0xff286ed1),
  PreparationStatus.paused => const Color(0xff697587),
  PreparationStatus.openedOnly => const Color(0xff4a89a4),
  PreparationStatus.notStarted => const Color(0xff8866aa),
};

class PickingBadge extends StatelessWidget {
  final String text;
  final Color color;
  const PickingBadge(this.text, this.color, {super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: .22)),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

void pickingNotice(BuildContext context, String text, {bool error = false}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.clearSnackBars();
  messenger.removeCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 5),
      backgroundColor: error
          ? const Color(0xffb3261e)
          : const Color(0xff24764e),
      content: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
    ),
  );
}

String pickingError(Object e) => e is ExportFolderException
    ? e.message
    : e is PostgrestException &&
          (e.code == 'PT409' || e.code == '22023' || e.code == '42501')
    ? e.message
    : e is TimeoutException
    ? 'Connection timed out. Refresh saved results before trying again.'
    : 'Could not complete this request. Check your connection and refresh.';

Future<void> _importStock(
  BuildContext context,
  PickingMonitorController controller,
) async {
  final repo = controller.repository;
  if (repo is! StockImportRepository) return;
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        StockImportDialog(repository: repo as StockImportRepository),
  );
  if (saved != true || controller.disposed) return;
  if (context.mounted) pickingNotice(context, 'Stock updated successfully.');
  await controller.refresh();
}

class PickingMonitorPage extends StatefulWidget {
  final String runDate;
  final PickingMonitorRepository? repository;
  final DateTime Function()? clock;
  final PickingExportFolders? exportFolders;
  const PickingMonitorPage({
    super.key,
    required this.runDate,
    this.repository,
    this.clock,
    this.exportFolders,
  });
  @override
  State<PickingMonitorPage> createState() => _PickingMonitorPageState();
}

class _PickingMonitorPageState extends State<PickingMonitorPage>
    with WidgetsBindingObserver {
  late final PickingMonitorController controller;
  PickingExportFolders get folders =>
      widget.exportFolders ?? PickingExportFolders.shared;
  final search = TextEditingController();
  PreparationStatus? filter;
  bool _exportingTimes = false, _exportingIssues = false;
  bool _exportingBatches = false;
  Timer? _cycleTimer;
  bool _followCurrent = true, _reviewOpen = false;
  OrderAlert? _alert;
  DateTime get _instant => (widget.clock ?? DateTime.now)();
  PickingWorkCycle get _cycle => PickingWorkCycle.at(_instant);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(folders.load());
    controller = PickingMonitorController(
      widget.repository ??
          SupabasePickingMonitorRepository(Supabase.instance.client),
    );
    unawaited(controller.start(_cycle.orderDate));
    _armCycle();
  }

  void _armCycle() {
    _cycleTimer?.cancel();
    _cycleTimer = Timer(
      _cycle.endUtc.difference(_instant.toUtc()) +
          const Duration(milliseconds: 50),
      _syncCycle,
    );
  }

  void _syncCycle() {
    if (!mounted) return;
    _armCycle();
    if (!_followCurrent || controller.date == _cycle.orderDate || _reviewOpen) {
      return;
    }
    unawaited(controller.start(_cycle.orderDate));
  }

  Future<void> _openBranch(MonitorBranch branch) async {
    _reviewOpen = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => PickingBranchDialog(
          branchName: branch.branch,
          controller: controller,
          exportFolders: folders,
          initialVerificationCategory: branch.scanReviews.firstOrNull?.category,
        ),
      );
    } finally {
      _reviewOpen = false;
      if (mounted) _syncCycle();
    }
  }

  Future<void> _exportTimeReport() async {
    if (_exportingTimes || controller.loading || controller.lastSync == null) {
      return;
    }
    setState(() => _exportingTimes = true);
    final date = controller.date;
    final branches = List<MonitorBranch>.of(controller.branches);
    final asOf = controller.lastSync!;
    try {
      final bytes = buildPickingTimeReport(
        orderDate: date,
        branches: branches,
        asOf: asOf,
      );
      final saved = await savePickingExcel(
        bytes,
        'Preparation_Scanning_Times_$date.xlsx',
      );
      if (mounted && saved) pickingNotice(context, 'Time report downloaded.');
    } catch (_) {
      if (mounted) {
        pickingNotice(
          context,
          'Could not download the time report. Please try again.',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _exportingTimes = false);
    }
  }

  Future<void> _exportIssuesReport() async {
    final repository = controller.repository;
    if (_exportingIssues || repository is! PickingIssuesReportRepository) {
      return;
    }
    final date = controller.date;
    setState(() => _exportingIssues = true);
    try {
      final result = await (repository as PickingIssuesReportRepository)
          .issuesReport(date);
      if (!mounted || date != controller.date) return;
      final rows = List<Map<String, dynamic>>.from(result['rows'] as List);
      final bytes = buildPickingIssuesReport(orderDate: date, rows: rows);
      final saved = await savePickingExcel(
        bytes,
        'Preparation_Issues_$date.xlsx',
      );
      if (mounted && saved) {
        pickingNotice(context, 'Preparation issues report downloaded.');
      }
    } catch (e) {
      if (mounted) pickingNotice(context, pickingError(e), error: true);
    } finally {
      if (mounted) setState(() => _exportingIssues = false);
    }
  }

  Future<void> _exportBatchIssuesReport() async {
    if (_exportingBatches) return;
    final date = controller.date;
    setState(() => _exportingBatches = true);
    try {
      final result =
          await (controller.repository as PickingBatchIssuesReportRepository)
              .batchIssuesReport(date);
      if (!mounted || date != controller.date) return;
      final rows = List<Map<String, dynamic>>.from(result['rows'] as List);
      final bytes = buildPickingBatchIssuesReport(orderDate: date, rows: rows);
      final saved = await savePickingExcel(bytes, 'Batch_Issues_$date.xlsx');
      if (mounted && saved) {
        pickingNotice(context, 'Batch issues report downloaded.');
      }
    } catch (e) {
      if (mounted) pickingNotice(context, pickingError(e), error: true);
    } finally {
      if (mounted) setState(() => _exportingBatches = false);
    }
  }

  Widget _reportToolbar() => Container(
    key: const ValueKey('preparation-report-toolbar'),
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xffdfe4ef)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x05634081),
          blurRadius: 12,
          offset: Offset(0, 4),
        ),
      ],
    ),
    child: LayoutBuilder(
      builder: (context, size) {
        final showStock =
            kIsWeb && controller.repository is StockImportRepository;
        final wide =
            size.maxWidth >=
                ((showStock
                        ? 1320
                        : folders.isWeb
                        ? 1050
                        : 850) +
                    (controller.repository is PickingBatchIssuesReportRepository
                        ? 260
                        : 0)) &&
            MediaQuery.textScalerOf(context).scale(14) <= 14;
        final searchBox = SelectionContainer.disabled(
          child: TextField(
            controller: search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search branch or preparer',
              hintStyle: const TextStyle(
                fontSize: 14,
                color: Color(0xff7b8498),
              ),
              prefixIcon: const Icon(
                Icons.search_rounded,
                color: Color(0xff7354bd),
                size: 22,
              ),
              filled: true,
              fillColor: const Color(0xfff5f6fb),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: const BorderSide(color: Color(0xffe5e8f1)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: const BorderSide(color: Color(0xffe5e8f1)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide(
                  color: pickingPalette.accent,
                  width: 1.5,
                ),
              ),
            ),
          ),
        );
        final actions = <Widget>[
          if (folders.isWeb) ExportFolderButton(folders: folders),
          if (showStock)
            SelectionContainer.disabled(
              child: OutlinedButton.icon(
                key: const ValueKey('import-stock'),
                onPressed: () => _importStock(context, controller),
                icon: const Icon(Icons.upload_file_rounded, size: 21),
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xff086873),
                  side: const BorderSide(color: Color(0xff9acccb)),
                  minimumSize: const Size(0, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                label: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Import STK Ledger Batch',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (controller.stockUpdatedAt case final t?)
                      Text(
                        'Updated ${stockTime(t)} UAE',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xff476366),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          SelectionContainer.disabled(
            child: FilledButton.icon(
              key: const ValueKey('export-time-report'),
              onPressed:
                  _exportingTimes ||
                      controller.loading ||
                      controller.branches.isEmpty
                  ? null
                  : _exportTimeReport,
              style: FilledButton.styleFrom(
                backgroundColor: pickingPalette.accent,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 18),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
                textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              icon: const Icon(Icons.timer_outlined, size: 20),
              label: Text(
                _exportingTimes ? 'Exporting...' : 'Export time report',
              ),
            ),
          ),
          if (controller.repository is PickingIssuesReportRepository)
            SelectionContainer.disabled(
              child: OutlinedButton.icon(
                key: const ValueKey('export-issues-report'),
                onPressed:
                    _exportingIssues ||
                        controller.loading ||
                        controller.branches.isEmpty
                    ? null
                    : _exportIssuesReport,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xff513a76),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xffcec3e5)),
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                  textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: const Icon(Icons.fact_check_outlined, size: 20),
                label: Text(
                  _exportingIssues ? 'Exporting...' : 'Export issues report',
                ),
              ),
            ),
          if (controller.repository is PickingBatchIssuesReportRepository)
            SelectionContainer.disabled(
              child: OutlinedButton.icon(
                key: const ValueKey('export-batch-issues-report'),
                onPressed:
                    _exportingBatches ||
                        controller.loading ||
                        controller.branches.isEmpty
                    ? null
                    : _exportBatchIssuesReport,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.black,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xffcec3e5)),
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                  textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: const Icon(Icons.inventory_2_outlined, size: 20),
                label: Text(
                  _exportingBatches
                      ? 'Exporting...'
                      : 'Export batch issues report',
                ),
              ),
            ),
        ];
        if (wide) {
          return Row(
            children: [
              Expanded(flex: 5, child: searchBox),
              const Spacer(),
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                actions[i],
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            searchBox,
            const SizedBox(height: 10),
            if (folders.isWeb)
              Wrap(spacing: 10, runSpacing: 8, children: actions)
            else
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                actions[i],
              ],
          ],
        );
      },
    ),
  );

  @override
  void didUpdateWidget(covariant PickingMonitorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runDate != widget.runDate) _syncCycle();
  }

  Widget _headerMetadata() => Container(
    key: const ValueKey('picking-header-metadata'),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(17),
      border: Border.all(color: Colors.white.withValues(alpha: .16)),
    ),
    child: Wrap(
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SelectionContainer.disabled(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.black,
              backgroundColor: Colors.white,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              side: BorderSide.none,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.calendar_month_outlined, size: 18),
            label: Text(controller.date),
            onPressed: () async {
              final selected = await showDatePicker(
                context: context,
                initialDate:
                    DateTime.tryParse(controller.date) ?? DateTime.now(),
                firstDate: DateTime(2025),
                lastDate: DateTime.now().add(const Duration(days: 1)),
              );
              if (selected != null && mounted) {
                final date = DateFormat('yyyy-MM-dd').format(selected);
                _followCurrent = date == _cycle.orderDate;
                unawaited(controller.start(date));
              }
            },
          ),
        ),
        Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: controller.connected
                ? const Color(0xffe8f8ef)
                : const Color(0xfffff1e6),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.circle,
                size: 7,
                color: controller.connected
                    ? const Color(0xff18a55e)
                    : const Color(0xffb77712),
              ),
              const SizedBox(width: 7),
              Text(
                controller.connected ? 'Live updates' : 'Reconnecting',
                style: TextStyle(
                  color: controller.connected
                      ? const Color(0xff166534)
                      : const Color(0xff995300),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        if (controller.lastSync != null)
          SizedBox(
            height: MediaQuery.textScalerOf(
              context,
            ).scale(40).clamp(40.0, double.infinity).toDouble(),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Last updated',
                  style: TextStyle(color: Colors.white70, fontSize: 10),
                ),
                const SizedBox(height: 3),
                Text(
                  DateFormat('HH:mm:ss').format(controller.lastSync!),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        SelectionContainer.disabled(
          child: IconButton(
            tooltip: 'Refresh preparation',
            onPressed: controller.loading ? null : controller.refresh,
            style: IconButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white54,
              backgroundColor: Colors.white.withValues(alpha: .10),
              minimumSize: const Size(40, 40),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 22),
          ),
        ),
      ],
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cycleTimer?.cancel();
    search.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncCycle();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _cycleTimer?.cancel();
    }
    controller.foreground(state == AppLifecycleState.resumed);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => SelectionArea(
      child: Scaffold(
        backgroundColor: pickingPalette.surface,
        body: LayoutBuilder(
          builder: (context, box) {
            final narrow = box.maxWidth < 700;
            final metricColumns = box.maxWidth >= 1250
                ? 5
                : box.maxWidth >= 700
                ? 3
                : 2;
            final term = search.text.trim().toLowerCase();
            final filtered = controller.branches
                .where(
                  (b) =>
                      (filter == null || b.status == filter) &&
                      (_alert != OrderAlert.reviews ||
                          b.scanReviews.isNotEmpty) &&
                      (_alert != OrderAlert.disconnected || b.disconnected) &&
                      (term.isEmpty ||
                          '${b.displayName} ${b.sections.expand((s) => s.names).join(' ')}'
                              .toLowerCase()
                              .contains(term)),
                )
                .toList();
            final rows = [
              ...filtered.where((b) => !b.finished && b.scanningCompleted),
              ...filtered.where(
                (b) =>
                    !b.finished &&
                    !b.scanningCompleted &&
                    b.nonempty.any(
                      (s) =>
                          s.completed && s.verification['phase'] == 'completed',
                    ),
              ),
              ...filtered.where(
                (b) =>
                    !b.finished &&
                    !b.scanningCompleted &&
                    !b.nonempty.any(
                      (s) =>
                          s.completed && s.verification['phase'] == 'completed',
                    ),
              ),
              ...filtered.where((b) => b.finished),
            ];
            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      DashboardWaveHeader(
                        palette: pickingPalette,
                        child: Padding(
                          padding: EdgeInsets.all(narrow ? 20 : 28),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(
                                        alpha: .13,
                                      ),
                                      borderRadius: BorderRadius.circular(19),
                                    ),
                                    child: const Icon(
                                      Icons.qr_code_scanner_rounded,
                                      color: Colors.white,
                                      size: 30,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'ORDER PREPARATION',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Colors.white70,
                                            letterSpacing: 1.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          'Preparation monitor',
                                          style: TextStyle(
                                            fontSize: narrow ? 23 : 29,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        const Text(
                                          'Follow each branch. Review uploaded Qty. Download the Transfer Excel.',
                                          style: TextStyle(
                                            color: Colors.white70,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (box.maxWidth >= 1100) ...[
                                    _headerMetadata(),
                                    const SizedBox(width: 12),
                                  ],
                                ],
                              ),
                              if (box.maxWidth < 1100) ...[
                                const SizedBox(height: 16),
                                _headerMetadata(),
                              ],
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          narrow ? 16 : 24,
                          18,
                          narrow ? 16 : 24,
                          10,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 14,
                              runSpacing: 14,
                              children:
                                  <PreparationStatus?>[
                                    null,
                                    PreparationStatus.notStarted,
                                    PreparationStatus.working,
                                    PreparationStatus.partial,
                                    PreparationStatus.waitingForScan,
                                    PreparationStatus.scanning,
                                    PreparationStatus.reviewRequired,
                                    PreparationStatus.partiallyCompleted,
                                    PreparationStatus.completed,
                                    PreparationStatus.finished,
                                  ].map((s) {
                                    final c = s == null
                                        ? pickingPalette.accent
                                        : preparationColor(s);
                                    return SizedBox(
                                      width:
                                          (box.maxWidth -
                                              (narrow ? 32 : 48) -
                                              14 * (metricColumns - 1)) /
                                          metricColumns,
                                      height: MediaQuery.textScalerOf(context)
                                          .scale(100)
                                          .clamp(100.0, double.infinity)
                                          .toDouble(),
                                      child: PickingDepthSurface(
                                        color: c,
                                        radius: 17,
                                        depth: 6,
                                        animate: false,
                                        child: DashboardMetricCard(
                                          id: s?.name ?? 'all',
                                          title: s == null
                                              ? 'All Branches'
                                              : preparationLabel(s),
                                          count: s == null
                                              ? controller.branches.length
                                              : controller.branches
                                                    .where((b) => b.status == s)
                                                    .length,
                                          icon: switch (s) {
                                            null => Icons.storefront_outlined,
                                            PreparationStatus.completed =>
                                              Icons.task_alt,
                                            PreparationStatus.finished =>
                                              Icons.done_all,
                                            PreparationStatus.scanning =>
                                              Icons.qr_code_scanner,
                                            PreparationStatus.reviewRequired =>
                                              Icons.fact_check_outlined,
                                            PreparationStatus
                                                .partiallyCompleted =>
                                              Icons.donut_large_outlined,
                                            PreparationStatus.partial =>
                                              Icons.pie_chart_outline,
                                            PreparationStatus.working =>
                                              Icons.inventory_2_outlined,
                                            _ => Icons.hourglass_empty,
                                          },
                                          color: c,
                                          background: [
                                            Colors.white,
                                            Color.lerp(c, Colors.white, .88)!,
                                          ],
                                          small: true,
                                          selected:
                                              filter == s && _alert == null,
                                          onTap: () => setState(() {
                                            filter = filter == s ? null : s;
                                            _alert = null;
                                            if (s == null) search.clear();
                                          }),
                                          keyPrefix: 'picking-metric',
                                        ),
                                      ),
                                    );
                                  }).toList(),
                            ),
                            const SizedBox(height: 18),
                            _reportToolbar(),
                            PickingOrderSummary(
                              reviewCount: controller.branches
                                  .expand((b) => b.scanReviews)
                                  .length,
                              disconnected: [
                                for (final branch in controller.branches)
                                  if (branch.disconnected)
                                    "${branch.displayName} · ${branch.sections.where((s) => s.disconnected).map((s) => s.category).join(' & ')}",
                              ],
                              visibleCount: filtered.length,
                              totalCount: controller.branches.length,
                              cycle: PickingWorkCycle.forOrderDate(
                                controller.date,
                              ).label,
                              selected: _alert,
                              filterLabel: switch (_alert) {
                                OrderAlert.reviews => 'Scan reviews only',
                                OrderAlert.disconnected => 'Disconnected',
                                null =>
                                  filter == null
                                      ? null
                                      : preparationLabel(filter!),
                              },
                              filterColor: switch (_alert) {
                                OrderAlert.reviews => const Color(0xffb42331),
                                OrderAlert.disconnected => const Color(
                                  0xff995006,
                                ),
                                null =>
                                  filter == null
                                      ? pickingPalette.accent
                                      : preparationColor(filter!),
                              },
                              onSelect: (alert) => setState(() {
                                _alert = _alert == alert ? null : alert;
                                filter = null;
                                search.clear();
                              }),
                              onClear: () => setState(() {
                                _alert = null;
                                filter = null;
                              }),
                              onCurrentCycle: _followCurrent
                                  ? null
                                  : () {
                                      _followCurrent = true;
                                      _syncCycle();
                                    },
                            ),
                            if (controller.error.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        controller.error,
                                        style: const TextStyle(
                                          color: Color(0xffb3261e),
                                        ),
                                      ),
                                    ),
                                    SelectionContainer.disabled(
                                      child: TextButton(
                                        onPressed: controller.refresh,
                                        style: TextButton.styleFrom(
                                          foregroundColor: Colors.black,
                                        ),
                                        child: const Text('Retry'),
                                      ),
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
                if (controller.loading)
                  const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (rows.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(30),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.fact_check_outlined,
                              size: 48,
                              color: pickingPalette.accent,
                            ),
                            const SizedBox(height: 15),
                            Text(
                              controller.branches.isEmpty
                                  ? 'No submitted branch orders for this date.'
                                  : 'No branches match these filters.',
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      narrow ? 16 : 24,
                      6,
                      narrow ? 16 : 24,
                      28,
                    ),
                    sliver: SliverLayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.crossAxisExtent >= 1400
                            ? 3
                            : constraints.crossAxisExtent >= 850
                            ? 2
                            : 1;
                        // Size each visible row to its content rather than imposing
                        // the tallest session state on every branch.
                        return SliverList.builder(
                          itemCount: (rows.length + columns - 1) ~/ columns,
                          itemBuilder: (context, rowIndex) => Padding(
                            padding: const EdgeInsets.only(bottom: 23),
                            child: IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var col = 0; col < columns; col++) ...[
                                    if (col > 0) const SizedBox(width: 23),
                                    if (rowIndex * columns + col < rows.length)
                                      Expanded(
                                        child: _BranchCard(
                                          key: ValueKey(
                                            rows[rowIndex * columns + col]
                                                .branch,
                                          ),
                                          branch:
                                              rows[rowIndex * columns + col],
                                          controller: controller,
                                          exportFolders: folders,
                                          onReview: () => _openBranch(
                                            rows[rowIndex * columns + col],
                                          ),
                                        ),
                                      )
                                    else
                                      const Expanded(child: SizedBox.shrink()),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _BranchCard extends StatelessWidget {
  final MonitorBranch branch;
  final PickingMonitorController controller;
  final VoidCallback onReview;
  final PickingExportFolders exportFolders;
  const _BranchCard({
    super.key,
    required this.branch,
    required this.controller,
    required this.onReview,
    required this.exportFolders,
  });
  @override
  Widget build(BuildContext context) {
    final c = preparationColor(branch.status);
    return PickingDepthSurface(
      color: c,
      identity: branch.branch,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 17, 18, 10),
            child: Row(
              children: [
                PickingRaisedIcon(
                  color: c,
                  icon: Icons.storefront_rounded,
                  size: 42,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              branch.displayName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: Colors.black,
                                height: 1.2,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SelectionContainer.disabled(
                            child: FinishBranchButton(
                              branch: branch,
                              controller: controller,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      PickingBadge(preparationLabel(branch.status), c),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  children: [
                    PickingProgressRing(
                      done: branch.uploaded,
                      total: branch.required,
                      color: c,
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Preparation',
                      style: TextStyle(fontSize: 9, color: Color(0xff65758b)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 19),
            child: Row(
              children: [
                Text(
                  '${branch.uploaded}',
                  style: TextStyle(
                    fontSize: 23,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    color: c,
                  ),
                ),
                Text(
                  ' / ${branch.required} uploaded',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xff526079),
                  ),
                ),
                const Spacer(),
                if (branch.scanReviews.isNotEmpty)
                  Tooltip(
                    message:
                        'Short Qty, Not found or unreadable uploaded results',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 15,
                          color: Color(0xffb77712),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${branch.scanReviews.length} to review',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xff9e6510),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          IntrinsicHeight(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final s in branch.sections) ...[
                    if (s != branch.sections.first) const SizedBox(width: 10),
                    Expanded(
                      child: _SectionTile(
                        section: s,
                        asOf: controller.lastSync ?? DateTime.now(),
                        finished: branch.finished,
                        exportFinished: branch.scopeFinished(s.category),
                        disconnect: DisconnectDeviceButton(
                          branch: branch.branch,
                          section: s,
                          controller: controller,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const Spacer(),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(17, 12, 17, 14),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.withValues(alpha: .10))),
              gradient: LinearGradient(
                colors: [
                  Colors.white.withValues(alpha: .65),
                  c.withValues(alpha: .04),
                ],
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SelectionContainer.disabled(
                    child: OutlinedButton.icon(
                      onPressed: onReview,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: branch.scanReviews.isNotEmpty
                            ? Colors.white
                            : Colors.black,
                        backgroundColor: branch.scanReviews.isNotEmpty
                            ? const Color(0xffb3261e)
                            : Colors.white,
                        side: BorderSide(color: c.withValues(alpha: .26)),
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      icon: const Icon(Icons.fact_check_outlined, size: 18),
                      label: Text(
                        branch.scanReviews.isNotEmpty
                            ? branch.scanReviews.any(
                                    (s) => s.missing > 0 || s.unreadable > 0,
                                  )
                                  ? 'Review preparation issues'
                                  : 'Review scan differences'
                            : 'Review items',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                BranchExportButton(
                  branch: branch,
                  controller: controller,
                  exportFolders: exportFolders,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class FinishBranchButton extends StatefulWidget {
  final MonitorBranch branch;
  final PickingMonitorController controller;
  const FinishBranchButton({
    super.key,
    required this.branch,
    required this.controller,
  });
  @override
  State<FinishBranchButton> createState() => _FinishBranchButtonState();
}

class _FinishBranchButtonState extends State<FinishBranchButton> {
  bool busy = false;
  bool get scoped =>
      widget.controller.repository is ExportSectionFinishRepository;
  bool get available => scoped
      ? widget.branch.completed ||
            widget.branch.exportScopes.values.any((v) => v)
      : widget.branch.completed;
  Future<void> finish() async {
    if (busy || !available || widget.branch.finished) return;
    if (scoped) {
      setState(() => busy = true);
      try {
        final changed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => FinishSectionsDialog(
            branch: widget.branch,
            controller: widget.controller,
            orderDate: widget.controller.date,
          ),
        );
        if (changed == true && mounted) {
          pickingNotice(context, 'Selected sections marked Finished.');
        }
      } finally {
        if (mounted) setState(() => busy = false);
      }
      return;
    }
    final date = widget.controller.date;
    setState(() => busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: const Text('Finish branch?'),
          content: Text(
            'Confirm that you have uploaded all Excel files for ${widget.branch.displayName} to ERP. The branch will be marked Completed & Exported. Its stock reservations will stop counting after a newer stock report is imported.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xff60798c),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Finish branch'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || widget.controller.date != date) {
        return;
      }
      await widget.controller.finishBranch(widget.branch.branch);
      if (mounted) {
        pickingNotice(context, 'Branch marked Completed & Exported.');
      }
    } catch (e) {
      if (mounted) pickingNotice(context, pickingError(e), error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.branch.finished
        ? 'Completed & Exported'
        : available
        ? 'Confirm the sections you have uploaded to ERP'
        : 'Complete preparation, scanning and Store review first',
    child: OutlinedButton.icon(
      key: ValueKey('finish-branch:${widget.branch.branch}'),
      onPressed:
          busy ||
              widget.controller.loading ||
              !available ||
              widget.branch.finished
          ? null
          : finish,
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: const Color(0xff29455d),
        disabledForegroundColor: const Color(0xff697b8c),
        disabledBackgroundColor: const Color(0xffeef2f6),
        side: BorderSide(
          color: available && !widget.branch.finished
              ? const Color(0xff29455d)
              : const Color(0xffd8e1ea),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: const Size(0, 36),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          height: 1.2,
        ),
      ),
      icon: Icon(
        widget.branch.finished
            ? Icons.task_alt_rounded
            : available
            ? Icons.done_all_rounded
            : Icons.lock_outline_rounded,
        size: 17,
      ),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.branch.finished
                ? 'Finished'
                : widget.branch.partiallyExported
                ? 'Partially exported'
                : 'Finish branch',
          ),
          if (scoped && !widget.branch.finished) ...[
            const SizedBox(width: 5),
            AnimatedRotation(
              turns: busy ? .5 : 0,
              duration: const Duration(milliseconds: 160),
              child: const Icon(Icons.keyboard_arrow_down_rounded, size: 17),
            ),
          ],
        ],
      ),
    ),
  );
}

class _SectionTile extends StatelessWidget {
  final MonitorSection section;
  final DateTime asOf;
  final Widget disconnect;
  final bool finished;
  final bool exportFinished;
  const _SectionTile({
    required this.section,
    required this.asOf,
    required this.disconnect,
    this.finished = false,
    this.exportFinished = false,
  });
  @override
  Widget build(BuildContext context) {
    final c = preparationColor(
      finished ? PreparationStatus.finished : section.workflowStatus,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 12, 11, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.white, Color.lerp(c, Colors.white, .95)!],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.withValues(alpha: .16)),
        boxShadow: [
          BoxShadow(
            color: c.withValues(alpha: .045),
            offset: const Offset(0, 3),
            blurRadius: 5,
          ),
          const BoxShadow(
            color: Colors.white,
            offset: Offset(-1, -1),
            blurRadius: 1,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                section.category == 'Medicine'
                    ? Icons.medication_outlined
                    : Icons.inventory_2_outlined,
                size: 18,
                color: c,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  section.category,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xff24324b),
                  ),
                ),
              ),
              if (exportFinished)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Text(
                    'Finished',
                    style: TextStyle(
                      color: Color(0xff60798c),
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${section.uploaded}',
                style: TextStyle(
                  fontSize: 23,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  color: c,
                ),
              ),
              Text(
                ' / ${section.required}',
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  color: Color(0xff526079),
                ),
              ),
              const Spacer(),
              if (section.verificationExportAllowed)
                Icon(Icons.check_circle_rounded, size: 18, color: c),
              if (section.working)
                Tooltip(
                  message: 'In progress',
                  child: Icon(
                    Icons.play_circle_outline_rounded,
                    size: 18,
                    color: const Color(0xff286ed1),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            section.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '${section.prepared} prepared',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: Color(0xff526079),
            ),
          ),
          const SizedBox(height: 8),
          _timeLine(
            'Prep',
            section.timing.preparationDuration(asOf),
            section.timing.preparationCompletedAt != null,
            section.timing.preparationStartedAt != null ||
                section.started ||
                section.uploaded > 0,
          ),
          const SizedBox(height: 3),
          _timeLine(
            'Scan',
            section.timing.scanDuration(asOf),
            section.timing.scanCompletedAt != null,
            section.timing.scanStartedAt != null ||
                section.timing.syncedScanProducts > 0 ||
                const [
                  'working',
                  'completed',
                  'stale',
                ].contains(section.verification['phase']),
          ),
          const SizedBox(height: 12),
          Tooltip(
            message: section.verificationLabel,
            child: Text(
              section.verificationLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: section.verificationNeedsReview
                    ? const Color(0xffb3261e)
                    : section.verificationExportAllowed
                    ? const Color(0xff087e62)
                    : const Color(0xff604589),
              ),
            ),
          ),
          if ((section.verification['verifier'] ?? '').toString().isNotEmpty)
            Text(
              'Scan: ${section.verification['verifier']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Color(0xff24324b),
              ),
            ),
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(
                Icons.person_outline_rounded,
                size: 13,
                color: Color(0xff7e8ca0),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Tooltip(
                  message: section.names.join(', '),
                  child: Text(
                    section.names.isEmpty
                        ? 'No preparer yet'
                        : section.names.join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xff24324b),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (section.offlineEnabled && section.connection == 'disconnected')
            disconnect,
          if (section.disconnected && !section.offlineEnabled) ...[
            const SizedBox(height: 5),
            const Tooltip(
              message:
                  'No heartbeat before the 120-second lease expired. Stock remains reserved.',
              child: Text(
                'Connection lost',
                style: TextStyle(
                  color: Color(0xffb3261e),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          if (section.partial && section.connection == 'paused')
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Paused',
                style: TextStyle(fontSize: 11.5, color: Color(0xff697587)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _timeLine(
    String label,
    Duration? elapsed,
    bool done,
    bool started,
  ) => Tooltip(
    message:
        'Elapsed $label time includes pauses and offline work. Ongoing times use the last update. Not recorded means the start time was not saved.',
    child: Row(
      children: [
        const Icon(Icons.schedule_outlined, size: 14, color: Color(0xff65758b)),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            '$label: ${elapsed == null
                ? started
                      ? 'Not recorded'
                      : 'Not started'
                : '${(elapsed.inMilliseconds / 60000).toStringAsFixed(1)} min${done ? '' : ' · Ongoing'}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: Color(0xff38475b),
            ),
          ),
        ),
      ],
    ),
  );
}

class BranchExportButton extends StatefulWidget {
  final MonitorBranch branch;
  final PickingMonitorController controller;
  final PickingExportFolders? exportFolders;
  const BranchExportButton({
    super.key,
    required this.branch,
    required this.controller,
    this.exportFolders,
  });
  @override
  State<BranchExportButton> createState() => _BranchExportButtonState();
}

class _BranchExportButtonState extends State<BranchExportButton> {
  bool busy = false;
  PickingExportFolders get folders =>
      widget.exportFolders ?? PickingExportFolders.shared;
  @override
  void initState() {
    super.initState();
    unawaited(folders.load());
  }

  Future<bool> _normalDownload() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: const Text('Folder saving is not available'),
          content: const Text(
            'Use Chrome or Edge to save into folders automatically. You can download this Excel file normally in this browser.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: pickingPalette.accent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Download file'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> export(String category) async {
    if (busy) return;
    setState(() => busy = true);
    final branch = widget.branch.branch, date = widget.controller.date;
    final branchDisplayName = widget.branch.displayName;
    PickingExportDestination? destination;
    try {
      final fileDate = DateFormat('dd-MM-yyyy').format(DateTime.parse(date));
      if (!widget.branch.canExport(category)) return;
      var downloadOnly = false;
      if (folders.isWeb && !folders.supported) {
        downloadOnly = await _normalDownload();
        if (!downloadOnly) return;
      }
      // The directory picker/permission must run from this click, before the RPC.
      destination = await folders.begin(
        date,
        branchDisplayName,
        downloadOnly: downloadOnly,
      );
      if (destination == null || !mounted || widget.controller.date != date) {
        return;
      }
      var rows = <TransferExportRow>[];
      final excluded = <String>{};
      while (true) {
        try {
          final repo = widget.controller.repository;
          rows = excluded.isEmpty
              ? await repo.export(branch, date, category)
              : await (repo as PartialTransferExportRepository).exportExcluding(
                  branch,
                  date,
                  category,
                  excluded.toList(),
                );
          break;
        } catch (e) {
          final missing = stockShortages(e);
          if (missing.isEmpty) rethrow;
          if (!mounted || widget.controller.date != date) return;
          final action = await showDialog<StockShortageAction>(
            context: context,
            builder: (_) => StockShortageDialog(
              rows: missing,
              canImport:
                  kIsWeb &&
                  widget.controller.repository is StockImportRepository,
              canExclude:
                  widget.controller.repository
                      is PartialTransferExportRepository,
              previouslyExcluded: excluded.length,
            ),
          );
          if (!mounted || widget.controller.date != date) return;
          if (action == StockShortageAction.importStock) {
            await _importStock(context, widget.controller);
            return;
          }
          if (action != StockShortageAction.exportExcluding) return;
          final codes = missing
              .map((r) => r['code'])
              .whereType<String>()
              .toSet();
          if (codes.isEmpty ||
              codes.any((s) => s.trim().isEmpty) ||
              excluded.containsAll(codes)) {
            throw const FormatException(
              'Products changed. Close this message and export again.',
            );
          }
          excluded.addAll(codes);
        }
      }
      if (!mounted || widget.controller.date != date) return;
      if (rows.isEmpty) {
        pickingNotice(context, 'No positive prepared Qty to export.');
        return;
      }
      final template = await rootBundle.load(
        'assets/templates/TransferItemsPage.xlsx',
      );
      final bytes = PickingTransferWorkbook.encodeTemplate(
        template.buffer.asUint8List(),
        rows,
      );
      final name = branchDisplayName.replaceAll(
        RegExp(r'[<>:"/\\|?*\x00-\x1f]'),
        '_',
      );
      final saved = await folders.save(
        destination,
        bytes,
        '$name ${category == 'Both' ? 'Medicine and General and Fridge' : category} $fileDate${excluded.isEmpty ? '' : ' Partial'}.xlsx',
      );
      if (mounted && saved != null) {
        pickingNotice(
          context,
          destination.download
              ? 'Excel download started.${excluded.isEmpty ? '' : ' ${excluded.length} products excluded.'}'
              : 'Excel saved: $saved${excluded.isEmpty ? '' : ' (${excluded.length} products excluded)'}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      pickingNotice(context, pickingError(e), error: true);
    } finally {
      if (destination != null) await folders.end(destination);
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: folders,
    builder: (context, _) => SelectionContainer.disabled(
      child: PopupMenuButton<String>(
        enabled: !busy && folders.ready && !folders.busy,
        tooltip: 'Export verified sections after Store review',
        onSelected: export,
        itemBuilder: (_) => ['Medicine', 'General', 'Both', 'Fridge']
            .map(
              (s) => PopupMenuItem(
                value: s,
                enabled: widget.branch.canExport(s),
                child: Text(
                  s == 'Both' ? 'Medicine + General + Fridge (one file)' : s,
                ),
              ),
            )
            .toList(),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            color: pickingPalette.accent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              else
                const Icon(
                  Icons.download_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              const SizedBox(width: 6),
              const Text(
                'Excel',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
              const Icon(Icons.expand_more, color: Colors.white, size: 16),
            ],
          ),
        ),
      ),
    ),
  );
}

class ExportFolderButton extends StatelessWidget {
  final PickingExportFolders folders;
  const ExportFolderButton({super.key, required this.folders});
  Future<void> choose(BuildContext context) async {
    try {
      if (!folders.supported) {
        throw const ExportFolderException(
          'unsupported',
          'Automatic folder saving needs Chrome or Edge. Excel downloads are still available.',
        );
      }
      if (await folders.choose() && context.mounted) {
        pickingNotice(
          context,
          'Export folder saved: ${folders.folderName}/Daily Orders',
        );
      }
    } catch (e) {
      if (context.mounted) pickingNotice(context, pickingError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: folders,
    builder: (context, _) => SelectionContainer.disabled(
      child: Tooltip(
        message: folders.error.isNotEmpty
            ? folders.error
            : folders.folderName.isEmpty
            ? 'Choose a location once. Daily Orders will be created inside it.'
            : 'Save to ${folders.folderName}/Daily Orders. Click to change the location.',
        child: OutlinedButton.icon(
          key: const ValueKey('change-export-folder'),
          onPressed: !folders.ready || folders.busy
              ? null
              : () => choose(context),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xff513a76),
            backgroundColor: Colors.white,
            side: const BorderSide(color: Color(0xffcec3e5)),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
            textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          icon: const Icon(Icons.drive_file_move_outline, size: 20),
          label: Text(
            folders.folderName.isEmpty
                ? 'Choose export folder'
                : 'Change export folder',
          ),
        ),
      ),
    ),
  );
}
