import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../core/utils/doh_drug_export.dart';
import '../../../domain/entities/doh_drug.dart';
import '../../widgets/dashboard_theme.dart';

const dohDrugPalette = DashboardPalette(
  header: [Color(0xFF142E64), Color(0xFF275796), Color(0xFF142C5D)],
  accent: Color(0xFF326FC8),
  wave: Color(0xFF569BE7),
  edge: Color(0xFFB2E2FF),
  glow: Color(0xFF59BBFF),
  surface: Color(0xFFF3F7FD),
  border: Color(0xFFD0DDF0),
);

String dohValue(Object? value) => value == null
    ? '—'
    : value.toString().isEmpty
    ? '(empty)'
    : value.toString();

Future<T?> showDohDrugDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showGeneralDialog<T>(
  context: context,
  barrierDismissible: false,
  barrierColor: const Color(0x99112042),
  barrierLabel: 'DOH Drug',
  transitionDuration: MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 220),
  pageBuilder: (context, _, _) => BackdropFilter(
    filter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
    child: builder(context),
  ),
  transitionBuilder: (_, animation, _, child) => FadeTransition(
    opacity: animation,
    child: ScaleTransition(
      scale: Tween(begin: .97, end: 1.0).animate(animation),
      child: child,
    ),
  ),
);

class DohDrugDialogHeader extends StatelessWidget {
  final String title, subtitle;
  final VoidCallback? onClose;
  const DohDrugDialogHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.onClose,
  });
  @override
  Widget build(BuildContext context) => DashboardWaveHeader(
    palette: dohDrugPalette,
    modal: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 16, 12, 16),
      child: Row(
        children: [
          const Icon(
            Icons.medication_outlined,
            color: Color(0xFFBDDFFF),
            size: 27,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFFD6E6FC),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded, color: Colors.white),
          ),
        ],
      ),
    ),
  );
}

class DohDrugReport extends StatefulWidget {
  final DohDrugImport job;
  final List<DohDrugChange> changes;
  const DohDrugReport({super.key, required this.job, required this.changes});
  @override
  State<DohDrugReport> createState() => _DohDrugReportState();
}

