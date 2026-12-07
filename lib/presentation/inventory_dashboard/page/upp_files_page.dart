import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/upp_csv_download.dart';
import '../../../core/utils/upp_file_csv.dart';
import '../../../data/datasources/remote/upp_files_remote_ds.dart';
import '../../../domain/entities/upp_file.dart';
import '../../widgets/dashboard_theme.dart';
import '../widgets/upp_file_import_dialog.dart';

class UppFilesPage extends StatefulWidget {
  final UppFilesRepository? repository;
  final Future<PlatformFile?> Function(UppFileDefinition)? pickFile;
  final Future<void> Function(Uint8List, String)? save;
  const UppFilesPage({super.key, this.repository, this.pickFile, this.save});
  @override
  State<UppFilesPage> createState() => _UppFilesPageState();
}

class _UppFilesPageState extends State<UppFilesPage> {
  late final UppFilesRepository _repository;
  List<UppFileOverview> _files = [];
  String _error = '', _active = '', _progress = '';
  bool _loading = true;
  final _number = NumberFormat.decimalPattern('en');
  @override
  void initState() {
    super.initState();
    _repository =
        widget.repository ?? UppFilesRemoteDs(Supabase.instance.client);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final result = await _repository.overview();
      if (mounted) setState(() => _files = result);
    } catch (error) {
      if (mounted) setState(() => _error = uppFileError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _notify(Object error) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(uppFileError(error))));

