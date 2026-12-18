import '../../widgets/inventory_dropdown.dart';
import 'package:daily_order/core/utils/store_branch_identity_registry.dart';
import 'package:daily_order/core/theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:dropdown_search/dropdown_search.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../domain/entities/branch_setting.dart';
import '../../../domain/entities/branch_setting_choices.dart';
import '../../../core/utils/branch_settings_excel_download.dart';
import '../../../core/utils/branch_setting_display.dart';
import '../bloc/inventory_bloc.dart';
import '../bloc/inventory_event.dart';
import '../bloc/inventory_state.dart';
import 'store_app_release_page.dart';

class BranchSettingPage extends StatefulWidget {
  const BranchSettingPage({
    super.key,
    this.exporter = downloadBranchSettingsExcel,
  });

  final Future<void> Function(List<BranchSetting>) exporter;

  @override
  State<BranchSettingPage> createState() => _BranchSettingPageState();
}

class _BranchSettingPageState extends State<BranchSettingPage> {
  static const _allZones = 'All Zones';
  static const _allZoneManagers = 'All Zone Managers';
  static const _allAreas = 'All Areas';
  static const _allTypes = 'All Types';
  static const _allStatuses = 'All Status';
  static const _allOrderDays = 'All Order Days';
  static const _activeStatus = 'Active';
  static const _inactiveStatus = 'Inactive';
  static const _weekdayOptions = [
    _allOrderDays,
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<int> _viewRevision = ValueNotifier(0);
  List<BranchSetting>? _preparedRows;
  Map<String, String>? _preparedGroups;
  final Map<BranchSetting, String> _searchIndex = {};
  List<String> _zones = [], _managers = [], _areas = [], _types = [];
  int _active = 0;
  bool _wasActive = false;
  bool _exporting = false;

  Future<void> _export(List<BranchSetting> rows) async {
    if (_exporting || rows.isEmpty) return;
    final snapshot = List<BranchSetting>.unmodifiable(rows);
    setState(() => _exporting = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      await widget.exporter(snapshot);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to export branch settings. Please try again.',
            ),
            duration: Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _changeFilters(VoidCallback change) {
    change();
    _viewRevision.value++;
  }

  void _prepare(List<BranchSetting> rows) {
    final groups = StoreBranchIdentityRegistry.groups.value;
    if (identical(rows, _preparedRows) && identical(groups, _preparedGroups)) {
      return;
    }
    _preparedRows = rows;
    _preparedGroups = groups;
    _zones = _options(rows.map((b) => b.zone), _allZones);
    _managers = _options(rows.map((b) => b.zoneManager), _allZoneManagers);
    _areas = _options(rows.map((b) => b.area), _allAreas);
    _types = _options(rows.map((b) => b.branchType), _allTypes);
    _active = rows.where((b) => b.isActive).length;
    _searchIndex.clear();
    for (final b in rows) {
      _searchIndex[b] = [
        b.branchName,
        branchSettingDisplayName(b),
        b.branchGroup ?? '',
        b.email,
        b.zone,
        b.zoneManager,
        b.zoneManagerEmail,
        b.area,
        b.branchType,
      ].join('\u0000').toLowerCase();
    }
  }

  String _query = '';
  String _zoneFilter = _allZones;
  String _zoneManagerFilter = _allZoneManagers;
  String _areaFilter = _allAreas;
  String _typeFilter = _allTypes;
  String _statusFilter = _allStatuses;
  String _orderDayFilter = _allOrderDays;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled;
    if (active && !_wasActive) {
      context.read<InventoryBloc>().add(LoadBranchSettings());
    }
    _wasActive = active;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _viewRevision.dispose();
    super.dispose();
  }

  List<BranchSetting> _filter(List<BranchSetting> rows) {
    final q = _query.trim().toLowerCase();
    return rows.where((b) {
      final matchesSearch =
          q.isEmpty || (_searchIndex[b]?.contains(q) ?? false);
      final matchesZone = _zoneFilter == _allZones || b.zone == _zoneFilter;
      final matchesZoneManager =
          _zoneManagerFilter == _allZoneManagers ||
          b.zoneManager == _zoneManagerFilter;
      final matchesArea = _areaFilter == _allAreas || b.area == _areaFilter;
      final matchesType =
          _typeFilter == _allTypes || b.branchType == _typeFilter;
      final matchesStatus =
          _statusFilter == _allStatuses ||
          (_statusFilter == _activeStatus && b.isActive) ||
          (_statusFilter == _inactiveStatus && !b.isActive);
      final matchesOrderDay =
          _orderDayFilter == _allOrderDays ||
          b.orderDays.any((day) => _isSameWeekday(day, _orderDayFilter));
      return matchesSearch &&
          matchesZone &&
          matchesZoneManager &&
          matchesArea &&
          matchesType &&
          matchesStatus &&
          matchesOrderDay;
    }).toList();
  }

  bool _isSameWeekday(String value, String selected) {
    return _weekdayKey(value) == _weekdayKey(selected);
  }

  String _weekdayKey(String value) {
    final cleaned = value.trim().toLowerCase();
    if (cleaned.length <= 3) return cleaned;
    return cleaned.substring(0, 3);
  }

  List<String> _options(Iterable<String> values, String allLabel) {
    final cleaned =
        values.map((v) => v.trim()).where((v) => v.isNotEmpty).toSet().toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [allLabel, ...cleaned];
  }

  Future<void> _openEditor({BranchSetting? branch}) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BlocProvider.value(
        value: context.read<InventoryBloc>(),
        child: _BranchSettingDialog(branch: branch),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, String>>(
        valueListenable: StoreBranchIdentityRegistry.groups,
        builder: (context, _, _) => _buildContent(context),
      );

  Widget _buildContent(BuildContext context) {
    return BlocConsumer<InventoryBloc, InventoryState>(
      listenWhen: (p, c) =>
          p.branchSettingsError != c.branchSettingsError ||
          p.branchSettingsMessage != c.branchSettingsMessage,
      listener: (context, state) {
        if (!_wasActive) return;
        if (state.branchSettingsMessage.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.branchSettingsMessage),
              backgroundColor: const Color(0xff059669),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        if (state.branchSettingsError.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.branchSettingsError),
              backgroundColor: const Color(0xffDC2626),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
      buildWhen: (p, c) =>
          p.branchSettings != c.branchSettings ||
          p.isBranchSettingsLoading != c.isBranchSettingsLoading ||
          p.isBranchSettingsSaving != c.isBranchSettingsSaving,
      builder: (context, state) {
        _prepare(state.branchSettings);
        final header = _Header(
          total: state.branchSettings.length,
          active: _active,
          inactive: state.branchSettings.length - _active,
          onAdd: state.isBranchSettingsSaving ? null : () => _openEditor(),
        );
        return ValueListenableBuilder<int>(
          valueListenable: _viewRevision,
          builder: (context, _, _) {
            final zoneOptions = _zones;
            final zoneManagerOptions = _managers;
            final areaOptions = _areas;
            final typeOptions = _types;
            const statusOptions = [
              _allStatuses,
              _activeStatus,
              _inactiveStatus,
            ];
            final zoneValue = zoneOptions.contains(_zoneFilter)
                ? _zoneFilter
                : _allZones;
            final zoneManagerValue =
                zoneManagerOptions.contains(_zoneManagerFilter)
                ? _zoneManagerFilter
                : _allZoneManagers;
            final areaValue = areaOptions.contains(_areaFilter)
                ? _areaFilter
                : _allAreas;
            final typeValue = typeOptions.contains(_typeFilter)
                ? _typeFilter
                : _allTypes;
            final statusValue = statusOptions.contains(_statusFilter)
                ? _statusFilter
                : _allStatuses;
            final orderDayValue = _weekdayOptions.contains(_orderDayFilter)
                ? _orderDayFilter
                : _allOrderDays;
            _zoneFilter = zoneValue;
            _zoneManagerFilter = zoneManagerValue;
            _areaFilter = areaValue;
            _typeFilter = typeValue;
            _statusFilter = statusValue;
            _orderDayFilter = orderDayValue;
            final rows = _filter(state.branchSettings);

            return Container(
              color: const Color(0xffF4F7FB),
              child: Column(
                children: [
                  header,
                  const StoreAppReleaseLink(),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                      child: LayoutBuilder(
                        builder: (context, constraints) => Column(
                          children: [
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: constraints.maxHeight * .5,
                              ),
                              child: SingleChildScrollView(
                                child: Column(
                                  children: [
                                    _Toolbar(
                                      controller: _searchController,
                                      zoneOptions: zoneOptions,
                                      zoneManagerOptions: zoneManagerOptions,
                                      areaOptions: areaOptions,
                                      typeOptions: typeOptions,
                                      statusOptions: statusOptions,
                                      orderDayOptions: _weekdayOptions,
                                      zoneValue: zoneValue,
                                      zoneManagerValue: zoneManagerValue,
                                      areaValue: areaValue,
                                      typeValue: typeValue,
                                      statusValue: statusValue,
                                      orderDayValue: orderDayValue,
                                      onZoneChanged: (v) => _changeFilters(
                                        () => _zoneFilter = v ?? _allZones,
                                      ),
                                      onZoneManagerChanged: (v) =>
                                          _changeFilters(
                                            () => _zoneManagerFilter =
                                                v ?? _allZoneManagers,
                                          ),
                                      onAreaChanged: (v) => _changeFilters(
                                        () => _areaFilter = v ?? _allAreas,
                                      ),
                                      onTypeChanged: (v) => _changeFilters(
                                        () => _typeFilter = v ?? _allTypes,
                                      ),
                                      onStatusChanged: (v) => _changeFilters(
                                        () => _statusFilter = v ?? _allStatuses,
                                      ),
                                      onOrderDayChanged: (v) => _changeFilters(
                                        () => _orderDayFilter =
                                            v ?? _allOrderDays,
                                      ),
                                      onClearFilters: () {
                                        _changeFilters(() {
                                          _query = '';
                                          _zoneFilter = _allZones;
                                          _zoneManagerFilter = _allZoneManagers;
                                          _areaFilter = _allAreas;
                                          _typeFilter = _allTypes;
                                          _statusFilter = _allStatuses;
                                          _orderDayFilter = _allOrderDays;
                                          _searchController.clear();
                                        });
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: _BranchesTable(
                                rows: rows,
                                exporting: _exporting,
                                onExport: () => _export(rows),
                                searchController: _searchController,
                                onSearch: (value) {
                                  final next = value.trim().toLowerCase();
                                  if (next != _query) {
                                    _changeFilters(() => _query = next);
                                  }
                                },
                                onRefresh: () => context
                                    .read<InventoryBloc>()
                                    .add(LoadBranchSettings()),
                                loading: state.isBranchSettingsLoading,
                                total: state.branchSettings.length,
                                saving: state.isBranchSettingsSaving,
                                onEdit: (branch) => _openEditor(branch: branch),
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
          },
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  final int total;
  final int active;
  final int inactive;
  final VoidCallback? onAdd;

  const _Header({
    required this.total,
    required this.active,
    required this.inactive,
    required this.onAdd,
  });

  Widget _metrics({bool expanded = false}) {
    final metrics = [
      _HeaderMetric(label: 'Total', value: '$total'),
      _HeaderMetric(label: 'Active', value: '$active'),
      _HeaderMetric(label: 'Inactive', value: '$inactive'),
    ];
    return Row(
      mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
      children: [
        for (var i = 0; i < metrics.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          if (expanded)
            Expanded(child: metrics[i])
          else
            SizedBox(width: 90, child: metrics[i]),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final compact = size.maxWidth < 900;
      final add = FilledButton.icon(
        onPressed: onAdd,
        icon: const Icon(Icons.add_business_rounded, size: 18),
        label: const Text('Add Branch'),
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xff2563EB),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        ),
      );
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Branch Setting',
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 24 : 30,
              fontWeight: FontWeight.w900,
            ),
          ),
          if (!compact) ...[
            const SizedBox(height: 5),
            Text(
              'Manage branch limits, order days, submit window, zones, area, and activation.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: .88),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      );
      return Container(
        key: const ValueKey('branch-settings-header'),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 20 : 30,
          vertical: compact ? 18 : 24,
        ),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xff06B6D4), Color(0xff2563EB)],
          ),
        ),
        child: compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(child: title),
                      const SizedBox(width: 8),
                      add,
                    ],
                  ),
                  const SizedBox(height: 14),
                  _metrics(expanded: true),
                ],
              )
            : Row(
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .24),
                      ),
                    ),
                    child: const Icon(
                      Icons.tune_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: 18),
                  Expanded(child: title),
                  const SizedBox(width: 20),
                  _metrics(),
                  const SizedBox(width: 14),
                  add,
                ],
              ),
      );
    },
  );
}

class _HeaderMetric extends StatelessWidget {
  const _HeaderMetric({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey('branch-header-${label.toLowerCase()}'),
    height: 76,
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .16),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white.withValues(alpha: .24)),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: .85),
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 21,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    ),
  );
}

class _Toolbar extends StatelessWidget {
  final TextEditingController controller;
  final List<String> zoneOptions;
  final List<String> zoneManagerOptions;
  final List<String> areaOptions;
  final List<String> typeOptions;
  final List<String> statusOptions;
  final List<String> orderDayOptions;
  final String zoneValue;
  final String zoneManagerValue;
  final String areaValue;
  final String typeValue;
  final String statusValue;
  final String orderDayValue;
  final ValueChanged<String?> onZoneChanged;
  final ValueChanged<String?> onZoneManagerChanged;
  final ValueChanged<String?> onAreaChanged;
  final ValueChanged<String?> onTypeChanged;
  final ValueChanged<String?> onStatusChanged;
  final ValueChanged<String?> onOrderDayChanged;
  final VoidCallback onClearFilters;

  const _Toolbar({
    required this.controller,
    required this.zoneOptions,
    required this.zoneManagerOptions,
    required this.areaOptions,
    required this.typeOptions,
    required this.statusOptions,
    required this.orderDayOptions,
    required this.zoneValue,
    required this.zoneManagerValue,
    required this.areaValue,
    required this.typeValue,
    required this.statusValue,
    required this.orderDayValue,
    required this.onZoneChanged,
    required this.onZoneManagerChanged,
    required this.onAreaChanged,
    required this.onTypeChanged,
    required this.onStatusChanged,
    required this.onOrderDayChanged,
    required this.onClearFilters,
  });

  @override
  Widget build(BuildContext context) {
    final hasFilters =
        controller.text.trim().isNotEmpty ||
        zoneValue != _BranchSettingPageState._allZones ||
        zoneManagerValue != _BranchSettingPageState._allZoneManagers ||
        areaValue != _BranchSettingPageState._allAreas ||
        typeValue != _BranchSettingPageState._allTypes ||
        statusValue != _BranchSettingPageState._allStatuses ||
        orderDayValue != _BranchSettingPageState._allOrderDays;
    final filters = <Widget>[
      _FilterDropdown(
        label: 'Status',
        icon: Icons.verified_rounded,
        value: statusValue,
        values: statusOptions,
        onChanged: onStatusChanged,
        color: const Color(0xff10B981),
      ),
      _FilterDropdown(
        label: 'Order Day',
        icon: Icons.event_available_rounded,
        value: orderDayValue,
        values: orderDayOptions,
        onChanged: onOrderDayChanged,
        color: const Color(0xffF59E0B),
      ),
      _FilterDropdown(
        label: 'Zone',
        icon: Icons.place_rounded,
        value: zoneValue,
        values: zoneOptions,
        onChanged: onZoneChanged,
        color: const Color(0xff2563EB),
      ),
      _FilterDropdown(
        label: 'Zone Manager',
        icon: Icons.supervisor_account_rounded,
        value: zoneManagerValue,
        values: zoneManagerOptions,
        onChanged: onZoneManagerChanged,
        color: AppColors.secondaryColor,
      ),
      _FilterDropdown(
        label: 'Area',
        icon: Icons.map_rounded,
        value: areaValue,
        values: areaOptions,
        onChanged: onAreaChanged,
        color: const Color(0xff0D9488),
      ),
      _FilterDropdown(
        label: 'Branch Type',
        icon: Icons.storefront_rounded,
        value: typeValue,
        values: typeOptions,
        onChanged: onTypeChanged,
        color: const Color(0xff7C3AED),
      ),
    ];
    return Container(
      key: const ValueKey('branch-settings-filters'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xffD8E5F3)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final filterRow = Row(
            children: [
              for (var i = 0; i < filters.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: filters[i]),
              ],
              const SizedBox(width: 10),
              IconButton.outlined(
                tooltip: 'Clear filters',
                onPressed: hasFilters ? onClearFilters : null,
                icon: const Icon(Icons.filter_alt_off_rounded),
                style: IconButton.styleFrom(foregroundColor: Colors.black),
              ),
            ],
          );
          if (constraints.maxWidth >= 1000) return filterRow;
          return SingleChildScrollView(
            key: const ValueKey('branch-settings-filter-scroll'),
            scrollDirection: Axis.horizontal,
            child: SizedBox(width: 1140, child: filterRow),
          );
        },
      ),
    );
  }
}

