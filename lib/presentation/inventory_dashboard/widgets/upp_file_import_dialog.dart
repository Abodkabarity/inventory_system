import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/data_batch_config.dart';
import '../../../core/theme/app_button_colors.dart';
import '../../../core/utils/upp_file_csv.dart';
import '../../../domain/entities/upp_file.dart';
import '../../widgets/dashboard_theme.dart';

const uppFilesPalette = DashboardPalette(
  header: [Color(0xFF392447), Color(0xFF725183), Color(0xFF35223F)],
  accent: Color(0xFF805395),
  wave: Color(0xFFBB8ECD),
  edge: Color(0xFFF1D4FC),
  glow: Color(0xFFC99CDD),
  surface: Color(0xFFF9F6FC),
  border: Color(0xFFE4D8ED),
);

ThemeData uppFilesTheme(BuildContext context) => Theme.of(context).copyWith(
  colorScheme: Theme.of(context).colorScheme.copyWith(
    primary: uppFilesPalette.accent,
    onPrimary: Colors.white,
  ),
  textButtonTheme: const TextButtonThemeData(style: AppButtonColors.plain),
  outlinedButtonTheme: const OutlinedButtonThemeData(
    style: AppButtonColors.plain,
  ),
);

String uppFileError(Object error) => switch (error) {
  PostgrestException() =>
    error.code == '57014'
        ? 'The request timed out. Retry to continue from the last completed batch.'
        : error.message,
  FormatException() => error.message,
  StateError() => error.message.toString(),
  _ => 'Could not complete this request. Please retry.',
};

Future<T?> showUppFileDialog<T>(BuildContext context, WidgetBuilder builder) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x99332243),
      barrierLabel: 'UPP files',
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (context, _, _) => Theme(
        data: uppFilesTheme(context),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
          child: Builder(builder: builder),
        ),
      ),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: .97, end: 1.0).animate(animation),
          child: child,
        ),
      ),
    );

