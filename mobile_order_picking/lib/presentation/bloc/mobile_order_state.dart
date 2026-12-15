part of 'mobile_order_bloc.dart';

enum MobileOrderStatus {
  booting,
  unauthenticated,
  authenticating,
  branchSelection,
  categorySelection,
  picking,
  verificationOnly,
}

class MobileOrderState extends Equatable {
  final MobileOrderStatus status;
  final DateTime date;
  final List<BranchOption> branches;
  final List<String> pickerNames;
  final String selectedBranch;
  final String pickerName;
  final List<MobileOrderItem> items;
  final PickCategory? selectedCategory;
  final Map<String, PickedItem> picked;
  final Map<String, BatchPick> batchPicks;
  final Set<PickCategory> submittedCategories;
  final String busyMessage;
  final String error;
  final String info;
  final CategoryLease? categoryLease;
  final bool leaseLost;
  final bool? liveConnected;
  final bool? serverReachable;
  String get liveConnectionLabel => serverReachable == true
      ? 'Connected. Live updates are reconnecting.'
      : 'Live updates are reconnecting. Refresh to check the connection.';
  final Map<String, List<String>> viewers;

  List<String> processingPickers(String branch) =>
      branches.any((b) => b.name == branch && b.fullyCompleted)
            ? []
            : {
                ...?viewers[branch],
                for (final b in branches.where((b) => b.name == branch))
                  ...b.processingPickers,
              }.toList()
        ..sort();

  BranchOption? get selectedBranchOption {
    for (final branch in branches) {
      if (branch.name == selectedBranch) return branch;
    }
    return null;
  }

  bool isCategoryCompleted(PickCategory category) =>
      workStatus(category)?.completed == true;

  CategoryWorkStatus? workStatus(PickCategory category) {
    for (final b in branches.where((b) => b.name == selectedBranch)) {
      for (final c in b.categories) {
        if (c.category == category.label) return c;
      }
    }
    return null;
  }

  const MobileOrderState({
    required this.status,
    required this.date,
    required this.branches,
    required this.pickerNames,
    required this.selectedBranch,
    required this.pickerName,
    required this.items,
    required this.selectedCategory,
    required this.picked,
    this.batchPicks = const {},
    required this.submittedCategories,
    required this.busyMessage,
    required this.error,
    required this.info,
    this.categoryLease,
    this.leaseLost = false,
    this.liveConnected,
    this.serverReachable,
    this.viewers = const {},
  });

  factory MobileOrderState.initial() {
    return MobileOrderState(
      status: MobileOrderStatus.booting,
      date: operationalDateUae(),
      branches: const [],
      pickerNames: const [],
      selectedBranch: '',
      pickerName: '',
      items: const [],
      selectedCategory: null,
      picked: const {},
      submittedCategories: const {},
      busyMessage: '',
      error: '',
      info: '',
    );
  }

  List<MobileOrderItem> get visibleItems {
    final category = selectedCategory;
    if (category == null) return const [];
    final rows = items.where((e) => e.pickCategory == category).toList();
    final original = {
      for (var i = 0; i < rows.length; i++) rows[i].itemCode: i,
    };
    rows.sort((a, b) {
      final left = batchPicks[a.itemCode];
      final right = batchPicks[b.itemCode];
      final leftDone = left?.confirmed == true;
      final rightDone = right?.confirmed == true;
      if (leftDone != rightDone) return leftDone ? 1 : -1;
      if (leftDone && rightDone) {
        final dateOrder =
            (left!.handledAt ?? DateTime.fromMillisecondsSinceEpoch(0))
                .compareTo(
                  right!.handledAt ?? DateTime.fromMillisecondsSinceEpoch(0),
                );
        if (dateOrder != 0) return dateOrder;
      }
      return original[a.itemCode]!.compareTo(original[b.itemCode]!);
    });
    return rows;
  }

  int countFor(PickCategory category) {
    return items.where((e) => e.pickCategory == category).length;
  }

  int pickedFor(PickCategory category) {
    return items
        .where(
          (e) => e.pickCategory == category && picked.containsKey(e.itemCode),
        )
        .length;
  }

  bool get canContinue {
    return selectedBranch.trim().isNotEmpty &&
        isPreparationEmployeeId(pickerName);
  }

  bool get allVisiblePicked {
    final visible = visibleItems;
    return visible.isNotEmpty &&
        visible.every((e) => picked.containsKey(e.itemCode));
  }

  bool get selectedCategorySubmitted {
    final category = selectedCategory;
    return category != null && submittedCategories.contains(category);
  }

  MobileOrderState copyWith({
    MobileOrderStatus? status,
    DateTime? date,
    List<BranchOption>? branches,
    List<String>? pickerNames,
    String? selectedBranch,
    String? pickerName,
    List<MobileOrderItem>? items,
    PickCategory? selectedCategory,
    bool clearCategory = false,
    Map<String, PickedItem>? picked,
    Map<String, BatchPick>? batchPicks,
    Set<PickCategory>? submittedCategories,
    String? busyMessage,
    String? error,
    String? info,
    CategoryLease? categoryLease,
    bool clearLease = false,
    bool? leaseLost,
    bool? liveConnected,
    bool? serverReachable,
    Map<String, List<String>>? viewers,
  }) {
    return MobileOrderState(
      status: status ?? this.status,
      date: date ?? this.date,
      branches: branches ?? this.branches,
      pickerNames: pickerNames ?? this.pickerNames,
      selectedBranch: selectedBranch ?? this.selectedBranch,
      pickerName: pickerName ?? this.pickerName,
      items: items ?? this.items,
      selectedCategory: clearCategory
          ? null
          : selectedCategory ?? this.selectedCategory,
      picked: picked ?? this.picked,
      batchPicks: batchPicks ?? this.batchPicks,
      submittedCategories: submittedCategories ?? this.submittedCategories,
      busyMessage: busyMessage ?? this.busyMessage,
      error: error ?? this.error,
      info: info ?? this.info,
      categoryLease: clearLease ? null : categoryLease ?? this.categoryLease,
      leaseLost: leaseLost ?? this.leaseLost,
      liveConnected: liveConnected ?? this.liveConnected,
      serverReachable: serverReachable ?? this.serverReachable,
      viewers: viewers ?? this.viewers,
    );
  }

  @override
  List<Object?> get props => [
    status,
    date,
    branches,
    pickerNames,
    selectedBranch,
    pickerName,
    items,
    selectedCategory,
    picked,
    batchPicks,
    submittedCategories,
    busyMessage,
    error,
    info,
    categoryLease,
    leaseLost,
    liveConnected,
    serverReachable,
    viewers,
  ];
}