class _DohDrugReportState extends State<DohDrugReport> {
  String _query = '', _kind = '';
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _details(DohDrugChange change) {
    showDohDrugDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900, maxHeight: 650),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DohDrugDialogHeader(
                title: change.name,
                subtitle: change.codeLabel,
                onClose: () => Navigator.of(context).pop(),
              ),
              if (change.kind == 'not_in_file')
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'This historical import retained this drug even though it was absent from the file.',
                  ),
                ),
              if (change.kind == 'removed' || change.kind == 'code_changed')
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: Text(
                    change.kind == 'removed'
                        ? widget.job.status == 'applied'
                              ? 'Absent from the imported file and removed from the catalog. Its previous values are saved below.'
                              : 'Absent from this file. Applying this import will remove this drug from the catalog.'
                        : 'Matched by unique package name, generic code and name, strength, dosage form, package size, manufacturer and agent. Both Drug Codes are saved.',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              if (change.kind != 'not_in_file')
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Table(
                      border: TableBorder.all(color: const Color(0xFFE0E8F4)),
                      columnWidths: const {
                        0: FlexColumnWidth(1.1),
                        1: FlexColumnWidth(1.3),
                        2: FlexColumnWidth(1.3),
                      },
                      children: [
                        _row(const ['Field', 'Before', 'After'], header: true),
                        for (final key in change.fields)
                          _row([
                            dohDrugFields
                                .firstWhere((field) => field.key == key)
                                .label,
                            dohValue(change.before[key]),
                            dohValue(change.after[key]),
                          ]),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  TableRow _row(List<String> values, {bool header = false}) => TableRow(
    decoration: BoxDecoration(
      color: header ? const Color(0xFFEDF3FC) : Colors.white,
    ),
    children: [
      for (final value in values)
        Padding(
          padding: const EdgeInsets.all(12),
          child: SelectableText(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: header ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final rows = widget.changes
        .where(
          (row) =>
              (_kind.isEmpty || row.kind == _kind) &&
              '${row.codeLabel} ${row.name}'.toLowerCase().contains(
                _query.toLowerCase(),
              ),
        )
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _count('New', job.count('added'), const Color(0xFF157A5C)),
                  _count(
                    'Updated',
                    job.count('updated'),
                    dohDrugPalette.accent,
                  ),
                  _count(
                    'Unchanged',
                    job.count('unchanged'),
                    const Color(0xFF64748B),
                  ),
                  if (job.replacesCatalog) ...[
                    _count(
                      'Removed',
                      job.count('removed'),
                      const Color(0xFFBA334C),
                    ),
                    _count(
                      'Code changed',
                      job.count('code_changed'),
                      const Color(0xFF7E48AA),
                    ),
                  ] else
                    _count(
                      'Not in file',
                      job.count('not_in_file'),
                      const Color(0xFFA16B13),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Release date  ${dohValue(job.summary['before_release_date'])}  →  ${job.releaseDate}',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 4),
              Text(
                'Effective date  ${dohValue(job.summary['before_effective_date'])}  →  ${job.effectiveDate}',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              Text(
                job.replacesCatalog
                    ? job.status == 'applied'
                          ? 'This import replaced the catalog with its file. Removed drugs and all changes were saved in the change history.'
                          : 'This file replaces the complete catalog. Drugs absent from it will be removed. All changes will be saved.'
                    : 'Historical import: existing drugs absent from this file were retained.',
                style: const TextStyle(color: Color(0xFF536780), fontSize: 12),
              ),
              if (job.replacesCatalog)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Code changes require a unique match across all eight product details. Ambiguous matches are reported as removed and new.',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                  ),
                ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, box) {
                  final search = TextField(
                    onChanged: (value) => setState(() => _query = value),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 19),
                      hintText: 'Search the change report',
                      border: OutlineInputBorder(),
                    ),
                  );
                  final filter = DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _kind,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All changes'),
                      ),
                      const DropdownMenuItem(
                        value: 'updated',
                        child: Text('Updated'),
                      ),
                      const DropdownMenuItem(
                        value: 'added',
                        child: Text('New'),
                      ),
                      if (job.replacesCatalog) ...[
                        const DropdownMenuItem(
                          value: 'removed',
                          child: Text('Removed'),
                        ),
                        const DropdownMenuItem(
                          value: 'code_changed',
                          child: Text('Code changed'),
                        ),
                      ] else
                        const DropdownMenuItem(
                          value: 'not_in_file',
                          child: Text('Not in file'),
                        ),
                    ],
                    onChanged: (value) => setState(() => _kind = value ?? ''),
                  );
                  return box.maxWidth > 600
                      ? Row(
                          children: [
                            Expanded(child: search),
                            const SizedBox(width: 12),
                            SizedBox(width: 190, child: filter),
                          ],
                        )
                      : Column(
                          children: [search, const SizedBox(height: 8), filter],
                        );
                },
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: rows.isEmpty
              ? const Center(
                  child: Text(
                    'No drug field changes match this report.',
                    style: TextStyle(color: Color(0xFF64748B)),
                  ),
                )
              : Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: ListView.separated(
                    controller: _scroll,
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final row = rows[i];
                      final color = row.kind == 'added'
                          ? const Color(0xFF157A5C)
                          : row.kind == 'code_changed'
                          ? const Color(0xFF7E48AA)
                          : row.kind == 'removed'
                          ? const Color(0xFFBA334C)
                          : row.kind == 'updated'
                          ? dohDrugPalette.accent
                          : const Color(0xFFA16B13);
                      return Material(
                        color: i.isEven
                            ? Colors.white
                            : const Color(0xFFF7F9FD),
                        child: ListTile(
                          onTap: () => _details(row),
                          title: Text(
                            row.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${row.codeLabel} · ${row.fields.length} ${row.kind == 'removed' ? 'saved fields' : 'changed fields'}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: .10),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  row.label,
                                  style: TextStyle(
                                    color: color,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.chevron_right, size: 20),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _count(String label, int count, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: .17)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count',
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontSize: 22,
          ),
        ),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    ),
  );
}

Future<void> showDohDrugSavedReport(
  BuildContext context,
  DohDrugRepository repository,
  DohDrugImport job,
) async {
  await showDohDrugDialog(
    context: context,
    builder: (context) => _SavedReport(repository: repository, job: job),
  );
}

class _SavedReport extends StatefulWidget {
  final DohDrugRepository repository;
  final DohDrugImport job;
  const _SavedReport({required this.repository, required this.job});
  @override
  State<_SavedReport> createState() => _SavedReportState();
}

class _SavedReportState extends State<_SavedReport> {
  late Future<List<DohDrugChange>> _future;
  List<DohDrugChange>? _changes;
  bool _exporting = false;
  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<DohDrugChange>> _load() async {
    final changes = await widget.repository.changes(widget.job);
    if (mounted) setState(() => _changes = changes);
    return changes;
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    insetPadding: const EdgeInsets.all(20),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1028, maxHeight: 780),
      child: Column(
        children: [
          DohDrugDialogHeader(
            title: 'Import report',
            subtitle: widget.job.fileName,
            onClose: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: FutureBuilder<List<DohDrugChange>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.black,
                      ),
                      onPressed: () => setState(() => _future = _load()),
                      child: const Text('Retry loading report'),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                _changes = snapshot.data;
                return DohDrugReport(job: widget.job, changes: snapshot.data!);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.black,
                  ),
                  onPressed: _changes == null || _exporting
                      ? null
                      : () async {
                          setState(() => _exporting = true);
                          try {
                            await DohDrugExport.report(widget.job, _changes!);
                          } catch (_) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Could not export the report.'),
                                ),
                              );
                            }
                          } finally {
                            if (mounted) setState(() => _exporting = false);
                          }
                        },
                  icon: const Icon(Icons.download_outlined),
                  label: Text(_exporting ? 'Exporting…' : 'Export report'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