class UppFileDialogHeader extends StatelessWidget {
  final String title, subtitle;
  final VoidCallback? onClose;
  const UppFileDialogHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.onClose,
  });
  @override
  Widget build(BuildContext context) => DashboardWaveHeader(
    palette: uppFilesPalette,
    modal: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 16, 12, 16),
      child: Row(
        children: [
          const Icon(Icons.upload_file_outlined, color: Colors.white, size: 28),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFFF2E8F8),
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

class UppFileImportDialog extends StatefulWidget {
  final UppFileDefinition file;
  final UppFilesRepository repository;
  final String fileName;
  final Uint8List bytes;
  const UppFileImportDialog({
    super.key,
    required this.file,
    required this.repository,
    required this.fileName,
    required this.bytes,
  });
  @override
  State<UppFileImportDialog> createState() => _UppFileImportDialogState();
}

class _UppFileImportDialogState extends State<UppFileImportDialog> {
  UppCsvFile? _file;
  UppFileImport? _job;
  int _uploaded = 0;
  bool _busy = true, _applying = false, _conflict = false;
  String _stage = 'Reading CSV', _error = '';
  final _number = NumberFormat.decimalPattern('en');
  String _n(int value) => _number.format(value);
  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare({bool fresh = false}) async {
    setState(() {
      _busy = true;
      _error = '';
      _conflict = false;
    });
    try {
      _file ??= await UppFileCsv.parse(
        widget.file,
        widget.bytes,
        onProgress: (rows) {
          if (mounted) setState(() => _stage = 'Reading ${_n(rows)} records');
        },
      );
      if (fresh) {
        _job = null;
        _uploaded = 0;
      }
      _job ??= await widget.repository.beginImport(
        widget.file,
        widget.fileName,
        _file!.hash,
        _file!.rows.length,
      );
      while (_uploaded < _file!.rows.length) {
        if (mounted) {
          setState(
            () => _stage =
                'Uploading ${_n(_uploaded)} / ${_n(_file!.rows.length)}',
          );
        }
        final end = (_uploaded + DataBatchConfig.batchSize).clamp(
          0,
          _file!.rows.length,
        );
        await widget.repository.stage(
          widget.file,
          _job!.id,
          _file!.rows.sublist(_uploaded, end),
        );
        _uploaded = end;
      }
      if (_job!.status != 'reviewed' && _job!.status != 'applied') {
        if (mounted) setState(() => _stage = 'Validating complete file');
        _job = await widget.repository.validate(widget.file, _job!.id);
        if (_job!.status != 'reviewed' && _job!.status != 'applied') {
          throw StateError('The file could not be validated. Please retry.');
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = uppFileError(error);
          _conflict = error is PostgrestException && error.code == 'PT409';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    setState(() {
      _applying = true;
      _error = '';
    });
    try {
      _job = await widget.repository.apply(widget.file, _job!.id);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = uppFileError(error);
          _conflict = error is PostgrestException && error.code == 'PT409';
        });
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _busy || _applying, applied = _job?.status == 'applied';
    final reviewed = _job?.status == 'reviewed' || applied;
    return PopScope(
      canPop: !waiting,
      child: Dialog(
        backgroundColor: Colors.white,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(23)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 570),
          child: Column(
            children: [
              UppFileDialogHeader(
                title: applied ? 'Import completed' : 'Import file',
                subtitle: widget.fileName,
                onClose: waiting
                    ? null
                    : () => Navigator.of(context).pop(applied),
              ),
              if (waiting) const LinearProgressIndicator(minHeight: 3),
              if (_error.isNotEmpty)
                Container(
                  width: double.infinity,
                  color: const Color(0xFFFFF3F2),
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _error,
                    style: const TextStyle(
                      color: Color(0xFFB42318),
                      fontSize: 12,
                    ),
                  ),
                ),
              Expanded(
                child: _busy
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(strokeWidth: 3),
                            const SizedBox(height: 20),
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(_stage, textAlign: TextAlign.center),
                            ),
                          ],
                        ),
                      )
                    : reviewed && _error.isEmpty
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF2EAF7),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Icon(
                                applied
                                    ? Icons.task_alt
                                    : Icons.fact_check_outlined,
                                color: uppFilesPalette.accent,
                                size: 34,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              applied
                                  ? 'Your file has replaced the previous data'
                                  : 'Your file is ready to import',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF3F294C),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              widget.file.title,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF81708C),
                              ),
                            ),
                            const SizedBox(height: 22),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF6F0F9),
                                border: Border.all(
                                  color: uppFilesPalette.border,
                                ),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    _n(_job!.expected),
                                    style: TextStyle(
                                      fontSize: 34,
                                      fontWeight: FontWeight.w800,
                                      color: uppFilesPalette.accent,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    applied
                                        ? 'Records now available'
                                        : 'Validated records',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF665A6E),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              applied
                                  ? 'Only records from this file are now available for calculations and export.'
                                  : 'Import replaces all existing records in this dataset. Records absent from this file will be removed.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.6,
                                color: Color(0xFF665A6E),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              applied
                                  ? 'The import completed successfully.'
                                  : 'Other UPP files are unchanged. If replacement fails, the previous data stays intact.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                height: 1.6,
                                color: Color(0xFF81708C),
                              ),
                            ),
                          ],
                        ),
                      )
                    : const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'The import could not be prepared. Retry to continue.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    TextButton(
                      style: AppButtonColors.plain,
                      onPressed: waiting
                          ? null
                          : () => Navigator.of(context).pop(applied),
                      child: Text(applied ? 'Done' : 'Close'),
                    ),
                    if (_error.isNotEmpty && !waiting)
                      OutlinedButton(
                        style: AppButtonColors.plain,
                        onPressed: () => _prepare(fresh: _conflict),
                        child: Text(_conflict ? 'Restart import' : 'Retry'),
                      ),
                    if (reviewed && !applied && _error.isEmpty)
                      FilledButton.icon(
                        key: const ValueKey('upp-file-apply'),
                        style: FilledButton.styleFrom(
                          backgroundColor: uppFilesPalette.accent,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: waiting ? null : _apply,
                        icon: const Icon(Icons.check, size: 18),
                        label: Text(
                          _applying ? 'Replacing data…' : 'Import & replace',
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
