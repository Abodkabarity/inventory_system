import 'package:flutter/material.dart';
import 'export_section_finish.dart';
import 'picking_monitor_controller.dart';
import 'picking_monitor_models.dart';
import 'picking_monitor_page.dart' show pickingError;

/// Operator acknowledgement of files already uploaded to ERP; Excel stays separate.
class FinishSectionsDialog extends StatefulWidget {
  final MonitorBranch branch;
  final PickingMonitorController controller;
  final String orderDate;
  const FinishSectionsDialog({
    super.key,
    required this.branch,
    required this.controller,
    required this.orderDate,
  });
  @override
  State<FinishSectionsDialog> createState() => _FinishSectionsDialogState();
}

class _FinishSectionsDialogState extends State<FinishSectionsDialog> {
  static const ink = Color(0xff23364b);
  static const accent = Color(0xff60798c);
  List<ExportSectionFinish> sections = [];
  final selected = <String>{};
  bool loading = true, saving = false;
  String error = '';

  @override
  void initState() {
    super.initState();
    if (widget.branch.finishSections.isNotEmpty) {
      sections = widget.branch.finishSections;
      loading = false;
    } else {
      load();
    }
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = '';
      selected.clear();
    });
    try {
      final result = await widget.controller.finishSectionsState(
        widget.branch.branch,
        widget.orderDate,
      );
      if (mounted) setState(() => sections = result);
    } catch (e) {
      if (mounted) setState(() => error = pickingError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> save(List<ExportSectionFinish> chosen) async {
    if (saving || loading || chosen.isEmpty) return;
    setState(() {
      saving = true;
      error = '';
    });
    try {
      await widget.controller.finishSections(
        widget.branch.branch,
        widget.orderDate,
        chosen,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = pickingError(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final remaining = sections.where((s) => !s.finished).toList();
    final allReady = remaining.isNotEmpty && remaining.every((s) => s.ready);
    final chosen = remaining.where((s) => selected.contains(s.scope)).toList();
    return PopScope(
      canPop: !saving,
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 540,
            maxHeight: MediaQuery.sizeOf(context).height - 48,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 16, 16),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xffedf2f6),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: const Icon(
                        Icons.done_all_rounded,
                        color: accent,
                        size: 25,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Finish sections',
                            style: TextStyle(
                              color: ink,
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.branch.displayName,
                            style: const TextStyle(
                              color: accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: saving ? null : () => Navigator.pop(context),
                      tooltip: 'Close',
                      icon: const Icon(Icons.close, size: 21),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Confirm only the sections you have uploaded to ERP.',
                        style: TextStyle(
                          color: ink,
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Excel export is separate. Each section is finished independently.',
                        style: TextStyle(
                          color: Color(0xff61728a),
                          fontSize: 12,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (loading)
                        const Padding(
                          padding: EdgeInsets.all(28),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else
                        ...sections.map(sectionRow),
                      if (!loading && sections.isEmpty && error.isEmpty)
                        const Text('No order sections are available.'),
                      if (error.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xfffff1ef),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            error,
                            style: const TextStyle(
                              color: Color(0xffb42318),
                              height: 1.4,
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: saving ? null : load,
                            child: const Text('Reload sections'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xffe7edf2))),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('finish-all-branch'),
                      style: FilledButton.styleFrom(
                        backgroundColor: ink,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed:
                          loading || saving || !allReady || error.isNotEmpty
                          ? null
                          : () => save(remaining),
                      icon: const Icon(Icons.done_all, size: 20),
                      label: Text(saving ? 'Saving...' : 'Finish All Branch'),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: saving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          key: const ValueKey('confirm-finish-selected'),
                          style: FilledButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed:
                              loading ||
                                  saving ||
                                  chosen.isEmpty ||
                                  error.isNotEmpty
                              ? null
                              : () => save(chosen),
                          child: const Text('Confirm selected'),
                        ),
                      ],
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

  Widget sectionRow(ExportSectionFinish section) {
    final checked = selected.contains(section.scope);
    final enabled = section.ready && !section.finished && !saving;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: section.finished
            ? const Color(0xffedf2f6)
            : checked
            ? const Color(0xfff0f6fa)
            : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: checked ? accent : const Color(0xffdde5ed)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled
              ? () => setState(() {
                  checked
                      ? selected.remove(section.scope)
                      : selected.add(section.scope);
                })
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 14, 14, 14),
            child: Row(
              children: [
                Checkbox(
                  key: ValueKey('finish-scope:${section.scope}'),
                  value: section.finished || checked,
                  activeColor: accent,
                  onChanged: enabled
                      ? (v) => setState(() {
                          v == true
                              ? selected.add(section.scope)
                              : selected.remove(section.scope);
                        })
                      : null,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 5,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            section.scope,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: ink,
                            ),
                          ),
                          if (section.finished)
                            const Text(
                              'Finished ✓',
                              style: TextStyle(
                                color: accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        section.finished
                            ? '${section.products} order products'
                            : section.ready
                            ? 'Ready to finish · ${section.products} products'
                            : 'Complete preparation, scanning and review first.',
                        style: TextStyle(
                          color: section.ready || section.finished
                              ? const Color(0xff61728a)
                              : const Color(0xff9b650c),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  section.scope == 'Fridge'
                      ? Icons.ac_unit
                      : section.scope == 'Medicine'
                      ? Icons.medication_outlined
                      : Icons.inventory_2_outlined,
                  color: accent,
                  size: 21,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
