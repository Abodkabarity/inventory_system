import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../../widgets/dashboard_theme.dart';
import 'picking_monitor_models.dart';
import 'picking_monitor_repository.dart';
import 'picking_monitor_page.dart';
import 'picking_depth_surface.dart';

class PickingCorrectionHistoryDialog extends StatefulWidget {
  final MonitorItem item;
  final String branch;
  final PickingMonitorRepository repository;
  const PickingCorrectionHistoryDialog({
    super.key,
    required this.item,
    required this.branch,
    required this.repository,
  });
  @override
  State<PickingCorrectionHistoryDialog> createState() => _HistoryState();
}

class _HistoryState extends State<PickingCorrectionHistoryDialog> {
  final entries = <Map<String, dynamic>>[];
  bool busy = false, loaded = false;
  int? before;
  String error = '';
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.repository.correctionHistory(
        widget.item.lineId!,
        before: before,
      );
      if (!mounted) return;
      final page = List<Map<String, dynamic>>.from(result['entries'] as List);
      setState(() {
        final ids = entries.map((e) => e['id']).toSet();
        entries.addAll(page.where((e) => !ids.contains(e['id'])));
        before = (result['next_before'] as num?)?.toInt();
        loaded = true;
        error = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = pickingError(e);
          if (e is PostgrestException && e.code == '42501') {
            entries.clear();
            before = null;
            loaded = false;
          }
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    child: Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(23)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 740),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DashboardWaveHeader(
              palette: pickingPalette,
              modal: true,
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'CORRECTION HISTORY',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 10,
                              letterSpacing: 1.4,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            widget.item.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            '${StoreBranchIdentityRegistry.displayName(widget.branch)} · ${widget.item.code}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SelectionContainer.disabled(
                      child: IconButton(
                        tooltip: 'Close history',
                        onPressed: () => Navigator.pop(context),
                        style: IconButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (entries.isEmpty && !busy && error.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(30),
                        child: Column(
                          children: [
                            Icon(
                              Icons.history_rounded,
                              size: 42,
                              color: Color(0xff957cb9),
                            ),
                            SizedBox(height: 12),
                            Text(
                              'No corrections yet',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Store Qty changes will appear here with their author and time.',
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    for (final e in entries) _entry(e),
                    if (error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          error,
                          style: const TextStyle(color: Color(0xffb3261e)),
                        ),
                      ),
                    if (busy)
                      const Padding(
                        padding: EdgeInsets.all(22),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (!busy && (before != null || error.isNotEmpty))
                      Center(
                        child: SelectionContainer.disabled(
                          child: OutlinedButton.icon(
                            onPressed: load,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.black,
                            ),
                            icon: const Icon(Icons.expand_more),
                            label: Text(
                              error.isNotEmpty
                                  ? 'Try again'
                                  : 'Earlier corrections',
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 18),
              child: Text(
                'Times shown in UAE time. Original preparation records are retained.',
                style: TextStyle(fontSize: 11, color: Colors.black54),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _entry(Map<String, dynamic> e) {
    final at = DateTime.tryParse(
      '${e['at']}',
    )?.toUtc().add(const Duration(hours: 4));
    final note = '${e['note'] ?? ''}', actor = '${e['actor'] ?? 'Store team'}';
    final plainNote = note.startsWith('$actor: ')
        ? note.substring(actor.length + 2)
        : note;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: PickingDepthSurface(
        color: const Color(0xfff8f6fc),
        radius: 16,
        depth: 4,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 5,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    actor,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    at == null
                        ? ''
                        : '${DateFormat('dd MMM yyyy · h:mm a').format(at)} UAE',
                    style: const TextStyle(fontSize: 11, color: Colors.black54),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _quantity(e, 'before')),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      color: Color(0xff8c73af),
                    ),
                  ),
                  Expanded(child: _quantity(e, 'after')),
                ],
              ),
              if (plainNote.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    plainNote,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xff4c405d),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quantity(Map<String, dynamic> e, String key) {
    final batches = List<Map<String, dynamic>>.from(
      e['${key}_batches'] as List? ?? [],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          key == 'before' ? 'BEFORE' : 'AFTER',
          style: const TextStyle(fontSize: 10, color: Colors.black54),
        ),
        Text(
          'Qty ${e['${key}_qty']}',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        Text('${e['${key}_outcome']}', style: const TextStyle(fontSize: 11)),
        for (final b in batches)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Batch ${b['batch_no'] ?? ''} · Qty ${b['qty']}',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ),
      ],
    );
  }
}
