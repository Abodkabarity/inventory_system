import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'picking_monitor_repository.dart';
import 'stock_file_stub.dart'
    if (dart.library.js_interop) 'stock_file_web.dart';

const _ink = Color(0xff302044);
const _teal = Color(0xff086873);
const _red = Color(0xffa42c22);
String stockTime(DateTime t) => DateFormat(
  'dd MMM yyyy, h:mm a',
  'en_US',
).format(t.toUtc().add(const Duration(hours: 4)));

class StockImportDialog extends StatefulWidget {
  final StockImportRepository repository;
  final Future<Map<String, dynamic>?> Function() choose;
  const StockImportDialog({
    super.key,
    required this.repository,
    this.choose = pickLedgerFile,
  });
  @override
  State<StockImportDialog> createState() => _StockImportDialogState();
}

class _StockImportDialogState extends State<StockImportDialog> {
  Map<String, dynamic>? file, request;
  String error = '', progress = '';
  bool uncertain = false;
  bool get busy => progress.isNotEmpty;
  String failure(Object e) {
    if (e is FormatException) return e.message;
    if (e is PostgrestException &&
        ['PT409', '42501', '22023'].contains(e.code)) {
      return e.message;
    }
    return 'Could not verify the report. Check your connection and try again.';
  }

  Future<void> select() async {
    if (busy) return;
    setState(() {
      file = null;
      request = null;
      error = '';
      progress = 'Checking the report…';
    });
    try {
      final selected = await widget.choose();
      if (selected == null || !mounted) return;
      if (selected['error'] != null) {
        throw FormatException(selected['error'].toString());
      }
      final meta = await widget.repository.stockRequest({
        'p_action': 'preview',
      });
      if (!mounted) return;
      final time = DateTime.parse(selected['fileTime'] as String);
      final uae = time.toUtc().add(const Duration(hours: 4));
      final now = DateTime.parse(meta['server_time'] as String).toUtc();
      final day = uae.toIso8601String().substring(0, 10);
      if (day != meta['day'] ||
          time.isAfter(now.add(const Duration(minutes: 1))) ||
          (now.add(const Duration(hours: 4)).hour >= 21 && uae.hour < 21)) {
        throw const FormatException(
          'Choose a fresh Main Virtual report downloaded today in the current work cycle.',
        );
      }
      file = selected;
      request = {
        'p_action': 'publish',
        'p_request_id': const Uuid().v4(),
        'p_date': day,
        'p_file_time': selected['fileTime'],
        'p_source_hash': selected['hash'],
        'p_data': selected['rows'],
        'p_expected_rows': selected['count'],
        'p_totals': selected['totals'],
        'p_expected_revision': meta['revision'],
      };
    } catch (e) {
      error = failure(e);
    } finally {
      if (mounted) setState(() => progress = '');
    }
  }

