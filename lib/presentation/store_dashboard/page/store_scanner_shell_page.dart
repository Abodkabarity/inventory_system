import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/store_branch_identity_registry.dart';
import '../picking_monitor/store_verification_page.dart';

/// Scanner accounts never construct StoreShell or any of its background queries.
class StoreScannerShellPage extends StatefulWidget {
  final Widget? verification;
  final Future<void> Function()? onLogout;
  final Future<void> Function()? loadMetadata;
  const StoreScannerShellPage({
    super.key,
    this.verification,
    this.onLogout,
    this.loadMetadata,
  });
  @override
  State<StoreScannerShellPage> createState() => _StoreScannerShellPageState();
}

class _StoreScannerShellPageState extends State<StoreScannerShellPage> {
  bool signingOut = false;
  @override
  void initState() {
    super.initState();
    if (widget.loadMetadata != null) {
      widget.loadMetadata!();
    } else {
      _loadMetadata();
    }
  }

  Future<void> _loadMetadata() async {
    try {
      final client = Supabase.instance.client;
      final account = client.auth.currentUser?.id;
      final rows = await client.rpc('store_scanner_branch_metadata') as List;
      if (mounted && client.auth.currentUser?.id == account) {
        StoreBranchIdentityRegistry.groups.value = {
          for (final row in rows)
            '${row['branch_name']}'.trim().toUpperCase():
                '${row['branch_group'] ?? ''}',
        };
      }
    } catch (_) {
      // Display labels must not block scanning. Raw branch keys remain unchanged.
    }
  }

  Future<void> logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Sign out?'),
        content: const Text(
          'Saved counts remain on this device. Use the same account to continue.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff0874ed),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => signingOut = true);
    try {
      if (widget.onLogout != null) {
        await widget.onLogout!();
      } else {
        await Supabase.instance.client.auth.signOut();
      }
    } finally {
      if (mounted) setState(() => signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xfff4f9ff),
    body: Column(
      children: [
        Material(
          color: Colors.white,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.fact_check_outlined,
                    color: Color(0xff0874ed),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Verification workspace',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: signingOut ? null : logout,
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(child: widget.verification ?? const StoreVerificationPage()),
      ],
    ),
  );
}
