import '../../../core/config/online_overview_local_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

import '../../../core/theme/app_colors.dart';
import '../../../domain/entities/inventory_page.dart';
import '../../auth/bloc/auth_bloc.dart';
import '../../auth/bloc/auth_event.dart';
import '../../auth/bloc/auth_state.dart';
import '../bloc/inventory_bloc.dart';
import '../bloc/inventory_event.dart';
import '../bloc/inventory_state.dart';
import '../page/store_app_release_page.dart';
import 'branch_tracker_badge_controller.dart';
import 'stock_management_navigation.dart';

class InventoryDrawer extends StatefulWidget {
  const InventoryDrawer({super.key})
    : viewPage = null,
      onViewSelected = null,
      categoryOnly = false;

  const InventoryDrawer.view({
    super.key,
    required InventoryPageType selectedPage,
    required ValueChanged<InventoryPageType> onSelected,
  }) : viewPage = selectedPage,
       onViewSelected = onSelected,
       categoryOnly = false;

  const InventoryDrawer.category({
    super.key,
    required InventoryPageType selectedPage,
    required ValueChanged<InventoryPageType> onSelected,
  }) : viewPage = selectedPage,
       onViewSelected = onSelected,
       categoryOnly = true;

  final InventoryPageType? viewPage;
  final ValueChanged<InventoryPageType>? onViewSelected;
  final bool categoryOnly;

  @override
  State<InventoryDrawer> createState() => _InventoryDrawerState();
}

class _InventoryDrawerState extends State<InventoryDrawer> {
  late final BranchTrackerBadgeController _trackerBadge;
  int get _trackerCount => _trackerBadge.count;
  bool get _trackerLoading => _trackerBadge.loading;

  RealtimeChannel? _trackerChannel;

  bool _orderManagementExpanded = true;
  bool _operationsExpanded = true;
  bool _analyticsExpanded = true;
  bool _configurationExpanded = true;
  bool _uppAnalysisExpanded = true;

  static const String _trackerLastSeenKey = 'inventory_tracker_last_seen_at';

  static const Set<InventoryPageType> _orderManagementPages = {
    InventoryPageType.dailyOrder,
    InventoryPageType.maxAdjustment,
    InventoryPageType.formulary,
    InventoryPageType.assortment,
    InventoryPageType.tma,
  };

  static const Set<InventoryPageType> _operationsPages = {
    InventoryPageType.additionalOrders,
    InventoryPageType.itemsTracker,
    InventoryPageType.allocation,
    InventoryPageType.stockCheck,
    InventoryPageType.nearExpirySubmissions,
    InventoryPageType.branchSubmissionTracker,
    InventoryPageType.branchesTracker,
  };

  static const Set<InventoryPageType> _analyticsPages = {
    InventoryPageType.mismatch,
    InventoryPageType.additionalOrderAnalysis,
    InventoryPageType.orderEditAnalysis,
    InventoryPageType.shortage,
    InventoryPageType.availabilityKpi,
    InventoryPageType.fillRateKpi,
    InventoryPageType.salesReport,
  };

  static const Set<InventoryPageType> _configurationPages = {
    InventoryPageType.branchSetting,
    InventoryPageType.additionalSetting,
    InventoryPageType.appUpdates,
  };

  @override
  void initState() {
    super.initState();

    _trackerBadge = BranchTrackerBadgeController(
      loadCount: (since, inclusive) async {
        final result = await Supabase.instance.client.rpc(
          'get_branch_tracker_badge_count',
          params: {
            'p_since': since.toIso8601String(),
            'p_inclusive': inclusive,
          },
        );
        return (result as num).toInt();
      },
    )..addListener(_onTrackerBadgeChanged);
    if (widget.viewPage == null) {
      _initTrackerBadge();
      _startTrackerRealtime();
    }
  }

  void _onTrackerBadgeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _trackerBadge.dispose();
    if (_trackerChannel != null) {
      Supabase.instance.client.removeChannel(_trackerChannel!);
    }