class _FilterDropdown extends StatelessWidget {
  final String label;
  final IconData icon;
  final String value;
  final List<String> values;
  final ValueChanged<String?> onChanged;
  final Color color;

  const _FilterDropdown({
    required this.label,
    required this.icon,
    required this.value,
    required this.values,
    required this.onChanged,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return InventoryDropdownFormField<String>(
      initialValue: values.contains(value) ? value : values.first,
      isExpanded: true,
      items: values
          .map(
            (v) => DropdownMenuItem<String>(
              value: v,
              child: Text(
                v,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          )
          .toList(),
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: color),
        filled: true,
        fillColor: color.withValues(alpha: .06),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color.withValues(alpha: .16)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color.withValues(alpha: .16)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: 1.4),
        ),
      ),
    );
  }
}

class _BranchesTable extends StatefulWidget {
  final List<BranchSetting> rows;
  final TextEditingController searchController;
  final ValueChanged<String> onSearch;
  final VoidCallback onRefresh;
  final VoidCallback onExport;
  final bool exporting;
  final bool loading, saving;
  final int total;
  final ValueChanged<BranchSetting> onEdit;
  const _BranchesTable({
    required this.rows,
    required this.searchController,
    required this.onSearch,
    required this.onRefresh,
    required this.onExport,
    required this.exporting,
    required this.loading,
    required this.saving,
    required this.total,
    required this.onEdit,
  });
  @override
  State<_BranchesTable> createState() => _BranchesTableState();
}

