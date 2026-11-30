import 'package:flutter/material.dart';

import '../../../domain/entities/inventory_page.dart';
import '../../widgets/retained_page_stack.dart';

/// Keeps Overview and Branch Setting after their first visit. Other pages close
/// normally when leaving them, including pages with their own access gates.
class InventoryOverviewStack extends StatefulWidget {
  const InventoryOverviewStack({
    super.key,
    required this.selectedPage,
    required this.pageBuilder,
  });

  final InventoryPageType selectedPage;
  final Widget Function(BuildContext, InventoryPageType) pageBuilder;

  @override
  State<InventoryOverviewStack> createState() => _InventoryOverviewStackState();
}

class _InventoryOverviewStackState extends State<InventoryOverviewStack> {
  Widget? _branchSettingsPage;

  Widget _buildPage(BuildContext context, InventoryPageType page) {
    if (page == InventoryPageType.branchSetting) {
      // The dashboard's existing builder uses its currently selected page.
      // Retain the actual Branch Setting widget while another page is selected.
      if (widget.selectedPage == page) {
        _branchSettingsPage = widget.pageBuilder(context, page);
      }
      return _branchSettingsPage ?? const SizedBox.shrink();
    }
    return widget.pageBuilder(context, page);
  }

  @override
  Widget build(BuildContext context) => RetainedPageStack<InventoryPageType>(
    pages: [
      InventoryPageType.stockManagement,
      InventoryPageType.branchSetting,
      if (widget.selectedPage != InventoryPageType.stockManagement &&
          widget.selectedPage != InventoryPageType.branchSetting)
        widget.selectedPage,
    ],
    selectedPage: widget.selectedPage,
    pageBuilder: _buildPage,
  );
}
