import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../auth/bloc/auth_bloc.dart';
import '../../auth/bloc/auth_event.dart';
import '../../auth/bloc/auth_state.dart';

class StoreLogoutButton extends StatefulWidget {
  const StoreLogoutButton({super.key});

  @override
  State<StoreLogoutButton> createState() => _StoreLogoutButtonState();
}

class _StoreLogoutButtonState extends State<StoreLogoutButton> {
  bool confirming = false, requested = false;

  Future<void> logout() async {
    final auth = context.read<AuthBloc>();
    if (confirming || requested || auth.state.isSigningOut) return;
    setState(() => confirming = true);
    try {
      final confirmed = await _confirmLogout(context);
      if (!mounted || !confirmed || auth.state.isSigningOut) return;
      setState(() => requested = true);
      auth.add(AuthLogoutRequested());
    } finally {
      if (mounted) setState(() => confirming = false);
    }
  }

  Future<bool> _confirmLogout(BuildContext context) async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
            contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
            actionsPadding: const EdgeInsets.fromLTRB(22, 10, 22, 20),
            title: const Row(
              children: [
                _StoreLogoutDialogIcon(),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Log out?',
                    style: TextStyle(
                      color: Color(0xFF172033),
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            content: Text(
              'You will return to the sign-in page. Save your work before logging out.',
              style: const TextStyle(
                color: Color(0xFF64748B),
                height: 1.45,
                fontWeight: FontWeight.w600,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF475569),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFDC2626),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text(
                  'Log out',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AuthBloc, AuthState>(
      listenWhen: (previous, current) =>
          previous.isSigningOut && previous.status != current.status,
      listener: (context, state) {
        if (state.status == AuthStatus.failure) {
          setState(() => requested = false);
          final messenger = ScaffoldMessenger.of(context);
          messenger.clearSnackBars();
          messenger.removeCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 5),
              content: Text(
                state.error ?? 'Logout failed. Please try again.',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
              backgroundColor: const Color(0xFFDC2626),
            ),
          );
          return;
        }

        if (state.status == AuthStatus.idle) {
          context.go('/login');
        }
      },
      builder: (context, state) {
        final loading = state.isSigningOut || requested;

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: loading || confirming ? null : logout,
            borderRadius: BorderRadius.circular(17),
            child: Ink(
              width: double.infinity,
              height: 56,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFFF7F7), Color(0xFFFEF2F2)],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: const Color(0xFFFECACA)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x12DC2626),
                    blurRadius: 14,
                    offset: Offset(0, 5),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: const Color(0xFFFEE2E2)),
                      ),
                      child: loading
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.3,
                                color: Color(0xFFDC2626),
                              ),
                            )
                          : const Icon(
                              Icons.logout_rounded,
                              size: 19,
                              color: Color(0xFFDC2626),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            loading ? 'Logging out...' : 'Log out',
                            style: const TextStyle(
                              color: Color(0xFFB91C1C),
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (!loading)
                            const Text(
                              'Return to sign in',
                              style: TextStyle(
                                color: Color(0xFF9F5555),
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!loading)
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 15,
                        color: Color(0xFFDC2626),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StoreLogoutDialogIcon extends StatelessWidget {
  const _StoreLogoutDialogIcon();

  @override
  Widget build(BuildContext context) => Container(
    width: 42,
    height: 42,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: const Color(0xFFFEF2F2),
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: const Color(0xFFFECACA)),
    ),
    child: const Icon(Icons.logout_rounded, color: Color(0xFFDC2626), size: 21),
  );
}