class _BranchesTableState extends State<_BranchesTable> {
  static const _widths = <double>[
    240,
    110,
    140,
    240,
    150,
    140,
    220,
    130,
    160,
    360,
    110,
  ];
  static const _labels = [
    'Branch',
    'Status',
    'Zone',
    'Zone Manager',
    'Area',
    'Type',
    'Order Days',
    'Orders / Week',
    'Submit Window',
    'Limits',
    'Action',
  ];
  final _horizontal = ScrollController();
  final _vertical = ScrollController();

  @override
  void didUpdateWidget(covariant _BranchesTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    var sameOrder = oldWidget.rows.length == widget.rows.length;
    if (sameOrder) {
      for (var i = 0; i < widget.rows.length; i++) {
        if (oldWidget.rows[i].branchName != widget.rows[i].branchName) {
          sameOrder = false;
          break;
        }
      }
    }
    if (!sameOrder) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _vertical.hasClients) _vertical.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  Widget _cells(List<Widget> cells, {bool heading = false}) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < cells.length; i++)
        Container(
          width: _widths[i],
          decoration: BoxDecoration(
            border: i < cells.length - 1
                ? Border(
                    right: BorderSide(
                      color: heading
                          ? const Color(0xff7194C2)
                          : const Color(0xffC7D5E6),
                    ),
                  )
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(alignment: Alignment.centerLeft, child: cells[i]),
          ),
        ),
    ],
  );

  Widget _row(BranchSetting b, int index) => Container(
    key: ValueKey('branch-row-${b.branchName}'),
    alignment: Alignment.centerLeft,
    decoration: BoxDecoration(
      color: index.isEven ? Colors.white : const Color(0xffF4F8FD),
      border: const Border(bottom: BorderSide(color: Color(0xffC7D5E6))),
    ),
    child: _cells([
      _BranchNameCell(branch: b),
      _StatusPill(active: b.isActive),
      _InfoPill(text: b.zone, color: const Color(0xff2563EB), width: 110),
      _ZoneManagerCell(branch: b),
      _InfoPill(text: b.area, color: const Color(0xff0D9488), width: 120),
      _TypePill(type: b.branchType),
      _DaysWrap(days: b.orderDays),
      Tooltip(
        message: 'Scheduled orders per week',
        child: Text(
          '${b.ordersPerWeek}',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      SelectableText(
        '${b.submitStartHour}:00 -> ${b.submitEndHour}:00',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      _LimitsCell(branch: b),
      Tooltip(
        message: 'Edit ${branchSettingDisplayName(b)}',
        child: FilledButton(
          onPressed: widget.saving ? null : () => widget.onEdit(b),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xff2563EB),
            foregroundColor: Colors.white,
          ),
          child: const Text('Edit'),
        ),
      ),
    ]),
  );

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xffB9CCE5), width: 1.2),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            children: [
              const Icon(
                Icons.settings_suggest_rounded,
                color: Color(0xff2563EB),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Branches Configuration',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
              ),
              Text(
                '${widget.rows.length} / ${widget.total}',
                key: const ValueKey('branch-results-count'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 12),
              Tooltip(
                message:
                    'Export all branches matching the current search and filters',
                child: FilledButton.icon(
                  onPressed:
                      widget.loading ||
                          widget.saving ||
                          widget.exporting ||
                          widget.rows.isEmpty
                      ? null
                      : widget.onExport,
                  icon: widget.exporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Export'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xff2563EB),
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('branch-settings-search'),
                  controller: widget.searchController,
                  onChanged: widget.onSearch,
                  decoration: InputDecoration(
                    hintText:
                        'Search branch, email, zone, manager, area, or type...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: const Color(0xffF4F8FD),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xffCFDDF0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xffCFDDF0)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xff2563EB),
                        width: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Refresh branches',
                onPressed: widget.loading || widget.saving
                    ? null
                    : widget.onRefresh,
                icon: const Icon(Icons.refresh_rounded, color: Colors.black),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xffEDF3FC),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 3,
          child: widget.loading
              ? const LinearProgressIndicator()
              : const SizedBox.shrink(),
        ),
        Expanded(
          child: widget.rows.isEmpty
              ? Center(
                  child: widget.loading
                      ? const CircularProgressIndicator()
                      : const Text('No branches found.'),
                )
              : LayoutBuilder(
                  builder: (context, size) => Scrollbar(
                    controller: _vertical,
                    thumbVisibility: true,
                    notificationPredicate: (n) =>
                        n.metrics.axis == Axis.vertical,
                    child: Scrollbar(
                      controller: _horizontal,
                      thumbVisibility: true,
                      notificationPredicate: (n) =>
                          n.metrics.axis == Axis.horizontal,
                      child: SingleChildScrollView(
                        controller: _horizontal,
                        scrollDirection: Axis.horizontal,
                        child: Container(
                          width: _widths.reduce((a, b) => a + b),
                          height: size.maxHeight,
                          foregroundDecoration: BoxDecoration(
                            border: Border.all(color: const Color(0xffB9CCE5)),
                          ),
                          child: Column(
                            children: [
                              Container(
                                key: const ValueKey(
                                  'branch-settings-column-headings',
                                ),
                                height: 48,
                                alignment: Alignment.centerLeft,
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Color(0xff163D7A),
                                      Color(0xff2563A4),
                                    ],
                                  ),
                                ),
                                child: _cells([
                                  for (final label in _labels)
                                    Text(
                                      label,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                ], heading: true),
                              ),
                              Expanded(
                                child: ListView.builder(
                                  key: const PageStorageKey(
                                    'branch-settings-rows',
                                  ),
                                  controller: _vertical,
                                  itemExtent: 96,
                                  scrollCacheExtent:
                                      const ScrollCacheExtent.pixels(192),
                                  padding: const EdgeInsets.only(bottom: 16),
                                  itemCount: widget.rows.length,
                                  itemBuilder: (_, index) =>
                                      _row(widget.rows[index], index),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    ),
  );
}

class _BranchNameCell extends StatelessWidget {
  final BranchSetting branch;

  const _BranchNameCell({required this.branch});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 190,
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xffE0F2FE),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(
              Icons.store_rounded,
              color: Color(0xff0284C7),
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SelectableText(
              branchSettingDisplayName(branch),
              maxLines: 2,
              style: const TextStyle(
                color: Color(0xff0F172A),
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final String text;
  final Color color;
  final double width;

  const _InfoPill({
    required this.text,
    required this.color,
    required this.width,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: .16)),
        ),
        child: SelectableText(
          text.trim().isEmpty ? '-' : text,
          maxLines: 1,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w900,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

class _ZoneManagerCell extends StatelessWidget {
  final BranchSetting branch;

  const _ZoneManagerCell({required this.branch});

  @override
  Widget build(BuildContext context) {
    final name = branch.zoneManager.trim();
    return SizedBox(
      width: 220,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xffF0FDFA),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xff99F6E4)),
        ),
        child: SelectableText(
          name.isEmpty ? '-' : name,
          maxLines: 1,
          style: const TextStyle(
            color: AppColors.secondaryColor,
            fontWeight: FontWeight.w900,
            fontSize: 16,
          ),
        ),
      ),
    );
  }
}

class _TypePill extends StatelessWidget {
  final String type;

  const _TypePill({required this.type});

  @override
  Widget build(BuildContext context) {
    final lower = type.toLowerCase();
    final color = lower.contains('online')
        ? const Color(0xff2563EB)
        : lower.contains('retail')
        ? const Color(0xff059669)
        : const Color(0xff64748B);
    return _InfoPill(text: type, color: color, width: 110);
  }
}

class _LimitsCell extends StatelessWidget {
  final BranchSetting branch;

  const _LimitsCell({required this.branch});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 320,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          _MiniLimit(label: 'Max', value: branch.maxAdjLimit),
          _MiniLimit(label: 'Increase', value: branch.orderIncreaseLimit),
          _MiniLimit(label: 'Edit', value: branch.orderEditLimit),
          _MiniLimit(label: 'Add', value: branch.additionalOrderLimit),
        ],
      ),
    );
  }
}

class _MiniLimit extends StatelessWidget {
  final String label;
  final int value;

  const _MiniLimit({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xffF8FAFC),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xffCBD5E1)),
      ),
      child: SelectableText(
        '$label $value',
        style: const TextStyle(
          color: Color(0xff334155),
          fontSize: 11,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final bool active;

  const _StatusPill({required this.active});

  @override
  Widget build(BuildContext context) {
    final color = active ? const Color(0xff059669) : const Color(0xffDC2626);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: .24)),
      ),
      child: SelectableText(
        active ? 'ACTIVE' : 'INACTIVE',
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _DaysWrap extends StatelessWidget {
  final List<String> days;

  const _DaysWrap({required this.days});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 230,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: days.isEmpty
            ? [
                const SelectableText(
                  'No days',
                  style: TextStyle(color: Color(0xff94A3B8)),
                ),
              ]
            : days
                  .map(
                    (day) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xffEEF2FF),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xffC7D2FE)),
                      ),
                      child: SelectableText(
                        day.substring(0, day.length < 3 ? day.length : 3),
                        style: const TextStyle(
                          color: Color(0xff4F46E5),
                          fontWeight: FontWeight.w900,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  )
                  .toList(),
      ),
    );
  }
}

