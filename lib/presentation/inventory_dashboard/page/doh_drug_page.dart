import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_core/theme.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart';

import '../../../core/utils/doh_drug_export.dart';
import '../../../data/datasources/remote/doh_drug_remote_ds.dart';
import '../../../domain/entities/doh_drug.dart';
import '../../widgets/dashboard_theme.dart';
import '../widgets/doh_drug_grid.dart';
import '../widgets/doh_drug_import_dialog.dart';
import '../widgets/doh_drug_report.dart';

class DohDrugPage extends StatefulWidget {
  final DohDrugRepository? repository;
  final Future<PlatformFile?> Function()? pickFile;
  final Future<void> Function(List<DohDrug>, Map<String, dynamic>)? onExport;
  const DohDrugPage({super.key, this.repository, this.pickFile, this.onExport});
  @override
  State<DohDrugPage> createState() => _DohDrugPageState();
}

class _DohDrugPageState extends State<DohDrugPage> {
  late final DohDrugRepository _repository;
  final _source = DohDrugGridSource(), _search = TextEditingController();
  final _widths = <String, double>{};
  DohDrugRegister? _register;
  String _status = '', _scope = '', _error = '';
  int _loaded = 0, _total = 0, _visible = 0;
  bool _loading = true,
      _importing = false,
      _exporting = false,
      _viewScheduled = false;

  @override
  void initState() {
    super.initState();
    _repository =
        widget.repository ?? DohDrugRemoteDs(Supabase.instance.client);
    _load();
  }