  Future<void> submit() async {
    final data = request;
    if (busy || data == null) return;
    setState(() {
      error = '';
      progress = uncertain ? 'Checking import status…' : 'Importing stock…';
    });
    try {
      final receipt = await widget.repository.stockRequest(
        uncertain
            ? {'p_action': 'status', 'p_request_id': data['p_request_id']}
            : data,
      );
      if (!mounted) return;
      if (uncertain && receipt['status'] == 'not_found') {
        uncertain = false;
        error = 'Import not confirmed. Retry with the same file.';
        return;
      }
      if (receipt['committed'] != true ||
          receipt['request_id'] != data['p_request_id'] ||
          receipt['rows'] != data['p_expected_rows'] ||
          receipt['source_sha256'] != data['p_source_hash'] ||
          receipt['report_date'] != data['p_date']) {
        throw StateError('Receipt mismatch');
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      if (!uncertain &&
          e is PostgrestException &&
          ['PT409', '42501', '22023', '22P02', '22008'].contains(e.code)) {
        error = failure(e);
        request = null;
      } else {
        uncertain = true;
        error =
            'Connection interrupted. Check the import status before trying again.';
      }
    } finally {
      if (mounted) setState(() => progress = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = file;
    return PopScope(
      canPop: !busy,
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Icon(Icons.upload_file_rounded, color: _teal, size: 30),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Import STK Ledger Batch',
                        style: TextStyle(
                          color: _ink,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'Choose today’s Main Virtual report from ERP with By Batch enabled. Existing preparation and scans will stay in place.',
                  style: TextStyle(
                    color: Color(0xff50566c),
                    fontSize: 15,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xffc9dfe2)),
                    color: const Color(0xfff4fafb),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (f != null) ...[
                        Text(
                          f['name'] as String,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _ink,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'File modified · ${stockTime(DateTime.parse(f['fileTime'] as String))} UAE',
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 24,
                          runSpacing: 8,
                          children: [
                            for (final entry in {
                              'Products': 'products',
                              'Batches': 'batches',
                              'Rows': 'count',
                            }.entries)
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    NumberFormat.decimalPattern(
                                      'en',
                                    ).format(f[entry.value]),
                                    style: const TextStyle(
                                      color: _teal,
                                      fontSize: 19,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(entry.key),
                                ],
                              ),
                          ],
                        ),
                        const Divider(height: 28),
                      ],
                      OutlinedButton.icon(
                        onPressed: busy || uncertain ? null : select,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _teal,
                          backgroundColor: Colors.white,
                          minimumSize: const Size(0, 44),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.folder_open_rounded),
                        label: Text(f == null ? 'Choose file' : 'Change file'),
                      ),
                    ],
                  ),
                ),
                if (busy) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(
                    color: _teal,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  const SizedBox(height: 8),
                  Text(progress),
                ],
                if (error.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      style: const TextStyle(
                        color: _red,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => Navigator.pop(context, false),
                      child: Text(uncertain ? 'Close' : 'Cancel'),
                    ),
                    FilledButton.icon(
                      onPressed: busy || request == null ? null : submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: _teal,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(124, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: Icon(
                        uncertain ? Icons.refresh : Icons.file_upload_outlined,
                      ),
                      label: Text(uncertain ? 'Check status' : 'Import'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

List<Map<String, dynamic>> stockShortages(Object exception) {
  if (exception is! PostgrestException || exception.code != 'PT409') {
    return const [];
  }
  try {
    final raw = exception.details;
    final data = raw is String ? jsonDecode(raw) : raw;
    if (data is Map && data['stock_shortages'] is List) {
      return List<Map<String, dynamic>>.from(data['stock_shortages'] as List);
    }
  } catch (_) {
    return const [];
  }
  return const [];
}

enum StockShortageAction { importStock, exportExcluding }

class StockShortageDialog extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  final bool canImport;
  final bool canExclude;
  final int previouslyExcluded;
  const StockShortageDialog({
    super.key,
    required this.rows,
    required this.canImport,
    this.canExclude = false,
    this.previouslyExcluded = 0,
  });
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(14),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720, maxHeight: 580),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Unable to export — Insufficient stock',
              style: TextStyle(
                color: _red,
                fontWeight: FontWeight.w800,
                fontSize: 20,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${rows.length} products need stock. No transfer was saved. Quantities are in BOX.',
            ),
            if (canExclude) ...[
              const SizedBox(height: 10),
              Text(
                previouslyExcluded == 0
                    ? 'Export the other products without those listed below. Preparation and scan counts will stay saved.'
                    : 'Earlier exclusions will stay excluded from this file. You can also exclude the products below.',
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Flexible(
              child: SelectionArea(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "${r['name']} · ${r['code']}",
                            style: const TextStyle(
                              color: _ink,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 24,
                            runSpacing: 6,
                            children: [
                              Text("Required  ${r['required']}"),
                              Text("Available  ${r['available']}"),
                              Text(
                                "Short  ${r['short']}",
                                style: const TextStyle(
                                  color: _red,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            const Divider(height: 22),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 12,
              runSpacing: 10,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
                if (canImport)
                  OutlinedButton.icon(
                    onPressed: () =>
                        Navigator.pop(context, StockShortageAction.importStock),
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Import latest stock'),
                  ),
                if (canExclude)
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(
                      context,
                      StockShortageAction.exportExcluding,
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: _teal,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Export without these products'),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