class _BranchSettingDialog extends StatefulWidget {
  final BranchSetting? branch;

  const _BranchSettingDialog({this.branch});

  @override
  State<_BranchSettingDialog> createState() => _BranchSettingDialogState();
}

class _BranchSettingDialogState extends State<_BranchSettingDialog> {
  static const _days = [
    'Sunday',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];

  late BranchSetting _value;
  late final TextEditingController _branch;
  late final TextEditingController _email;
  late final TextEditingController _zone;
  late final TextEditingController _zoneManager;
  late final TextEditingController _zoneManagerEmail;
  late final TextEditingController _area;
  late final TextEditingController _type;
  late final TextEditingController _start;
  late final TextEditingController _end;
  late final TextEditingController _max;
  late final TextEditingController _increase;
  late final TextEditingController _edit;
  late final TextEditingController _additional;
  late final TextEditingController _company;
  List<BranchSetting>? _choiceRows;
  late BranchSettingChoices _choices;
  int _zoneSelectionRevision = 0, _managerSelectionRevision = 0;
  final ScrollController _editorScroll = ScrollController();

  void _selectZone(String zone, bool manual) {
    setState(() {
      final defaults = manual
          ? (manager: '', email: '')
          : _choices.defaultsForZone(zone);
      _zoneManager.text = defaults.manager;
      _zoneManagerEmail.text = defaults.email;
      _zoneSelectionRevision++;
      _managerSelectionRevision++;
    });
  }

