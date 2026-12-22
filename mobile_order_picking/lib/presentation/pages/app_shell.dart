import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../verification/verification_controller.dart';
import '../../verification/verification_page.dart';
import '../../verification/work_mode_page.dart';
import '../../core/date_utils_uae.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/app_theme.dart';
import '../bloc/mobile_order_bloc.dart';
import 'branch_select_page.dart';
import 'category_select_page.dart';
import 'login_page.dart';
import 'pick_list_page.dart';
import '../widgets/picking_snack_bar.dart';
import '../../updates/android_updates.dart';
import '../../updates/update_checkpoint.dart';

class AppShell extends StatefulWidget {
  final VerificationController Function()? verificationFactory;
  final AndroidUpdates? updates;
  const AppShell({super.key, this.verificationFactory, this.updates});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  Widget _updateCheckpoint(Widget page) {
    final updates = widget.updates;
    return updates == null
        ? page
        : UpdateCheckpoint(updates: updates, child: page);
  }

  VoidCallback? get _manualUpdate {
    final updates = widget.updates;
    return updates == null
        ? null
        : () => unawaited(updates.check(manual: true));
  }

  String? _mode;
  VerificationController? _verification;
  StreamSubscription<void>? _updateAuth;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final updates = widget.updates;
    if (updates != null) {
      _updateAuth = updates.source.sessionChanges.listen((_) {
        unawaited(updates.check());
      });
      unawaited(updates.resumed());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_updateAuth?.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bloc = context.read<MobileOrderBloc>();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      bloc.add(WorkspaceSuspended());
    } else if (state == AppLifecycleState.resumed) {
      bloc.add(WorkspaceResumed());
      final updates = widget.updates;
      if (updates != null) unawaited(updates.resumed());
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<MobileOrderBloc, MobileOrderState>(
      listenWhen: (previous, current) =>
          (previous.status == MobileOrderStatus.picking &&
              (current.status != MobileOrderStatus.picking ||
                  previous.categoryLease?.id != current.categoryLease?.id)) ||
          (previous.status != current.status &&
              (current.status == MobileOrderStatus.unauthenticated ||
                  current.status == MobileOrderStatus.authenticating)),
      listener: (context, state) {
        FocusManager.instance.primaryFocus?.unfocus();
        Navigator.of(context).popUntil((route) => route.isFirst);
      },
      builder: (context, state) {
        if (state.status == MobileOrderStatus.unauthenticated) {
          _mode = null;
          _verification = null;
          return const LoginPage();
        }

        if (state.status == MobileOrderStatus.authenticating) {
          return const LoginPage();
        }

        if (state.status == MobileOrderStatus.booting) {
          return const LoadingPage(text: 'Opening store picking...');
        }

        if (state.status == MobileOrderStatus.verificationOnly) {
          _mode = 'verify';
          _verification ??=
              widget.verificationFactory?.call() ??
              VerificationController(
                SupabaseVerificationGateway(Supabase.instance.client),
                ymd(operationalDateUae()),
                activeCycleDate: () => ymd(operationalDateUae()),
              );
          return VerificationPage(
            controller: _verification!,
            updateCheckpoint: widget.updates == null ? null : _updateCheckpoint,
            onCheckForUpdates: _manualUpdate,
            onHome: () =>
                context.read<MobileOrderBloc>().add(LogoutRequested()),
          );
        }
        if (_mode == 'verify') {
          return VerificationPage(
            controller: _verification!,
            updateCheckpoint: widget.updates == null ? null : _updateCheckpoint,
            onCheckForUpdates: _manualUpdate,
            verifierNames: state.pickerNames,
            onHome: () => setState(() {
              _mode = null;
              _verification = null;
            }),
          );
        }
        if (_mode == null &&
            state.status == MobileOrderStatus.branchSelection) {
          return _updateCheckpoint(
            Stack(
              children: [
                WorkModePage(
                  onCheckForUpdates: _manualUpdate,
                  onPrepare: () => setState(() => _mode = 'prepare'),
                  onVerify: () => setState(() {
                    _mode = 'verify';
                    final date = ymd(operationalDateUae());
                    _verification = VerificationController(
                      SupabaseVerificationGateway(Supabase.instance.client),
                      date,
                      activeCycleDate: () => ymd(operationalDateUae()),
                    );
                  }),
                  onLogout: () =>
                      context.read<MobileOrderBloc>().add(LogoutRequested()),
                ),
                _MessageBanner(state: state),
              ],
            ),
          );
        }
        final Widget page;
        if (state.status == MobileOrderStatus.categorySelection) {
          page = const CategorySelectPage();
        } else if (state.status == MobileOrderStatus.picking) {
          page = const PickListPage();
        } else {
          page = BranchSelectPage(onHome: () => setState(() => _mode = null));
        }

        return PopScope(
          canPop: state.status == MobileOrderStatus.branchSelection,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            context.read<MobileOrderBloc>().add(
              state.status == MobileOrderStatus.picking
                  ? BackToCategorySelection()
                  : BranchesRequested(date: state.date),
            );
          },
          child: Stack(
            children: [
              page,
              _MessageBanner(state: state),
              if (state.busyMessage.isNotEmpty &&
                  state.status != MobileOrderStatus.picking)
                _BusyOverlay(message: state.busyMessage),
            ],
          ),
        );
      },
    );
  }
}

class LoadingPage extends StatelessWidget {
  final String text;

  const LoadingPage({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [AppTheme.blue, AppTheme.deepBlue],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          child: Card(
            elevation: 14,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 18),
                  Text(
                    text,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.navy,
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

class _BusyOverlay extends StatelessWidget {
  final String message;

  const _BusyOverlay({required this.message});

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: Stack(
        children: [
          ModalBarrier(
            dismissible: false,
            color: Colors.black.withValues(alpha: 0.18),
          ),
          Center(
            child: Material(
              elevation: 18,
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 18,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                    const SizedBox(width: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240),
                      child: Text(
                        message,
                        style: const TextStyle(
                          color: AppTheme.navy,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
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
  }
}

class _MessageBanner extends StatefulWidget {
  final MobileOrderState state;

  const _MessageBanner({required this.state});

  @override
  State<_MessageBanner> createState() => _MessageBannerState();
}

class _MessageBannerState extends State<_MessageBanner> {
  Timer? _expiry;
  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(covariant _MessageBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.error != widget.state.error ||
        oldWidget.state.info != widget.state.info) {
      _scheduleExpiry();
    }
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    final error = widget.state.error, info = widget.state.info;
    if (error.isEmpty && info.isEmpty) return;
    _expiry = Timer(pickingMessageDuration, () {
      if (!mounted) return;
      final bloc = context.read<MobileOrderBloc>();
      if (bloc.state.error == error && bloc.state.info == info) {
        bloc.add(MessageCleared());
      }
    });
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final isError = state.error.isNotEmpty;
    final text = isError ? state.error : state.info;
    if (text.isEmpty) return const SizedBox.shrink();

    final color = isError ? Colors.red : AppTheme.mint;
    final icon = isError ? Icons.error_outline : Icons.check_circle_outline;

    return Positioned(
      top: MediaQuery.paddingOf(context).top + 8,
      left: 14,
      right: 14,
      child: Material(
        elevation: 16,
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isError ? Colors.red.shade50 : const Color(0xffecfdf5),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: isError
                        ? Colors.red.shade800
                        : Colors.green.shade800,
                    fontWeight: FontWeight.w800,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () =>
                    context.read<MobileOrderBloc>().add(MessageCleared()),
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    color: isError
                        ? Colors.red.shade700
                        : Colors.green.shade700,
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