  Future<void> _import(UppFileDefinition file) async {
    if (_active.isNotEmpty) return;
    setState(() {
      _active = file.id;
      _progress = 'Opening CSV';
    });
    try {
      final PlatformFile? selected;
      if (widget.pickFile != null) {
        selected = await widget.pickFile!(file);
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['csv'],
          withData: true,
        );
        selected = result?.files.single;
      }
      if (!mounted || selected == null) return;
      if (selected.bytes == null) {
        throw StateError('The CSV could not be read.');
      }
      final applied = await showUppFileDialog<bool>(
        context,
        (_) => UppFileImportDialog(
          file: file,
          repository: _repository,
          fileName: selected!.name,
          bytes: selected.bytes!,
        ),
      );
      if (mounted && applied == true) await _load();
    } catch (error) {
      if (mounted) _notify(error);
    } finally {
      if (mounted) {
        setState(() {
          _active = '';
          _progress = '';
        });
      }
    }
  }

  Future<void> _export(UppFileDefinition file) async {
    if (_active.isNotEmpty) return;
    setState(() {
      _active = file.id;
      _progress = 'Preparing export';
    });
    try {
      final rows = await _repository.exportRows(
        file,
        onProgress: (loaded, total) {
          if (mounted) {
            setState(
              () => _progress =
                  'Exporting ${_number.format(loaded)} / ${_number.format(total)}',
            );
          }
        },
      );
      final bytes = await UppFileCsv.encode(file, rows);
      await (widget.save ?? saveUppCsv)(bytes, file.exportName);
    } catch (error) {
      if (mounted) _notify(error);
    } finally {
      if (mounted) {
        setState(() {
          _active = '';
          _progress = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: uppFilesTheme(context),
    child: LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 650;
        return ColoredBox(
          color: uppFilesPalette.header.last,
          child: Column(
            children: [
              DashboardWaveHeader(
                palette: uppFilesPalette,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: narrow ? 22 : 34,
                    vertical: 24,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: uppFilesPalette.edge.withValues(alpha: .3),
                          ),
                        ),
                        child: const Icon(
                          Icons.folder_copy_outlined,
                          color: Colors.white,
                          size: 30,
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
                                color: Color(0xFFE7D7F0),
                                fontSize: 10,
                                letterSpacing: 1.6,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'UPP Files',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Replace your data. Export your latest files.',
                              style: TextStyle(
                                color: Color(0xFFF1E8F7),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (box.maxWidth > 900)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.white.withValues(alpha: .25),
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.description_outlined,
                                size: 17,
                                color: Colors.white,
                              ),
                              SizedBox(width: 8),
                              Text(
                                '3 CSV files',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: uppFilesPalette.surface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                  ),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      narrow ? 18 : 28,
                      26,
                      narrow ? 18 : 28,
                      28,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Your UPP files',
                                    style: TextStyle(
                                      color: Color(0xFF3E2A49),
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  SizedBox(height: 6),
                                  Text(
                                    'Choose a file to import or export.',
                                    style: TextStyle(
                                      color: Color(0xFF86748F),
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Refresh',
                              onPressed: _loading || _active.isNotEmpty
                                  ? null
                                  : _load,
                              icon: const Icon(
                                Icons.refresh_rounded,
                                color: Colors.black,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        if (_loading)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 20),
                            child: LinearProgressIndicator(minHeight: 3),
                          ),
                        if (_error.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 18),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _error,
                                    style: const TextStyle(
                                      color: Color(0xFFB42318),
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _load,
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        LayoutBuilder(
                          builder: (context, area) {
                            final columns = area.maxWidth >= 1050
                                ? 3
                                : area.maxWidth >= 700
                                ? 2
                                : 1;
                            final width =
                                (area.maxWidth - 20 * (columns - 1)) / columns;
                            return Wrap(
                              spacing: 20,
                              runSpacing: 20,
                              children: [
                                for (
                                  var i = 0;
                                  i < uppFileDefinitions.length;
                                  i++
                                )
                                  SizedBox(
                                    width: width,
                                    child: _UppFileCard(
                                      file: uppFileDefinitions[i],
                                      overview: _files
                                          .where(
                                            (f) =>
                                                f.definition.id ==
                                                uppFileDefinitions[i].id,
                                          )
                                          .firstOrNull,
                                      index: i,
                                      enabled:
                                          !_loading &&
                                          _files.isNotEmpty &&
                                          _active.isEmpty,
                                      progress:
                                          _active == uppFileDefinitions[i].id
                                          ? _progress
                                          : '',
                                      onImport: () =>
                                          _import(uppFileDefinitions[i]),
                                      onExport: () =>
                                          _export(uppFileDefinitions[i]),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 24),
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: uppFilesPalette.border),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.fact_check_outlined,
                                color: uppFilesPalette.accent,
                                size: 23,
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Replace with your latest file',
                                      style: TextStyle(
                                        color: Color(0xFF4C365A),
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                    SizedBox(height: 5),
                                    Text(
                                      'Import validates your CSV, then replaces all records for that file. Only records in the new file remain available for calculations and export.',
                                      style: TextStyle(
                                        color: Color(0xFF86748F),
                                        fontSize: 12,
                                        height: 1.6,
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
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _UppFileCard extends StatelessWidget {
  final UppFileDefinition file;
  final UppFileOverview? overview;
  final int index;
  final bool enabled;
  final String progress;
  final VoidCallback onImport, onExport;
  const _UppFileCard({
    required this.file,
    this.overview,
    required this.index,
    required this.enabled,
    required this.progress,
    required this.onImport,
    required this.onExport,
  });
  @override
  Widget build(BuildContext context) {
    final color = [
      uppFilesPalette.accent,
      const Color(0xFF327E7A),
      const Color(0xFFB17C34),
    ][index];
    final icon = [
      Icons.outbox_outlined,
      Icons.local_shipping_outlined,
      Icons.pending_actions_outlined,
    ][index];
    final applied = DateTime.tryParse(
      overview?.lastImport?['applied_at']?.toString() ?? '',
    );
    final updated = applied == null
        ? 'Ready for your next update'
        : 'Updated ${DateFormat('dd MMM yyyy, HH:mm').format(applied.toUtc().add(const Duration(hours: 4)))}';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: color.withValues(alpha: .17)),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: .06),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 49,
                  height: 49,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        color.withValues(alpha: .08),
                        color.withValues(alpha: .19),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(icon, color: color, size: 26),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .07),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'CSV',
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: .8,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Text(
              file.title,
              maxLines: 2,
              style: const TextStyle(
                color: Color(0xFF3B2B45),
                fontSize: 21,
                height: 1.25,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 40,
              child: Text(
                file.description,
                style: const TextStyle(
                  color: Color(0xFF88778F),
                  fontSize: 12,
                  height: 1.6,
                ),
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 86,
              child: DashboardMetricCard(
                id: file.id,
                keyPrefix: 'upp-file-metric',
                title: 'Records available',
                count: overview?.rows ?? 0,
                displayValue: overview == null ? '—' : null,
                icon: Icons.description_outlined,
                color: color,
                background: [
                  Color.lerp(Colors.white, color, .035)!,
                  Color.lerp(Colors.white, color, .10)!,
                ],
                small: true,
                selected: false,
                onTap: null,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Icon(Icons.check_circle_outline, size: 15, color: color),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '${file.fields.length} original columns',
                    style: const TextStyle(
                      color: Color(0xFF74647E),
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              updated,
              style: const TextStyle(color: Color(0xFF998CA1), fontSize: 11),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: ValueKey('upp-export-${file.id}'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.black,
                      side: BorderSide(color: color.withValues(alpha: .28)),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    onPressed: enabled ? onExport : null,
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: const Text('Export'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    key: ValueKey('upp-import-${file.id}'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Color.lerp(color, Colors.black, .12),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    onPressed: enabled ? onImport : null,
                    icon: const Icon(Icons.upload_file_outlined, size: 18),
                    label: const Text('Import'),
                  ),
                ),
              ],
            ),
            if (progress.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Column(
                  children: [
                    LinearProgressIndicator(color: color, minHeight: 2),
                    const SizedBox(height: 7),
                    Text(
                      progress,
                      style: TextStyle(color: color, fontSize: 11),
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