  void _selectManager(String manager, bool manual) {
    setState(() {
      _zoneManagerEmail.text = manual
          ? ''
          : _choices.emailForManager(manager, zone: _zone.text);
      _managerSelectionRevision++;
    });
  }

  @override
  void initState() {
    super.initState();
    _value = widget.branch ?? BranchSetting.empty();
    _company = TextEditingController(text: _value.branchGroup?.trim() ?? '');
    _branch = TextEditingController(text: _value.branchName);
    _email = TextEditingController(text: _value.email);
    _zone = TextEditingController(text: _value.zone);
    _zoneManager = TextEditingController(text: _value.zoneManager);
    _zoneManagerEmail = TextEditingController(text: _value.zoneManagerEmail);
    _area = TextEditingController(text: _value.area);
    _type = TextEditingController(text: _value.branchType);
    _start = TextEditingController(text: '${_value.submitStartHour}');
    _end = TextEditingController(text: '${_value.submitEndHour}');
    _max = TextEditingController(text: '${_value.maxAdjLimit}');
    _increase = TextEditingController(text: '${_value.orderIncreaseLimit}');
    _edit = TextEditingController(text: '${_value.orderEditLimit}');
    _additional = TextEditingController(text: '${_value.additionalOrderLimit}');
  }

  @override
  void dispose() {
    _branch.dispose();
    _email.dispose();
    _zone.dispose();
    _zoneManager.dispose();
    _zoneManagerEmail.dispose();
    _area.dispose();
    _type.dispose();
    _start.dispose();
    _end.dispose();
    _max.dispose();
    _increase.dispose();
    _edit.dispose();
    _additional.dispose();
    _company.dispose();
    _editorScroll.dispose();
    super.dispose();
  }

