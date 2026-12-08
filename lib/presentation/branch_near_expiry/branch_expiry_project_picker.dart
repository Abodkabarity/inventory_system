import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/utils/store_branch_identity_registry.dart';
import '../../domain/entities/branch_near_expiry.dart';
import 'branch_expiry_style.dart';

class BranchExpiryProjectPicker extends StatefulWidget {
  final String branchName;
  final BranchExpirySnapshot Function() snapshot;
  final bool startCreating;
  final Future<String?> Function(String) onCreate;
  final Future<void> Function(String) onDelete;
  final Future<void> Function(BranchExpiryProjectUndo, DateTime) onUndo;
  final Future<void> Function() onRefresh;
  final String? Function() errorMessage;
  const BranchExpiryProjectPicker({
    super.key,
    required this.branchName,
    required this.snapshot,
    this.startCreating = false,
    required this.onCreate,
    required this.onDelete,
    required this.onUndo,
    required this.onRefresh,
    required this.errorMessage,
  });
  @override
  State<BranchExpiryProjectPicker> createState() =>
      _BranchExpiryProjectPickerState();
}

class _BranchExpiryProjectPickerState extends State<BranchExpiryProjectPicker> {
  final _name = TextEditingController();
  late bool _creating =
      widget.startCreating || widget.snapshot().projects.isEmpty;
  bool _busy = false, _needsRefresh = false;
  String? _error;
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool showProjects = false,
  }) async {
    if (_busy) return;
    final hadProjects = widget.snapshot().projects.isNotEmpty;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      _error = widget.errorMessage();
    } catch (_) {
      _error = 'Could not complete this action. Refresh and try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _needsRefresh = _error != null;
      if (widget.snapshot().projects.isEmpty) {
        _creating = true;
      } else if (!hadProjects || (showProjects && _error == null)) {
        _creating = false;
      }
    });
  }

  Future<void> _create() async {
    if (_busy || _needsRefresh || _name.text.trim().isEmpty) return;
    await _run(() async {
      final id = await widget.onCreate(_name.text.trim());
      if (id != null && mounted) Navigator.pop(context, id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot();
    final projects = snapshot.projects;
    final productsByProject = <String, Set<String>>{};
    for (final entry in snapshot.entries) {
      productsByProject
          .putIfAbsent(entry.sessionId, () => {})
          .add(entry.itemCode);
    }
    final blocked = _busy || _needsRefresh || snapshot.confirmed;
    return PopScope(
      canPop: !_busy,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_busy) Navigator.pop(context);
          },
        },
        child: Focus(
          autofocus: true,
          child: Dialog(
            key: const ValueKey('expiry-project-picker'),
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            clipBehavior: Clip.antiAlias,
            insetPadding: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 680,
                maxHeight: MediaQuery.sizeOf(context).height - 32,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(22, 18, 10, 18),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0xFF173D56),
                          Color(0xFF286D8E),
                          ExpiryStyle.primary,
                        ],
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.folder_copy_outlined,
                          color: Colors.white,
                          size: 28,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _creating
                                    ? 'New Near Check project'
                                    : 'Choose a project',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              ValueListenableBuilder<Map<String, String>>(
                                valueListenable:
                                    StoreBranchIdentityRegistry.groups,
                                builder: (_, _, _) => Text(
                                  '${StoreBranchIdentityRegistry.displayName(widget.branchName)} · ${DateFormat('MMMM yyyy').format(snapshot.month)}',
                                  style: const TextStyle(
                                    color: Color(0xFFDCEEF7),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close projects',
                          onPressed: _busy
                              ? null
                              : () => Navigator.pop(context),
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF1F2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _error!,
                            style: const TextStyle(
                              color: Color(0xFF9B3038),
                              height: 1.4,
                            ),
                          ),
                          TextButton.icon(
                            key: const ValueKey('expiry-picker-refresh'),
                            onPressed: _busy
                                ? null
                                : () => _run(
                                    widget.onRefresh,
                                    showProjects: true,
                                  ),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.black,
                            ),
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Check latest projects'),
                          ),
                        ],
                      ),
                    ),
                  if (snapshot.confirmed)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        'This month is confirmed. Projects are read only.',
                        style: TextStyle(color: ExpiryStyle.ink),
                      ),
                    ),
                  Flexible(
                    fit: FlexFit.loose,
                    child: _creating
                        ? SingleChildScrollView(
                            padding: const EdgeInsets.all(22),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  projects.isEmpty
                                      ? 'Enter a project name to start your Near Check.'
                                      : 'Give your new project a clear name.',
                                  style: const TextStyle(
                                    color: ExpiryStyle.muted,
                                    height: 1.5,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                TextField(
                                  key: const ValueKey(
                                    'expiry-new-project-name',
                                  ),
                                  controller: _name,
                                  autofocus: true,
                                  enabled: !blocked,
                                  decoration: ExpiryStyle.input('Project name'),
                                  textInputAction: TextInputAction.done,
                                  onChanged: (_) => setState(() {}),
                                  onSubmitted: (_) => _create(),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            padding: const EdgeInsets.all(20),
                            itemCount: projects.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, index) {
                              final project = projects[index];
                              final id = '${project['id']}';
                              final open = const [
                                'draft',
                                'imported',
                              ].contains(project['status']);
                              final count = productsByProject[id]?.length ?? 0;
                              return Material(
                                color: const Color(0xFFF5FAFE),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: const BorderSide(
                                    color: Color(0xFFD6E6F2),
                                  ),
                                ),
                                child: InkWell(
                                  key: ValueKey('expiry-picker-project-$id'),
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: blocked || !open
                                      ? null
                                      : () => Navigator.pop(context, id),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      10,
                                      6,
                                      10,
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.folder_outlined,
                                          color: ExpiryStyle.teal,
                                          size: 24,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '${project['name']}',
                                                style: const TextStyle(
                                                  color: ExpiryStyle.ink,
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              const SizedBox(height: 5),
                                              Text(
                                                '$count ${count == 1 ? 'product' : 'products'} · ${open ? 'Click to start scanning' : 'Read only'}',
                                                style: const TextStyle(
                                                  color: ExpiryStyle.muted,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (snapshot.projectDeleteReady)
                                          IconButton(
                                            key: ValueKey(
                                              'expiry-picker-delete-$id',
                                            ),
                                            tooltip:
                                                'Delete project "${project['name']}"',
                                            onPressed: blocked
                                                ? null
                                                : () => _run(
                                                    () => widget.onDelete(id),
                                                  ),
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              color: Color(0xFFB63742),
                                              size: 20,
                                            ),
                                          ),
                                        if (open)
                                          const Padding(
                                            padding: EdgeInsets.symmetric(
                                              horizontal: 6,
                                            ),
                                            child: Icon(
                                              Icons.arrow_forward_rounded,
                                              color: ExpiryStyle.teal,
                                              size: 20,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  if (snapshot.projectUndo != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECF6FD),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Project "${snapshot.projectUndo!.name}" deleted.',
                              style: const TextStyle(
                                color: ExpiryStyle.ink,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            key: const ValueKey('expiry-picker-undo'),
                            onPressed: blocked
                                ? null
                                : () => _run(
                                    () => widget.onUndo(
                                      snapshot.projectUndo!,
                                      snapshot.month,
                                    ),
                                  ),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.black,
                            ),
                            icon: const Icon(Icons.undo, size: 18),
                            label: const Text('Undo'),
                          ),
                        ],
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: ExpiryStyle.line)),
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.black,
                          ),
                          onPressed: _busy
                              ? null
                              : () {
                                  if (_creating && projects.isNotEmpty) {
                                    setState(() => _creating = false);
                                  } else {
                                    Navigator.pop(context);
                                  }
                                },
                          child: Text(
                            _creating && projects.isNotEmpty
                                ? 'Back to projects'
                                : 'Cancel',
                          ),
                        ),
                        FilledButton.icon(
                          key: ValueKey(
                            _creating
                                ? 'expiry-picker-create'
                                : 'expiry-picker-new',
                          ),
                          onPressed:
                              blocked ||
                                  (_creating && _name.text.trim().isEmpty)
                              ? null
                              : _creating
                              ? _create
                              : () => setState(() => _creating = true),
                          style: FilledButton.styleFrom(
                            backgroundColor: ExpiryStyle.primary,
                            foregroundColor: Colors.white,
                          ),
                          icon: Icon(
                            _creating
                                ? Icons.qr_code_scanner
                                : Icons.create_new_folder_outlined,
                            size: 18,
                          ),
                          label: Text(
                            _busy
                                ? 'Please wait…'
                                : _creating
                                ? 'Create project'
                                : 'New project',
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
      ),
    );
  }
}
