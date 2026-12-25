import 'package:flutter/material.dart';

import '../../../domain/entities/inventory_page.dart';
import '../../widgets/retained_page_stack.dart';

/// Keeps Overview, configuration pages and the APK upload after their first visit. Other pages close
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
  final _configuration = <InventoryPageType, Widget>{};

  Widget _buildPage(BuildContext context, InventoryPageType page) {
    if (page == InventoryPageType.additionalSetting ||
        page == InventoryPageType.branchSetting ||
        page == InventoryPageType.appUpdates) {
      // The dashboard's existing builder uses its currently selected page.
      if (widget.selectedPage == page) {
        _configuration[page] = widget.pageBuilder(context, page);
      }
      return _configuration[page] ?? const SizedBox.shrink();
    }
    return widget.pageBuilder(context, page);
  }

  @override
  Widget build(BuildContext context) => RetainedPageStack<InventoryPageType>(
    pages: [
      InventoryPageType.stockManagement,
      InventoryPageType.branchSetting,
      InventoryPageType.additionalSetting,
      InventoryPageType.appUpdates,
      if (widget.selectedPage != InventoryPageType.stockManagement &&
          widget.selectedPage != InventoryPageType.branchSetting &&
          widget.selectedPage != InventoryPageType.additionalSetting &&
          widget.selectedPage != InventoryPageType.appUpdates)
        widget.selectedPage,
    ],
    selectedPage: widget.selectedPage,
    pageBuilder: _buildPage,
  );
}