  int _int(TextEditingController c, int fallback) {
    return int.tryParse(c.text.trim()) ?? fallback;
  }

  void _save() {
    final branchName = _branch.text.trim();
    if (branchName.isEmpty) return;

    final next = _value.copyWith(
      branchName: branchName,
      email: _email.text.trim(),
      zone: _zone.text.trim(),
      zoneManager: _zoneManager.text.trim(),
      zoneManagerEmail: _zoneManagerEmail.text.trim(),
      area: _area.text.trim(),
      branchType: _type.text.trim(),
      branchGroup: _company.text.trim().isEmpty
          ? _value.branchGroup
          : _company.text.trim(),
      submitStartHour: _int(_start, 21).clamp(0, 24),
      submitEndHour: _int(_end, 8).clamp(0, 24),
      maxAdjLimit: _int(_max, 50).clamp(0, 100000),
      orderIncreaseLimit: _int(_increase, 10).clamp(0, 100000),
      orderEditLimit: _int(_edit, 50).clamp(0, 100000),
      additionalOrderLimit: _int(_additional, 15).clamp(0, 100000),
    );

    context.read<InventoryBloc>().add(
      SaveBranchSetting(
        branch: next,
        originalBranchName: widget.branch?.branchName,
      ),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final rows = context.select(
      (InventoryBloc bloc) => bloc.state.branchSettings,
    );
    if (!identical(rows, _choiceRows)) {
      _choiceRows = rows;
      _choices = BranchSettingChoices(rows);
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.all(
        MediaQuery.sizeOf(context).width < 600 ? 16 : 28,
      ),
      child: Container(
        width: 880,
        clipBehavior: Clip.antiAlias,
        constraints: const BoxConstraints(maxHeight: 760),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .16),
              blurRadius: 28,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(24, 22, 18, 18),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xffEFF6FF), Color(0xffECFEFF)],
                ),
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xffDBEAFE),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.add_business_rounded,
                      color: Color(0xff2563EB),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.branch == null
                              ? 'Add Branch'
                              : 'Edit Branch Setting',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: Color(0xff0F172A),
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Update limits, order days, submit timing, area, type, and active status.',
                          style: TextStyle(
                            color: Color(0xff64748B),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.black),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Scrollbar(
                controller: _editorScroll,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  key: const ValueKey('branch-setting-form-scroll'),
                  controller: _editorScroll,
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _BranchEditorRow(
                        children: [
                          _Input(
                            controller: _branch,
                            label: 'Branch Name',
                            icon: Icons.storefront_rounded,
                          ),
                          _Input(
                            controller: _email,
                            label: 'Email',
                            icon: Icons.email_rounded,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _BranchEditorRow(
                        children: [
                          _BranchSettingLookup(
                            controller: _company,
                            label: 'Company',
                            icon: Icons.business_outlined,
                            values: const ['APG', '71'],
                            allowManual: false,
                          ),
                          _BranchSettingLookup(
                            controller: _zone,
                            label: 'Zone',
                            icon: Icons.location_on_rounded,
                            values: _choices.zones,
                            onChanged: _selectZone,
                          ),
                          _BranchSettingLookup(
                            controller: _area,
                            label: 'Area',
                            icon: Icons.map_rounded,
                            values: _choices.areas,
                          ),
                          _BranchSettingLookup(
                            controller: _type,
                            label: 'Branch Type',
                            icon: Icons.account_tree_rounded,
                            values: _choices.types,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _BranchEditorRow(
                        children: [
                          _BranchSettingLookup(
                            key: ValueKey('manager-$_zoneSelectionRevision'),
                            controller: _zoneManager,
                            label: 'Zone Manager',
                            icon: Icons.supervisor_account_rounded,
                            values: _choices.managers,
                            onChanged: _selectManager,
                          ),
                          _BranchSettingLookup(
                            key: ValueKey(
                              'manager-email-$_managerSelectionRevision',
                            ),
                            controller: _zoneManagerEmail,
                            label: 'Zone Manager Email',
                            icon: Icons.alternate_email_rounded,
                            values: _choices.managerEmails,
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      _SectionTitle(
                        icon: Icons.calendar_month_rounded,
                        title: 'Order Days',
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _days.map((day) {
                          final selected = _value.orderDays.contains(day);
                          return FilterChip(
                            selected: selected,
                            backgroundColor: Colors.white,

                            label: Text(day),
                            onSelected: (v) {
                              final next = [..._value.orderDays];
                              if (v) {
                                next.add(day);
                              } else {
                                next.remove(day);
                              }
                              setState(() {
                                _value = _value.copyWith(orderDays: next);
                              });
                            },
                            selectedColor: const Color(0xffDBEAFE),
                            checkmarkColor: const Color(0xff2563EB),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 22),
                      _SectionTitle(
                        icon: Icons.schedule_rounded,
                        title: 'Submit Window',
                      ),
                      const SizedBox(height: 10),
                      _BranchEditorRow(
                        children: [
                          _NumberInput(controller: _start, label: 'Start Hour'),
                          _NumberInput(controller: _end, label: 'End Hour'),
                        ],
                      ),
                      const SizedBox(height: 22),
                      _SectionTitle(icon: Icons.speed_rounded, title: 'Limits'),
                      const SizedBox(height: 10),
                      _BranchEditorRow(
                        children: [
                          _NumberInput(
                            controller: _max,
                            label: 'Max Adj Limit',
                          ),
                          _NumberInput(
                            controller: _increase,
                            label: 'Order Increase Limit',
                          ),
                          _NumberInput(
                            controller: _edit,
                            label: 'Order Edit Limit',
                          ),
                          _NumberInput(
                            controller: _additional,
                            label: 'Additional Limit',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Container(
              key: const ValueKey('branch-setting-footer'),
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 16),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xffD8E5F3))),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Material(
                    color: Colors.transparent,
                    child: SwitchListTile(
                      key: const ValueKey('branch-setting-active'),
                      dense: true,
                      value: _value.isActive,
                      onChanged: (v) {
                        setState(() {
                          _value = _value.copyWith(isActive: v);
                        });
                      },
                      activeThumbColor: AppColors.primaryColor,
                      contentPadding: EdgeInsets.zero,

                      title: const Text(
                        'Active Branch',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: const Text(
                        'Include this branch in active order flows.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xff64748B),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: _save,
                        icon: const Icon(Icons.save_rounded),
                        label: const Text('Save Branch'),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xff2563EB),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final IconData icon;
  final String title;

  const _SectionTitle({required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: const Color(0xff0EA5E9), size: 20),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            color: Color(0xff0F172A),
            fontWeight: FontWeight.w900,
            fontSize: 16,
          ),
        ),
      ],
    );
  }
}

enum _BranchSettingManualChoice { other }

class _BranchSettingLookup extends StatefulWidget {
  const _BranchSettingLookup({
    super.key,
    required this.controller,
    required this.label,
    required this.icon,
    required this.values,
    this.allowManual = true,
    this.onChanged,
  });
  final TextEditingController controller;
  final String label;
  final IconData icon;
  final List<String> values;
  final bool allowManual;
  final void Function(String value, bool manual)? onChanged;

  @override
  State<_BranchSettingLookup> createState() => _BranchSettingLookupState();
}

class _BranchSettingLookupState extends State<_BranchSettingLookup> {
  late bool _manual;
  final _dropdown = GlobalKey<DropdownSearchState<Object>>();
  final _manualFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    final current = widget.controller.text.trim();
    _manual =
        widget.allowManual &&
        current.isNotEmpty &&
        !widget.values.contains(current);
  }

  @override
  void didUpdateWidget(covariant _BranchSettingLookup oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = widget.controller.text.trim();
    if (widget.allowManual &&
        !identical(oldWidget.values, widget.values) &&
        !_manual &&
        current.isNotEmpty &&
        !widget.values.contains(current)) {
      _manual = true;
    }
  }

  @override
  void dispose() {
    _manualFocus.dispose();
    super.dispose();
  }

  void _select(Object? selected) {
    if (selected == null) return;
    final manual = selected == _BranchSettingManualChoice.other;
    if (manual && !widget.allowManual) return;
    final old = widget.controller.text.trim();
    final next = manual
        ? (widget.values.contains(old) ? '' : old)
        : selected as String;
    setState(() {
      _manual = manual;
      widget.controller.text = next;
    });
    widget.onChanged?.call(next, manual);
    if (manual) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _manual) _manualFocus.requestFocus();
      });
    }
  }

  void _chooseFromList() {
    setState(() => _manual = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dropdown.currentState?.openDropDownSearch();
    });
  }

  static String _label(Object value) =>
      value == _BranchSettingManualChoice.other ? 'Other' : value as String;

  @override
  Widget build(BuildContext context) {
    final value = widget.controller.text.trim();
    if (_manual) {
      return SizedBox(
        height: 54,
        child: TextField(
          key: ValueKey('branch-setting-manual-${widget.label}'),
          controller: widget.controller,
          focusNode: _manualFocus,
          style: _branchEditorText,
          keyboardType: widget.label.endsWith('Email')
              ? TextInputType.emailAddress
              : TextInputType.text,
          onChanged: (value) => widget.onChanged?.call(value, true),
          decoration: _branchEditorDecoration(
            widget.label,
            icon: widget.icon,
            hint: 'Enter ${widget.label}',
            suffix: IconButton(
              tooltip: 'Choose ${widget.label} from list',
              onPressed: _chooseFromList,
              icon: const Icon(Icons.expand_more_rounded, color: Colors.black),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 54,
      child: Tooltip(
        message: 'Choose ${widget.label}',
        child: DropdownSearch<Object>(
          key: _dropdown,
          selectedItem: value.isEmpty ? null : value,
          items: (_, _) => [
            ...widget.values,
            if (widget.allowManual) _BranchSettingManualChoice.other,
          ],
          compareFn: (a, b) => a == b,
          itemAsString: _label,
          onSelected: _select,
          decoratorProps: DropDownDecoratorProps(
            baseStyle: _branchEditorText,
            decoration: _branchEditorDecoration(
              widget.label,
              icon: widget.icon,
            ),
          ),
          dropdownBuilder: (_, selected) => Text(
            selected == null ? 'Select' : _label(selected),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: selected == null
                ? _branchEditorText.copyWith(color: const Color(0xff64748B))
                : _branchEditorText,
          ),
          suffixProps: const DropdownSuffixProps(
            dropdownButtonProps: DropdownButtonProps(
              iconClosed: Icon(Icons.expand_more_rounded, color: Colors.black),
              iconOpened: Icon(Icons.expand_less_rounded, color: Colors.black),
            ),
          ),
          popupProps: PopupProps<Object>.menu(
            showSearchBox: true,
            showSelectedItems: true,
            searchDelay: Duration.zero,
            fit: FlexFit.loose,
            constraints: const BoxConstraints(maxHeight: 360),
            menuProps: MenuProps(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xffD8E5F3)),
              ),
            ),
            searchFieldProps: TextFieldProps(
              autofocus: true,
              style: _branchEditorText,
              decoration: InputDecoration(
                hintText: 'Search ${widget.label}...',
                prefixIcon: const Icon(Icons.search_rounded),
                contentPadding: const EdgeInsets.all(12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            itemBuilder: (_, option, disabled, selected) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Text(_label(option), style: _branchEditorText),
            ),
          ),
        ),
      ),
    );
  }
}

const _branchEditorText = TextStyle(
  fontSize: 14,
  height: 1.25,
  fontWeight: FontWeight.w500,
  color: Color(0xff0F172A),
);

InputDecoration _branchEditorDecoration(
  String label, {
  IconData? icon,
  String? hint,
  Widget? suffix,
}) => InputDecoration(
  labelText: label,
  hintText: hint,
  floatingLabelBehavior: FloatingLabelBehavior.always,
  labelStyle: const TextStyle(fontSize: 14, color: Color(0xff475569)),
  floatingLabelStyle: const TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    color: Color(0xff475569),
  ),
  isDense: true,
  filled: true,
  fillColor: const Color(0xffF5F9FE),
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
  prefixIcon: icon == null
      ? null
      : Icon(icon, size: 20, color: const Color(0xff64748B)),
  prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 50),
  suffixIcon: suffix,
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Color(0xffCBDCF0)),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Color(0xffCBDCF0)),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Color(0xff2563EB), width: 1.4),
  ),
);

class _BranchEditorRow extends StatelessWidget {
  const _BranchEditorRow({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, size) {
      var columns = ((size.maxWidth + 12) / 192).floor().clamp(
        1,
        children.length,
      );
      if (children.length == 4 && columns == 3) columns = 2;
      final width = (size.maxWidth - 12 * (columns - 1)) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 14,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _Input extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final IconData icon;

  const _Input({
    required this.controller,
    required this.label,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 54,
    child: TextField(
      controller: controller,
      style: _branchEditorText,
      keyboardType: label == 'Email'
          ? TextInputType.emailAddress
          : TextInputType.text,
      decoration: _branchEditorDecoration(label, icon: icon),
    ),
  );
}

class _NumberInput extends StatelessWidget {
  final TextEditingController controller;
  final String label;

  const _NumberInput({required this.controller, required this.label});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 54,
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      style: _branchEditorText,
      decoration: _branchEditorDecoration(label),
    ),
  );
}
