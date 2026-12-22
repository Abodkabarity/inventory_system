import 'package:flutter/material.dart';
import 'workspace_visuals.dart';

class WorkModePage extends StatelessWidget {
  final VoidCallback onPrepare, onVerify, onLogout;
  final VoidCallback? onCheckForUpdates;
  const WorkModePage({
    super.key,
    required this.onPrepare,
    required this.onVerify,
    required this.onLogout,
    this.onCheckForUpdates,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xfff5fbff),
    appBar: AppBar(
      backgroundColor: const Color(0xfffbfdff),
      surfaceTintColor: Colors.transparent,
      title: const Text(
        'Store workspace',
        style: TextStyle(
          fontFamily: 'Roboto',
          color: workspaceNavy,
          fontWeight: FontWeight.w800,
          fontSize: 25,
        ),
      ),
      actions: [
        if (onCheckForUpdates != null)
          IconButton(
            tooltip: 'Check for updates',
            onPressed: onCheckForUpdates,
            icon: const Icon(
              Icons.system_update_outlined,
              color: workspaceNavy,
            ),
          ),
        IconButton(
          tooltip: 'Logout',
          onPressed: onLogout,
          icon: const Icon(Icons.logout, color: workspaceNavy),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: WorkspaceBackdrop(
      child: WorkspaceEntrance(
        child: SingleChildScrollView(
          child: Column(
            children: [
              const PharmacyBanner(),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 650),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Choose your work',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            color: workspaceNavy,
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.8,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: 36,
                          height: 5,
                          decoration: BoxDecoration(
                            color: workspaceTeal,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Preparation and verification are handled by different people.',
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 16,
                            height: 1.5,
                            color: workspaceMuted,
                          ),
                        ),
                        const SizedBox(height: 26),
                        _mode(
                          'Order Preparation',
                          'Open submitted orders, scan products and prepare reserved batches.',
                          Icons.inventory_2_outlined,
                          const Color(0xff087be1),
                          onPrepare,
                        ),
                        const SizedBox(height: 20),
                        _mode(
                          'Verification Scanning',
                          'Scan prepared products and enter the quantities you count.',
                          Icons.fact_check_outlined,
                          workspaceTeal,
                          onVerify,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _mode(
    String title,
    String description,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) => WorkspaceWavePanel(
    color: color,
    padding: EdgeInsets.zero,
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(26),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 25),
          child: Row(
            children: [
              WorkspaceIcon(icon, color: color, size: 62),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: workspaceNavy,
                        fontSize: 22,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      description,
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: workspaceMuted,
                        fontSize: 15,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.arrow_forward, color: color, size: 22),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
