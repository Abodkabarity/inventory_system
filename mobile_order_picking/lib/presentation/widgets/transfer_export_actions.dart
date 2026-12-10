import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/transfer_excel_exporter.dart';
import '../../domain/entities.dart';
import '../bloc/mobile_order_bloc.dart';
import 'picking_snack_bar.dart';

class TransferExportActions extends StatefulWidget {
  final TransferExcelExporter? exporter;
  const TransferExportActions({super.key, this.exporter});
  @override
  State<TransferExportActions> createState() => _TransferExportActionsState();
}

class _TransferExportActionsState extends State<TransferExportActions> {
  PickCategory? _exporting;

  Future<void> _export(PickCategory category) async {
    if (_exporting != null) return;
    final bloc = context.read<MobileOrderBloc>();
    final branch = bloc.state.selectedBranch, date = bloc.state.date;
    if (!bloc.state.isCategoryCompleted(category)) return;
    setState(() => _exporting = category);
    try {
      final rows = await bloc.repository.fetchTransferExport(
        branch: branch,
        date: date,
        category: category,
      );
      if (!mounted ||
          bloc.state.selectedBranch != branch ||
          bloc.state.date != date) {
        return;
      }
      if (rows.isEmpty) {
        _message('No positive prepared Qty in ${category.label} to export.');
        return;
      }
      final exporter = widget.exporter ?? TransferExcelExporter();
      final bytes = await exporter.build(rows);
      if (!mounted ||
          bloc.state.selectedBranch != branch ||
          bloc.state.date != date) {
        return;
      }
      final saved = await exporter.save(
        bytes,
        TransferExcelExporter.fileName(branch, category),
      );
      if (mounted && saved) {
        _message('${category.label} Excel saved.', success: true);
      }
    } on PostgrestException catch (e) {
      if (!mounted) return;
      _message(switch (e.code) {
        'PT409' =>
          'Complete upload, verification scanning and any Store review before exporting ${category.label}.',
        '42501' => 'This order is unavailable or your access has changed.',
        _ => 'Could not load the export. Please try again.',
      });
    } on TimeoutException {
      if (mounted) _message('Connection timed out. Please try again.');
    } catch (_) {
      if (mounted) {
        _message('Could not save Excel. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _exporting = null);
    }
  }

  void _message(String text, {bool success = false}) {
    final messenger = ScaffoldMessenger.of(context);
    if (!success) {
      showPickingSnackBar(messenger, text);
      return;
    }
    messenger.clearSnackBars();
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: pickingMessageDuration,
        backgroundColor: const Color(0xff21824c),
        content: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<MobileOrderBloc>().state;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Transfer Excel',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        const SizedBox(height: 5),
        const Text(
          'Available after every item in the section is uploaded.',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final category in PickCategory.values) ...[
              if (category == PickCategory.general) const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  key: ValueKey('export-${category.label}'),
                  onPressed:
                      _exporting == null && state.isCategoryCompleted(category)
                      ? () => _export(category)
                      : null,
                  style: FilledButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: const Color(0xff14613e),
                    disabledBackgroundColor: const Color(0xffe2e8e4),
                    disabledForegroundColor: const Color(0xff606a64),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 15,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: _exporting == category
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.file_download_outlined, size: 20),
                  label: Text(category.label, maxLines: 1),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