    super.dispose();
  }

  Future<void> _initTrackerBadge() async {
    final preferences = await SharedPreferences.getInstance();
    final savedValue = preferences.getString(_trackerLastSeenKey);

    final lastSeenAt = savedValue == null
        ? null
        : DateTime.tryParse(savedValue);

    await _trackerBadge.initialize(lastSeenAt);
  }

  Future<void> _markTrackerAsSeen() async {
    final now = DateTime.now();
    final preferences = await SharedPreferences.getInstance();

    await preferences.setString(_trackerLastSeenKey, now.toIso8601String());

    if (!mounted) return;

    _trackerBadge.markSeen(now);
  }

  void _startTrackerRealtime() {
    final client = Supabase.instance.client;

    _trackerChannel = client
        .channel('inventory-drawer-branches-tracker')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'order_edits',
          callback: (_) => _trackerBadge.scheduleRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'max_adj',
          callback: (_) => _trackerBadge.scheduleRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'max_adj_log',
          callback: (_) => _trackerBadge.scheduleRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mismatch_log',
          callback: (_) => _trackerBadge.scheduleRefresh(),
        )
        .subscribe((status, error) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            _trackerBadge.scheduleRefresh();
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.viewPage != null) {
      return _buildDrawer(
        context,
        InventoryState.initial().copyWith(currentPage: widget.viewPage),
      );
    }
    return BlocBuilder<InventoryBloc, InventoryState>(builder: _buildDrawer);
  }

  void _selectPage(BuildContext context, InventoryPageType page) {
    if (widget.onViewSelected case final onSelected?) {
      onSelected(page);
    } else {
      context.read<InventoryBloc>().add(ChangeInventoryPage(page));
    }
  }

  Widget _buildDrawer(BuildContext context, InventoryState state) {
    final viewOnly = widget.viewPage != null;
    final currentPage = state.currentPage;
    return Container(
      width: 290,
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFD),
        border: Border(right: BorderSide(color: Colors.grey.shade200)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 24,
            offset: const Offset(4, 0),
          ),
        ],
      ),
      child: Column(
        children: [
          _Header(
            title: widget.categoryOnly
                ? 'Category Dashboard'
                : 'Inventory Management',
          ),

          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!viewOnly) ...[
                    _menuItem(
                      context: context,
                      state: state,
                      page: InventoryPageType.dashboard,
                      icon: Icons.dashboard_rounded,
                      title: 'Dashboard',
                      standalone: true,
                    ),

                    const SizedBox(height: 14),

                    _drawerSection(
                      title: 'ORDER MANAGEMENT',
                      icon: Icons.shopping_cart_checkout_rounded,
                      expanded: _orderManagementExpanded,
                      active: _orderManagementPages.contains(currentPage),
                      onToggle: () {
                        setState(() {
                          _orderManagementExpanded = !_orderManagementExpanded;
                        });
                      },
                      children: [
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.dailyOrder,
                          icon: Icons.shopping_cart_rounded,
                          title: 'Daily Order',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.maxAdjustment,
                          icon: Icons.trending_up_rounded,
                          title: 'Max Adjustment',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.formulary,
                          icon: Icons.list_alt_rounded,
                          title: 'Formulary',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.assortment,
                          icon: Icons.category_rounded,
                          title: 'Assortment',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.tma,
                          icon: Icons.medication_rounded,
                          title: 'TMA',
                          nested: true,
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    _drawerSection(
                      title: 'OPERATIONS',
                      icon: Icons.settings_suggest_rounded,
                      expanded: _operationsExpanded,
                      active: _operationsPages.contains(currentPage),
                      onToggle: () {
                        setState(() {
                          _operationsExpanded = !_operationsExpanded;
                        });
                      },
                      children: [
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.additionalOrders,
                          icon: Icons.add_shopping_cart_rounded,
                          title: 'Additional Orders',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.itemsTracker,
                          icon: Icons.track_changes_rounded,
                          title: 'Items Tracker',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.allocation,
                          icon: Icons.account_tree_rounded,
                          title: 'Allocation',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.stockCheck,
                          icon: Icons.inventory_2_rounded,
                          title: 'Stock Check',
                          nested: true,
                        ),
                        if (kIsWeb && !widget.categoryOnly)
                          _menuItem(
                            context: context,
                            state: state,
                            page: InventoryPageType.nearExpirySubmissions,
                            icon: Icons.event_available_outlined,
                            title: 'Near Expiry',
                            nested: true,
                          ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.shortage,
                          icon: Icons.production_quantity_limits_rounded,
                          title: 'Shortage',
                          nested: true,
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),
                  ],
                  if (widget.categoryOnly) ...[
                    _drawerSection(
                      title: 'OPERATIONS',
                      icon: Icons.settings_suggest_rounded,
                      expanded: _operationsExpanded,
                      active: currentPage == InventoryPageType.itemsTracker,
                      onToggle: () => setState(
                        () => _operationsExpanded = !_operationsExpanded,
                      ),
                      children: [
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.itemsTracker,
                          icon: Icons.track_changes_rounded,
                          title: 'Items Tracker',
                          nested: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                    StockManagementNavigation(
                      selectedPage: currentPage,
                      showOnlineOverview:
                          !viewOnly &&
                          OnlineOverviewLocalConfig.canAccess(
                            OnlineOverviewLocalConfig.currentUserId,
                          ),
                      onSelected: (page) => _selectPage(context, page),
                    ),

                  const SizedBox(height: 12),

                  _drawerSection(
                    title: 'ANALYTICS & REPORTS',
                    icon: Icons.analytics_rounded,
                    expanded: _analyticsExpanded,
                    active: _analyticsPages.contains(currentPage),
                    onToggle: () {
                      setState(() {
                        _analyticsExpanded = !_analyticsExpanded;
                      });
                    },
                    children: [
                      _menuItem(
                        context: context,
                        state: state,
                        page: InventoryPageType.salesReport,
                        icon: Icons.receipt_long_rounded,
                        title: 'Sales Report',
                        nested: true,
                      ),
                      if (!viewOnly) ...[
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.branchSubmissionTracker,
                          icon: Icons.assignment_late_rounded,
                          title: 'Submission Tracker',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.branchesTracker,
                          icon: Icons.timeline_rounded,
                          title: 'Branches Tracker',
                          badgeCount: _trackerCount,
                          badgeLoading: _trackerLoading,
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.mismatch,
                          icon: Icons.warning_amber_rounded,
                          title: 'Mismatch Report',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.additionalOrderAnalysis,
                          icon: Icons.bar_chart_rounded,
                          title: 'Additional Analysis',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.orderEditAnalysis,
                          icon: Icons.add_chart_rounded,
                          title: 'Order Edit Analysis',
                          nested: true,
                        ),
                      ],
                      if (!widget.categoryOnly) ...[
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.availabilityKpi,
                          icon: Icons.monitor_heart_rounded,
                          title: 'Availability KPI',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.fillRateKpi,
                          icon: Icons.local_shipping_rounded,
                          title: 'Fill Rate KPI',
                          nested: true,
                        ),
                      ],
                    ],
                  ),

                  const SizedBox(height: 12),

                  if (!viewOnly) ...[
                    _drawerSection(
                      title: 'UPP Analysis',
                      icon: Icons.hub_outlined,
                      expanded: _uppAnalysisExpanded,
                      active: {
                        InventoryPageType.uppIndex,
                        InventoryPageType.dohDrug,
                        InventoryPageType.uppFiles,
                        InventoryPageType.uppDeliveryNote,
                        InventoryPageType.uppTibahRefill,
                      }.contains(currentPage),
                      onToggle: () => setState(
                        () => _uppAnalysisExpanded = !_uppAnalysisExpanded,
                      ),
                      children: [
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.uppTibahRefill,
                          icon: Icons.medication_liquid_outlined,
                          title: 'UPP Tibah Refill',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.uppIndex,
                          icon: Icons.link_rounded,
                          title: 'Product Index',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.dohDrug,
                          icon: Icons.medication_outlined,
                          title: 'DOH Drug',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.uppFiles,
                          icon: Icons.folder_copy_outlined,
                          title: 'UPP Files',
                          nested: true,
                        ),
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.uppDeliveryNote,
                          icon: Icons.local_shipping_outlined,
                          title: 'UPP Delivery Note',
                          nested: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (!viewOnly)
                    _drawerSection(
                      title: 'CONFIGURATION',
                      icon: Icons.tune_rounded,
                      expanded: _configurationExpanded,
                      active: _configurationPages.contains(currentPage),
                      onToggle: () {
                        setState(() {
                          _configurationExpanded = !_configurationExpanded;
                        });
                      },
                      children: [
                        _menuItem(
                          context: context,
                          state: state,
                          page: InventoryPageType.branchSetting,
                          icon: Icons.store_rounded,
                          title: 'Branch Setting',
                          nested: true,
                        ),
                        if (widget.viewPage == null && !widget.categoryOnly)
                          _menuItem(
                            context: context,
                            state: state,
                            page: InventoryPageType.additionalSetting,
                            icon: Icons.schedule_rounded,
                            title: 'Additional Setting',
                            nested: true,
                          ),
                        if (widget.viewPage == null && !widget.categoryOnly)
                          StoreAppReleaseAccess(
                            builder: (_) => _menuItem(
                              context: context,
                              state: state,
                              page: InventoryPageType.appUpdates,
                              icon: Icons.system_update_alt_rounded,
                              title: 'App updates',
                              nested: true,
                            ),
                          ),
                      ],
                    ),

                  const SizedBox(height: 12),

                  _DrawerFooter(
                    title: widget.categoryOnly
                        ? 'Category Workspace'
                        : 'Inventory Control',
                  ),

                  const SizedBox(height: 14),

                  const Divider(height: 1, color: Color(0xFFE2E8F0)),

                  const SizedBox(height: 14),

                  _InventoryLogoutButton(
                    workspaceName: widget.categoryOnly
                        ? 'Category Dashboard'
                        : 'Inventory Management',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _drawerSection({
    required String title,
    required IconData icon,
    required bool expanded,
    required bool active,
    required VoidCallback onToggle,
    required List<Widget> children,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      decoration: BoxDecoration(
        color: active
            ? AppColors.primaryColor.withValues(alpha: 0.055)
            : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: active
              ? AppColors.primaryColor.withValues(alpha: 0.20)
              : Colors.grey.shade200,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onToggle,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active
                            ? AppColors.primaryColor.withValues(alpha: 0.12)
                            : const Color(0xFFF1F4F8),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        icon,
                        size: 20,
                        color: active
                            ? AppColors.primaryColor
                            : const Color(0xFF596273),
                      ),
                    ),

                    const SizedBox(width: 12),

                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: active
                              ? AppColors.primaryColor
                              : const Color(0xFF3B4657),
                        ),
                      ),
                    ),

                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 250),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 24,
                        color: active
                            ? AppColors.primaryColor
                            : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            child: expanded
                ? Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Divider(height: 1, color: Colors.grey.shade200),
                      ),

                      const SizedBox(height: 6),

                      ...children,

                      const SizedBox(height: 8),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _menuItem({
    required BuildContext context,
    required InventoryState state,
    required InventoryPageType page,
    required IconData icon,
    required String title,
    int? badgeCount,
    bool badgeLoading = false,
    bool nested = false,
    bool standalone = false,
  }) {
    final selected = state.currentPage == page;
    final showBadge = badgeLoading || ((badgeCount ?? 0) > 0);

    final horizontalPadding = standalone ? 2.0 : 8.0;
    final verticalPadding = standalone ? 3.0 : 2.0;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: verticalPadding,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: () async {
            if (page == InventoryPageType.branchesTracker) {
              await _markTrackerAsSeen();
            }

            if (!context.mounted) return;

            _selectPage(context, page);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 230),
            curve: Curves.easeInOut,
            padding: EdgeInsets.symmetric(
              horizontal: nested ? 13 : 18,
              vertical: standalone ? 15 : 12,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(standalone ? 17 : 14),
              gradient: selected
                  ? LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        AppColors.primaryColor,
                        AppColors.primaryColor.withValues(alpha: 0.82),
                      ],
                    )
                  : null,
              color: selected ? null : Colors.transparent,
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: AppColors.primaryColor.withValues(alpha: 0.23),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 230),
                  width: standalone ? 38 : 34,
                  height: standalone ? 38 : 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? Colors.white.withValues(alpha: 0.18)
                        : nested
                        ? const Color(0xFFF1F4F8)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    icon,
                    size: standalone ? 21 : 19,
                    color: selected ? Colors.white : const Color(0xFF586273),
                  ),
                ),

                SizedBox(width: standalone ? 12 : 10),

                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: standalone ? 15.5 : 14.3,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected ? Colors.white : const Color(0xFF303846),
                    ),
                  ),
                ),

                if (showBadge) ...[
                  const SizedBox(width: 8),
                  _Badge(
                    count: badgeCount ?? 0,
                    loading: badgeLoading,
                    selected: selected,
                  ),
                ],

                if (selected && !showBadge) ...[
                  const SizedBox(width: 8),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 30, 24, 24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.blue.shade50, Colors.white],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Column(
        children: [
          Container(
            width: 122,
            height: 68,
            decoration: const BoxDecoration(
              image: DecorationImage(
                image: AssetImage('assets/images/logo1.png'),
                fit: BoxFit.contain,
              ),
            ),
          ),

          const SizedBox(height: 8),

          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              color: Color(0xFF1F2937),
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: 4),

          Text(
            'Daily Order System',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.grey.shade600,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _DrawerFooter extends StatelessWidget {
  const _DrawerFooter({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.primaryColor.withValues(alpha: 0.08),
            Colors.white,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.primaryColor.withValues(alpha: 0.12),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.primaryColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.verified_user_rounded,
              color: AppColors.primaryColor,
              size: 21,
            ),
          ),

          const SizedBox(width: 11),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF263244),
                  ),
                ),

                const SizedBox(height: 2),

                Text(
                  'Data • Accuracy • Availability',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InventoryLogoutButton extends StatelessWidget {
  const _InventoryLogoutButton({required this.workspaceName});
  final String workspaceName;

  Future<bool> _confirmLogout(BuildContext context) async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
            contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
            actionsPadding: const EdgeInsets.fromLTRB(22, 10, 22, 20),
            title: const Row(
              children: [
                _InventoryLogoutDialogIcon(),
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
              'You will return to the sign-in page. Any unsaved changes in $workspaceName will be lost.',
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
          previous.status != current.status &&
          (previous.isSigningOut || current.status == AuthStatus.failure),
      listener: (context, state) {
        if (state.status == AuthStatus.failure) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.error ?? 'Logout failed. Please try again.'),
              backgroundColor: const Color(0xFFDC2626),
            ),
          );
          return;
        }

        if (!state.isSigningOut) {
          context.go('/login');
        }
      },
      builder: (context, state) {
        final loading = state.isSigningOut;

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: loading
                ? null
                : () async {
                    final confirmed = await _confirmLogout(context);
                    if (!context.mounted || !confirmed) return;
                    context.read<AuthBloc>().add(AuthLogoutRequested());
                  },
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

class _InventoryLogoutDialogIcon extends StatelessWidget {
  const _InventoryLogoutDialogIcon();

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

class _Badge extends StatelessWidget {
  final int count;
  final bool loading;
  final bool selected;

  const _Badge({
    required this.count,
    required this.loading,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return SizedBox(
        width: 17,
        height: 17,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: selected ? Colors.white : AppColors.primaryColor,
        ),
      );
    }

    final text = count > 999 ? '999+' : count.toString();

    return Container(
      constraints: const BoxConstraints(minWidth: 26, minHeight: 23),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: selected
            ? Colors.white.withValues(alpha: 0.24)
            : const Color(0xFFE5484D),
        borderRadius: BorderRadius.circular(999),
      ),
      alignment: Alignment.center,
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}
