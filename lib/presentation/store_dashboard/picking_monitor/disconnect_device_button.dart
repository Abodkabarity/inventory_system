import 'dart:async';
import 'package:flutter/material.dart';
import 'picking_monitor_controller.dart';
import 'picking_monitor_models.dart';
import 'picking_monitor_page.dart';
import '../../../core/utils/store_branch_identity_registry.dart';

class DisconnectDeviceButton extends StatelessWidget {
  final String branch;
  final MonitorSection section;
  final PickingMonitorController controller;
  const DisconnectDeviceButton({
    super.key,
    required this.branch,
    required this.section,
    required this.controller,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: SelectionContainer.disabled(
      child: OutlinedButton.icon(
        onPressed: () => showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _DisconnectDialog(
            branch: branch,
            section: section,
            controller: controller,
          ),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xffb3261e),
          backgroundColor: const Color(0xfffff5f4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          minimumSize: const Size(0, 44),
          side: const BorderSide(color: Color(0xffe8b6b2)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        icon: const Icon(Icons.link_off_rounded, size: 18),
        label: const Text(
          'Disconnect device',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    ),
  );
}

class _DisconnectDialog extends StatefulWidget {
  final String branch;
  final MonitorSection section;
  final PickingMonitorController controller;
  const _DisconnectDialog({
    required this.branch,
    required this.section,
    required this.controller,
  });
  @override
  State<_DisconnectDialog> createState() => _DisconnectDialogState();
}

class _DisconnectDialogState extends State<_DisconnectDialog> {
  final note = TextEditingController();
  bool checked = false, busy = false;
  String error = '';
  late final String date = widget.controller.date;
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || !checked || note.text.trim().length < 3) return;
    setState(() => busy = true);
    try {
      await widget.controller.repository.disconnectDevice(
        widget.branch,
        date,
        widget.section.category,
        widget.section.offlineGeneration,
        note.text.trim(),
      );
      if (mounted) Navigator.pop(context);
      unawaited(widget.controller.refresh());
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = pickingError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: SelectionArea(
      child: AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Disconnect offline device'),
        content: SizedBox(
          width: 430,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${StoreBranchIdentityRegistry.displayName(widget.branch)} · ${widget.section.category}',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Unsynced scans and Qty exist only on the old device. They cannot be transferred automatically. Its later uploads will be blocked. Existing batch reservations will be retained.',
                ),
                SelectionContainer.disabled(
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: checked,
                    onChanged: busy
                        ? null
                        : (v) => setState(() => checked = v == true),
                    title: const Text(
                      'I checked the prepared pieces and arranged the handoff.',
                    ),
                  ),
                ),
                SelectionContainer.disabled(
                  child: TextField(
                    controller: note,
                    enabled: !busy,
                    maxLength: 500,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Handoff note',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                if (error.isNotEmpty)
                  Text(error, style: const TextStyle(color: Colors.red)),
              ],
            ),
          ),
        ),
        actions: [
          SelectionContainer.disabled(
            child: TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              style: TextButton.styleFrom(foregroundColor: Colors.black),
              child: const Text('Cancel'),
            ),
          ),
          SelectionContainer.disabled(
            child: FilledButton(
              onPressed: busy || !checked || note.text.trim().length < 3
                  ? null
                  : submit,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xffb3261e),
                foregroundColor: Colors.white,
              ),
              child: Text(
                busy ? 'Disconnecting…' : 'Disconnect & allow handoff',
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
