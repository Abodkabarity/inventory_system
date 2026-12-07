import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/utils/doh_drug_export.dart';
import '../../../core/config/data_batch_config.dart';
import '../../../core/utils/doh_drug_workbook.dart';
import '../../../domain/entities/doh_drug.dart';
import 'doh_drug_report.dart';

class DohDrugImportDialog extends StatefulWidget {
  final DohDrugRepository repository;
  final String fileName;
  final Uint8List bytes;
  const DohDrugImportDialog({
    super.key,
    required this.repository,
    required this.fileName,
    required this.bytes,
  });
  @override
  State<DohDrugImportDialog> createState() => _DohDrugImportDialogState();
}

class _DohDrugImportDialogState extends State<DohDrugImportDialog> {
  DohDrugFile? _file;
  DohDrugImport? _job;
  List<DohDrugChange> _changes = [];
  String _stage = 'Reading workbook', _error = '';
  int _uploaded = 0;
  bool _busy = true, _applying = false, _exporting = false, _conflict = false;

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
      _file ??= await DohDrugWorkbook.parse(
        widget.bytes,
        onProgress: (count) {
          if (mounted) setState(() => _stage = 'Reading $count drug records');
        },
      );
      final file = _file!;
      if (fresh) {
        _job = null;
        _uploaded = 0;
      }
      _job ??= await widget.repository.beginImport(
        fileName: widget.fileName,
        fileHash: file.hash,
        releaseDate: file.releaseDate,
        effectiveDate: file.effectiveDate,
        rowCount: file.rows.length,
      );
      while (_uploaded < file.rows.length) {
        if (mounted) {
          setState(
            () =>
                _stage = 'Uploading preview · $_uploaded / ${file.rows.length}',
          );
        }
        final end = (_uploaded + DataBatchConfig.batchSize).clamp(
          0,
          file.rows.length,
        );
        await widget.repository.stageRows(
          _job!.id,
          file.rows.sublist(_uploaded, end),
        );
        _uploaded = end;
      }
      if (mounted) {
        setState(() => _stage = 'Comparing the complete file with the catalog');
      }
      _job = await widget.repository.review(
        _job!.id,
        onProgress: (done, total) {
          if (mounted && total > 0) {
            setState(() => _stage = 'Comparing records · $done / $total');
          }
        },
      );
      _changes = await widget.repository.changes(_job!);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _conflict = error is PostgrestException && error.code == 'PT409';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    if (_job == null || _busy || _applying) return;
    setState(() {
      _applying = true;
      _error = '';
    });
    try {
      _job = await widget.repository.apply(_job!.id);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _conflict = error is PostgrestException && error.code == 'PT409';
        });
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final applied = _job?.status == 'applied';
    final reviewed = _job?.status == 'reviewed' || applied;
    final waiting = _busy || _applying;
    return PopScope(
      canPop: !waiting,
      child: Dialog(
        backgroundColor: Colors.white,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1028, maxHeight: 820),
          child: Column(
            children: [
              DohDrugDialogHeader(
                title: applied ? 'Import completed' : 'Review import',
                subtitle: widget.fileName,
                onClose: waiting
                    ? null
                    : () => Navigator.of(context).pop(applied),
              ),
              if (waiting)
                LinearProgressIndicator(
                  value: _file != null && _stage.startsWith('Uploading')
                      ? _uploaded / _file!.rows.length
                      : null,
                  minHeight: 3,
                ),
              if (_error.isNotEmpty)
                Container(
                  width: double.infinity,
                  color: const Color(0xFFFFF4F2),
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _error,
                    style: const TextStyle(
                      color: Color(0xFFB42318),
                      fontSize: 12,
                    ),
                  ),
                ),
              if (applied)
                Container(
                  width: double.infinity,
                  color: const Color(0xFFEAF7F0),
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    '${_job!.count('added')} added · ${_job!.count('updated')} updated · ${_job!.count('removed')} removed · ${_job!.count('code_changed')} codes changed · before-and-after report saved.',
                    style: const TextStyle(
                      color: Color(0xFF166747),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Expanded(
                child: _busy
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox.square(
                              dimension: 36,
                              child: CircularProgressIndicator(strokeWidth: 3),
                            ),
                            const SizedBox(height: 20),
                            Text(_stage, textAlign: TextAlign.center),
                          ],
                        ),
                      )
                    : reviewed && _error.isEmpty
                    ? DohDrugReport(job: _job!, changes: _changes)
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _conflict
                                ? 'Create a fresh preview to compare against the latest catalog.'
                                : 'The import could not be prepared. Check the file and retry.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.black,
                      ),
                      onPressed: waiting
                          ? null
                          : () => Navigator.of(context).pop(applied),
                      child: Text(applied ? 'Done' : 'Close'),
                    ),
                    if (!waiting && _error.isNotEmpty)
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.black,
                        ),
                        onPressed: () => _prepare(fresh: _conflict),
                        child: Text(
                          _conflict ? 'Create fresh preview' : 'Retry',
                        ),
                      ),
                    if (reviewed && _error.isEmpty)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.black,
                        ),
                        onPressed: _exporting || waiting
                            ? null
                            : () async {
                                setState(() => _exporting = true);
                                try {
                                  await DohDrugExport.report(_job!, _changes);
                                } catch (error) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(_message(error))),
                                    );
                                  }
                                } finally {
                                  if (mounted) {
                                    setState(() => _exporting = false);
                                  }
                                }
                              },
                        icon: const Icon(Icons.download_outlined, size: 18),
                        label: Text(
                          _exporting ? 'Exporting…' : 'Export report',
                        ),
                      ),
                    if (reviewed && !applied && _error.isEmpty)
                      FilledButton.icon(
                        key: const ValueKey('doh-apply-import'),
                        style: FilledButton.styleFrom(
                          backgroundColor: dohDrugPalette.accent,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: waiting ? null : _apply,
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: Text(_applying ? 'Applying…' : 'Apply updates'),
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

String _message(Object error) => switch (error) {
  PostgrestException() => error.message,
  FormatException() => error.message,
  StateError() => error.message.toString(),
  _ => 'Could not complete the request. Please try again.',
};