  @override
  void dispose() {
    _source.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
      _loaded = 0;
      _total = 0;
    });
    try {
      final result = await _repository.fetchAll(
        onProgress: (loaded, total) {
          if (mounted) {
            setState(() {
              _loaded = loaded;
              _total = total;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() => _register = result);
      _filter();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _filter() {
    final query = _search.text.trim().toLowerCase();
    final rows = (_register?.rows ?? [])
        .where(
          (row) =>
              (_status.isEmpty ||
                  row.text('status').toLowerCase() == _status.toLowerCase()) &&
              (_scope.isEmpty ||
                  row.text('upp_scope').toLowerCase() == _scope) &&
              (query.isEmpty ||
                  [
                    row.code,
                    row.name,
                    row.text('generic_code'),
                    row.text('generic_name'),
                    row.text('agent_name'),
                    row.text('manufacturer_name'),
                  ].any((value) => value.toLowerCase().contains(query))),
        )
        .toList();
    _source.update(rows);
    _publishView();
  }

  void _publishView() {
    if (_viewScheduled) return;
    _viewScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewScheduled = false;
      if (mounted) setState(() => _visible = _source.effectiveRows.length);
    });
  }

  void _clear() {
    _search.clear();
    setState(() {
      _status = '';
      _scope = '';
    });
    _source.clearFilters();
    _filter();
  }

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final PlatformFile? selected;
      if (widget.pickFile != null) {
        selected = await widget.pickFile!();
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['xlsx'],
          withData: true,
        );
        selected = result?.files.single;
      }
      if (!mounted || selected == null) return;
      if (selected.bytes == null) {
        throw StateError('The selected file could not be read.');
      }
      final applied = await showDohDrugDialog<bool>(
        context: context,
        builder: (_) => DohDrugImportDialog(
          repository: _repository,
          fileName: selected!.name,
          bytes: selected.bytes!,
        ),
      );
      if (mounted && applied == true) await _load();
    } catch (error) {
      if (mounted) _notify(_message(error));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _export() async {
    if (_exporting || _register == null || _source.effectiveRows.isEmpty) {
      return;
    }
    setState(() => _exporting = true);
    try {
      await (widget.onExport ?? DohDrugExport.download)(
        _source.visibleRows,
        _register!.summary,
      );
    } catch (error) {
      if (mounted) _notify(_message(error));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _notify(String value) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(value)));

  Future<void> _history() async {
    try {
      final jobs = await _repository.imports();
      if (!mounted) return;
      await showDohDrugDialog(
        context: context,
        builder: (context) => Dialog(
          backgroundColor: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 850, maxHeight: 650),
            child: Column(
              children: [
                DohDrugDialogHeader(
                  title: 'Import history',
                  subtitle: 'Saved before-and-after reports',
                  onClose: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: jobs.isEmpty
                      ? const Center(
                          child: Text('No imports have been reviewed yet.'),
                        )
                      : ListView.separated(
                          itemCount: jobs.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final job = jobs[i];
                            return Material(
                              color: i.isEven
                                  ? Colors.white
                                  : const Color(0xFFF4F7FD),
                              child: ListTile(
                                title: Text(
                                  job.fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${job.releaseDate} · ${job.count('added')} new · ${job.count('updated')} updated'
                                  '${job.replacesCatalog ? ' · ${job.count('removed')} removed · ${job.count('code_changed')} codes changed' : ''} · ${job.status}',
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => showDohDrugSavedReport(
                                  context,
                                  _repository,
                                  job,
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) _notify(_message(error));
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      colorScheme: Theme.of(context).colorScheme.copyWith(
        primary: dohDrugPalette.accent,
        onPrimary: Colors.white,
      ),
      textButtonTheme: const TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(Colors.black),
        ),
      ),
      outlinedButtonTheme: const OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(Colors.black),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: dohDrugPalette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: dohDrugPalette.border),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
      ),
    ),
    child: LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 700;
        return ColoredBox(
          color: dohDrugPalette.header.last,
          child: Column(
            children: [
              DashboardWaveHeader(
                palette: dohDrugPalette,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: small ? 20 : 34,
                    vertical: 19,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: small ? 50 : 64,
                        height: small ? 50 : 64,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              dohDrugPalette.accent,
                              dohDrugPalette.header[1],
                            ],
                          ),
                          borderRadius: BorderRadius.circular(17),
                          border: Border.all(
                            color: dohDrugPalette.wave.withValues(alpha: .5),
                          ),
                        ),
                        child: const Icon(
                          Icons.medication_outlined,
                          color: Colors.white,
                          size: 32,
                        ),
                      ),
                      const SizedBox(width: 18),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'UPP ANALYSIS',
                              style: TextStyle(
                                color: Color(0xFFC8DFFF),
                                letterSpacing: 1.5,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'DOH Drug',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                height: 1.2,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Drug catalog, prices and coverage.',
                              style: TextStyle(
                                color: Color(0xFFE2EDFF),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (box.maxWidth >= 1050 && _register != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: dohDrugPalette.edge.withValues(alpha: .6),
                            ),
                            borderRadius: BorderRadius.circular(12),
                            color: Colors.white.withValues(alpha: .06),
                          ),
                          child: Text(
                            'Effective ${_register!.summary['effective_date']}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    small ? 14 : 24,
                    18,
                    small ? 14 : 24,
                    14,
                  ),
                  decoration: BoxDecoration(
                    color: dohDrugPalette.surface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                  ),
                  child: Column(
                    children: [
                      _metrics(box.maxWidth),
                      const SizedBox(height: 14),
                      _actions(),
                      const SizedBox(height: 12),
                      _filters(),
                      if (_loading)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Column(
                            children: [
                              LinearProgressIndicator(
                                value: _total > 0 ? _loaded / _total : null,
                                minHeight: 2,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _total > 0
                                    ? 'Loading ${NumberFormat.decimalPattern('en').format(_loaded)} / ${NumberFormat.decimalPattern('en').format(_total)} drugs'
                                    : 'Loading DOH Drug…',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF667B98),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_error.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _error,
                                  style: const TextStyle(
                                    color: Color(0xFFB42318),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _loading ? null : _load,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: _grid(box.maxWidth),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${NumberFormat.decimalPattern('en').format(_visible)} matching drugs',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF667B98),
                                ),
                              ),
                            ),
                            const Text(
                              '32 DOH columns',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF667B98),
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
          ),
        );
      },
    ),
  );

  Widget _metrics(double width) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 850 ? 4 : 2;
      final cardWidth = (box.maxWidth - (columns - 1) * 12) / columns;
      final cards = [
        (
          'all',
          'Drug records',
          dohInt(_register?.summary['total']),
          Icons.medication_outlined,
          dohDrugPalette.accent,
        ),
        (
          'active',
          'Active',
          dohInt(_register?.summary['active']),
          Icons.check_circle_outline,
          const Color(0xFF16805D),
        ),
        (
          'grace',
          'Grace',
          dohInt(_register?.summary['grace']),
          Icons.schedule_outlined,
          const Color(0xFFA66B15),
        ),
        (
          'deleted',
          'Deleted',
          dohInt(_register?.summary['deleted']),
          Icons.archive_outlined,
          const Color(0xFFBE384E),
        ),
      ];
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final card in cards)
            SizedBox(
              width: cardWidth,
              height: cardWidth < 250 ? 82 : 86,
              child: DashboardMetricCard(
                id: card.$1,
                keyPrefix: 'doh-metric',
                title: card.$2,
                count: card.$3,
                displayValue: _register == null ? '—' : null,
                icon: card.$4,
                color: card.$5,
                background: [
                  Color.lerp(Colors.white, card.$5, .04)!,
                  Color.lerp(Colors.white, card.$5, .14)!,
                ],
                small: cardWidth < 250,
                selected: card.$1 == 'all'
                    ? _status.isEmpty
                    : _status.toLowerCase() == card.$1,
                onTap: _register == null
                    ? null
                    : () {
                        setState(
                          () => _status = card.$1 == 'all'
                              ? ''
                              : '${card.$1[0].toUpperCase()}${card.$1.substring(1)}',
                        );
                        _filter();
                      },
              ),
            ),
        ],
      );
    },
  );

  Widget _actions() => LayoutBuilder(
    builder: (context, box) {
      const title = Text(
        'DOH workbook',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: Color(0xFF203E69),
        ),
      );
      final actions = Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: 'Import history',
            onPressed: _history,
            icon: const Icon(Icons.history_rounded),
          ),
          IconButton(
            tooltip: 'Download DOH template',
            onPressed: () async {
              try {
                await DohDrugExport.template();
              } catch (error) {
                if (mounted) _notify(_message(error));
              }
            },
            icon: const Icon(Icons.file_open_outlined),
          ),
          OutlinedButton.icon(
            onPressed: _loading || _exporting || _visible == 0 ? null : _export,
            icon: const Icon(Icons.download_outlined, size: 18),
            label: Text(_exporting ? 'Exporting…' : 'Export'),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [dohDrugPalette.header.first, dohDrugPalette.header[1]],
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: FilledButton.icon(
              key: const ValueKey('doh-import'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                disabledBackgroundColor: Colors.transparent,
                foregroundColor: Colors.white,
                disabledForegroundColor: Colors.white,
                iconColor: Colors.white,
                disabledIconColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: _loading || _importing ? null : _import,
              icon: const Icon(Icons.upload_file_outlined, size: 19),
              label: Text(
                _loading
                    ? 'Loading…'
                    : _importing
                    ? 'Importing…'
                    : 'Import',
              ),
            ),
          ),
        ],
      );
      return box.maxWidth < 600
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, const SizedBox(height: 8), actions],
            )
          : Row(
              children: [
                const Expanded(child: title),
                actions,
              ],
            );
    },
  );

  Widget _filters() => LayoutBuilder(
    builder: (context, box) {
      final search = TextField(
        key: const ValueKey('doh-search'),
        controller: _search,
        onChanged: (_) => _filter(),
        decoration: const InputDecoration(
          hintText: 'Search Drug Code, drug name, generic or agent',
          prefixIcon: Icon(Icons.search, size: 20),
        ),
      );
      final status = DropdownButtonFormField<String>(
        key: ValueKey('doh-status-$_status'),
        initialValue: _status,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Status', isDense: true),
        items: [
          const DropdownMenuItem(value: '', child: Text('All statuses')),
          for (final status in {
            if (_status.isNotEmpty) _status,
            ...(_register?.summary['statuses'] as List? ?? [])
                .whereType<String>(),
          })
            DropdownMenuItem(value: status, child: Text(status)),
        ],
        onChanged: (value) {
          setState(() => _status = value ?? '');
          _filter();
        },
      );
      final scope = DropdownButtonFormField<String>(
        key: ValueKey('doh-scope-$_scope'),
        initialValue: _scope,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'UPP Scope',
          isDense: true,
        ),
        items: const [
          DropdownMenuItem(value: '', child: Text('All')),
          DropdownMenuItem(value: 'yes', child: Text('Yes')),
          DropdownMenuItem(value: 'no', child: Text('No')),
        ],
        onChanged: (value) {
          setState(() => _scope = value ?? '');
          _filter();
        },
      );
      final tools = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Clear filters',
            onPressed: _clear,
            icon: const Icon(Icons.filter_alt_off_outlined, size: 20),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh, size: 20),
          ),
        ],
      );
      return box.maxWidth >= 850
          ? Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: 10),
                SizedBox(width: 150, child: status),
                const SizedBox(width: 10),
                SizedBox(width: 135, child: scope),
                const SizedBox(width: 6),
                tools,
              ],
            )
          : Column(
              children: [
                search,
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: status),
                    const SizedBox(width: 8),
                    Expanded(child: scope),
                    tools,
                  ],
                ),
              ],
            );
    },
  );

  Widget _grid(double width) => SfDataGridTheme(
    data: SfDataGridThemeData(
      headerColor: dohDrugPalette.header.first,
      gridLineColor: const Color(0xFFE0E8F4),
      filterIconColor: Colors.white,
      sortIconColor: Colors.white,
      filterPopupBackgroundColor: Colors.white,
      rowHoverColor: const Color(0xFFEDF3FF),
      selectionColor: const Color(0xFFE0EBFA),
    ),
    child: SfDataGrid(
      key: const ValueKey('doh-grid'),
      source: _source,
      allowFiltering: true,
      allowSorting: true,
      allowMultiColumnSorting: true,
      allowTriStateSorting: true,
      allowColumnsResizing: true,
      isScrollbarAlwaysShown: true,
      frozenColumnsCount: width >= 850 ? 1 : 0,
      headerRowHeight: 76,
      rowHeight: 52,
      gridLinesVisibility: GridLinesVisibility.both,
      headerGridLinesVisibility: GridLinesVisibility.both,
      onFilterChanged: (_) => _publishView(),
      onColumnSortChanged: (_, _) => _publishView(),
      onColumnResizeUpdate: (details) {
        setState(() => _widths[details.column.columnName] = details.width);
        return true;
      },
      placeholder: Center(
        child: Text(
          _loading ? 'Loading DOH Drug…' : 'No drugs match these filters.',
          style: const TextStyle(color: Color(0xFF667B98)),
        ),
      ),
      columns: [
        for (final field in dohDrugFields)
          GridColumn(
            columnName: field.key,
            width:
                _widths[field.key] ??
                (field.key == 'package_name' || field.key == 'generic_name'
                    ? 330
                    : field.label.length > 35
                    ? 290
                    : field.key == 'drug_code'
                    ? 150
                    : 190),
            minimumWidth: 115,
            label: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    dohDrugPalette.header.first,
                    dohDrugPalette.header[1],
                  ],
                ),
              ),
              child: Text(
                field.label,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

String _message(Object error) => switch (error) {
  PostgrestException() => error.message,
  StateError() => error.message.toString(),
  FormatException() => error.message,
  _ => 'Could not complete the request. Please try again.',
};
