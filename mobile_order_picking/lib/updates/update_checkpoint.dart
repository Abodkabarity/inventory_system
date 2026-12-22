import 'dart:async';

import 'package:flutter/material.dart';

import 'android_updates.dart';

/// Place at a workspace boundary where an update cannot interrupt an editor.
class UpdateCheckpoint extends StatefulWidget {
  const UpdateCheckpoint({
    super.key,
    required this.updates,
    required this.child,
  });
  final AndroidUpdates updates;
  final Widget child;

  @override
  State<UpdateCheckpoint> createState() => _UpdateCheckpointState();
}

class _UpdateCheckpointState extends State<UpdateCheckpoint> {
  DialogRoute<void>? _dialog;
  bool _scheduled = false;
  AndroidUpdates get updates => widget.updates;

  @override
  void initState() {
    super.initState();
    updates.addListener(_schedule);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _show();
      unawaited(updates.resumed());
    });
  }

  void _schedule() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _show();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _show() {
    if (updates.release == null) {
      final route = _dialog;
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
      final message = updates.message;
      if (message != null && ModalRoute.of(context)?.isCurrent == true) {
        updates.consumeMessage();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
      return;
    }
    if (_dialog != null || ModalRoute.of(context)?.isCurrent != true) return;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(updates: updates),
    );
    _dialog = route;
    unawaited(
      Navigator.of(context, rootNavigator: true).push(route).whenComplete(() {
        if (_dialog == route) _dialog = null;
      }),
    );
  }

  @override
  void dispose() {
    updates.removeListener(_schedule);
    final route = _dialog;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _UpdateDialog extends StatelessWidget {
  const _UpdateDialog({required this.updates});
  final AndroidUpdates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final release = updates.release;
      if (release == null) return const SizedBox.shrink();
      final required = updates.requiredNow;
      final busy = updates.downloading || updates.installing;
      final colors = Theme.of(context).colorScheme;
      final size = (release.size / 1048576).toStringAsFixed(1);
      final downloaded = (updates.progress / 1048576).toStringAsFixed(1);
      return PopScope(
        canPop: false,
        child: AlertDialog(
          scrollable: true,
          constraints: const BoxConstraints(maxWidth: 500),
          title: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Image.asset(
                    'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png',
                    width: 32,
                    height: 32,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(child: Text('New update available')),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Store Picking · ${required ? 'Required' : 'Optional'}'),
              const SizedBox(height: 10),
              Text('Version ${updates.device?.name ?? ''} → ${release.name}'),
              Text('$size MB'),
              if (release.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(release.notes),
              ],
              if (updates.downloading) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value: updates.progress / release.size,
                  semanticsLabel: 'Update download',
                ),
                const SizedBox(height: 6),
                Text('$downloaded of $size MB'),
              ],
              if (updates.installing)
                const LinearProgressIndicator(
                  semanticsLabel: 'Preparing Android installer',
                ),
              if (updates.message != null) ...[
                const SizedBox(height: 14),
                Text(updates.message!),
              ],
            ],
          ),
          actions: [
            if (updates.downloading)
              TextButton(
                onPressed: updates.cancelDownload,
                child: const Text('Pause download'),
              ),
            if (!required && !busy)
              TextButton(
                onPressed: updates.later,
                child: Text(updates.useOffline ? 'Continue working' : 'Later'),
              ),
            if (!busy)
              FilledButton(
                onPressed: updates.checking
                    ? null
                    : (updates.ready ? updates.install : updates.download),
                child: Text(
                  updates.ready
                      ? (updates.permissionRequired
                            ? 'Open Android settings'
                            : 'Install update')
                      : (updates.message != null
                            ? 'Retry download'
                            : 'Update now'),
                ),
              ),
          ],
        ),
      );
    },
  );
}
