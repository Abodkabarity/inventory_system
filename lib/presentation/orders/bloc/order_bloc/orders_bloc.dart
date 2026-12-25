// orders_bloc.dart
import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_transform/stream_transform.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../../core/utils/excel_exporter.dart';
import '../../../../core/config/data_batch_config.dart';
import '../../../../core/utils/operational_date_helper.dart';
import '../../../../core/utils/order_row_mapper.dart';
import '../../../../data/models/daily_order_row_model.dart';
import '../../../../data/models/item_to_order_model.dart';
import '../../../../domain/entities/branch_allocation_task.dart';
import '../../../../domain/entities/daily_order_row.dart';
import '../../../../domain/entities/order_submission_snapshot.dart';
import '../../../../domain/repositories/orders_repository.dart';
import '../../../../domain/usecases/fetch_orders_all.dart';
import 'orders_event.dart';
import 'orders_state.dart';

class OrdersBloc extends Bloc<OrdersEvent, OrdersState> {
  final FetchOrdersAll fetchOrdersAll;

  final OrdersRepository repo;

  Timer? _progressTimer;
  bool _submissionInFlight = false;

  OrdersBloc({
    required OrdersState initialState,
    required this.fetchOrdersAll,
    required this.repo,
  }) : super(initialState) {
    on<OrdersLoadAll>(_onLoadAll);

    on<OrdersSearchChanged>(_onSearchChanged);

    // Columns
    on<OrdersSetColumnVisible>(_onSetColumnVisible);
    on<OrdersReorderColumns>(_onReorderColumns);
    on<OrdersResetColumnsToDefault>(_onResetColumnsToDefault);
    on<OrdersColumnResized>(_onColumnResized);
    on<OrdersLoadMismatch>(_onLoadMismatch);
    on<OrdersAddMismatch>(_onAddMismatch);
    on<OrdersUpdateMismatch>(_onUpdateMismatch);
    on<OrdersDeleteMismatch>(_onDeleteMismatch);
    on<OrdersSearchMismatchItems>(_onSearchMismatch);
    on<OrdersToggleMismatchEdit>(_onToggleMismatchEdit);
    // Filters
    on<OrdersCategoryChanged>(_onCategoryChanged);
    on<OrdersFormularyChanged>(_onFormularyChanged);
    on<OrdersNonWithSales45Toggled>(_onNonWithSales45Toggled);
    on<OrdersRefreshOperationalDate>(_onRefreshOperationalDate);
    // NEW Filters
    on<OrdersNumericFinalOnlyToggled>(_onNumericFinalOnlyToggled);
    on<OrdersAdditionalOnlyToggled>(_onAdditionalOnlyToggled);
    on<OrdersClearAllFilters>(_onClearAllFilters);
    on<OrdersClearFiltersOnly>(_onClearFiltersOnly);
    // Side panel + edits
    on<OrdersCheckAutoLoad>(_onCheckAutoLoad);
    on<OrdersSelectItemForEdit>(_onSelectItemForEdit);
    on<OrdersClearSelection>(_onClearSelection);
    on<OrdersApplyFinalEdit>(_onApplyFinalEdit);
    on<OrdersResetFinalEdit>(_onResetFinalEdit);
    on<OrdersClearAllEdits>(_onClearAllEdits);
    on<OrdersSavedDraftsLoaded>((event, emit) {
      if (event.snapshot.runDate == state.runDate &&
          event.snapshot.branch == state.branchName) {
        emit(state.copyWith(finalEdits: savedDraftEdits(event.snapshot)));
      }
    });
    on<OrdersReceivedLast7DaysToggled>(_onReceivedLast7DaysToggled);
    // additional request edits
    on<OrdersApplyAdditionalRequest>(_onApplyAdditionalRequest);
    on<OrdersRemoveAdditionalRequest>(_onRemoveAdditionalRequest);
    on<OrdersSendAdditionalRequestsPressed>(_onSendAdditionalRequestsPressed);
    on<OrdersSubmitOrderPressed>(_onSubmitOrderPressed);
    // NEW: tracking
    on<OrdersDeleteUiSettings>(_onDeleteUiSettings);
    on<OrdersSearchItemsToOrder>(_onSearchItemsToOrder);
    on<OrdersSaveUiSettings>(_onSaveUiSettings);
    on<OrdersLoadUiSettings>(_onLoadUiSettings);
    on<OrdersIgnoreItemToOrder>(_onIgnoreItemToOrder);
    on<OrdersLoadAdditionalTracking>(_onLoadAdditionalTracking);
    on<OrdersLoadBranchAllocationTasks>(_onLoadBranchAllocationTasks);
    on<OrdersConfirmBranchAllocationTasks>(_onConfirmBranchAllocationTasks);
    on<OrdersSaveBranchAllocationTask>(_onSaveBranchAllocationTask);
    on<OrdersFinishBranchAllocationBatch>(_onFinishBranchAllocationBatch);
    on<OrdersSearchMismatchList>(_onSearchMismatchList);
    on<OrdersSearchMismatchItemsCode>(_onSearchByCode);
    on<OrdersSearchMismatchItemsName>(_onSearchByName);
    on<OrdersClearMismatchResult>((event, emit) {
      emit(state.copyWith(showMismatchResult: false));
    });
    on<OrdersLoadItemsToOrder>(_onLoadItemsToOrder);

    on<OrdersAddItemToOrder>(_onAddItemToOrder);

    on<OrdersDeleteItemToOrder>(_onDeleteItemToOrder);
    on<OrdersLoadMaxAdj>(_onLoadMaxAdj);
    on<OrdersAddMaxAdj>(_onAddMaxAdj);
    on<OrdersDeleteMaxAdj>(_onDeleteMaxAdj);
    on<OrdersSearchMaxAdjList>(_onSearchMaxAdjList);
    on<OrdersExportPressed>(_onExportPressed);
    on<OrdersShowCreate>((event, emit) {
      emit(state.copyWith(showCreate: true, status: OrdersStatus.ready));
    });
    on<OrdersClearSelectedDemand>((event, emit) {
      emit(state.copyWith(selectedItemDemand: 0));
    });
    on<OrdersFetchItemDemand>((event, emit) async {
      final demand = await repo.fetchItemDemand(
        branch: state.branchName,
        itemCode: event.itemCode,
      );

      emit(state.copyWith(selectedItemDemand: demand));
    });
    on<OrdersToggleBranchMaxAdj>((event, emit) {
      emit(state.copyWith(onlyBranchMaxAdj: event.value));
    });
  }

  @override
  Future<void> close() {
    _progressTimer?.cancel();
    return super.close();
  }

  void _startSmoothProgress(Emitter<OrdersState> emit) {
    _progressTimer?.cancel();
    var p = 0;

    _progressTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (state.status != OrdersStatus.generating) return;
      if (p >= 90) return;

      p += 2;
      emit(
        state.copyWith(progress: p, progressMessage: 'Generating... $p/100'),
      );
    });
  }

  // ==========================
  // Load
  // ==========================
  Future<void> _onLoadAll(OrdersLoadAll e, Emitter<OrdersState> emit) async {
    print('🚀 _onLoadAll START');

    try {
      // ==========================
      // 🔥 STEP 1: CHECK IF EXISTS
      // ==========================
      print('🔍 Checking if order exists...');
      print('STATE RUN DATE: ${state.runDate}');
      print('HELPER DATE   : ${OperationalDateHelper.operationalDate}');
      final exists = await repo.checkIfOrderExists(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      print('📦 Exists: $exists');

      if (!exists) {
        emit(
          state.copyWith(
            status: OrdersStatus.loading,
            rows: [],
            viewRows: [],
            progress: 0,
            progressMessage: 'Your order is being generated...',
            error: null,
            showCreate: false,
          ),
        );

        return;
      } else {
        print('✅ Data already exists → skip generate');
      }

      // ==========================
      // 🔥 STEP 2: START LOADING
      // ==========================
      emit(
        state.copyWith(
          status: OrdersStatus.loading,
          showCreate: false,

          error: null,
          progress: 0,
          progressMessage: 'Loading items...',
        ),
      );
      final total = await repo.fetchItemReportCount();
      print('📥 Loading full data...');

      // ==========================
      // STEP 3: LOAD DATA
      // ==========================
      final baseRows = await fetchOrdersAll(
        runDate: state.runDate,
        branchName: state.branchName,
        batchSize: 5000,
        onProgress: (loaded) {
          print('⏳ Loading progress: $loaded');

          final p = ((loaded / total) * 90).clamp(0, 90).round();

          emit(
            state.copyWith(
              status: OrdersStatus.loading,
              progress: p,
              progressMessage: 'Loading... $loaded / $total',
            ),
          );
        },
      );
      final maxAdjZeroItemCodes = await repo.fetchMaxAdjZeroItemCodes(
        branch: state.branchName,
      );
      final drafts = await repo.fetchFinalReorderDrafts(
        runDate: state.runDate,
        branchName: state.branchName,
      );
      final draftMap = <String, FinalReorderEdit>{};

      for (final d in drafts) {
        final code = (d['item_code'] ?? '').toString();

        draftMap[code] = FinalReorderEdit(
          itemCode: code,
          oldQty: num.tryParse((d['old_qty'] ?? '0').toString())?.toInt() ?? 0,
          newQty: num.tryParse((d['new_qty'] ?? '0').toString())?.toInt() ?? 0,
          reason: (d['reason'] ?? '').toString(),
          applyMaxAdj: d['apply_max_adj'] == true,
        );
      }

      for (var i = 0; i < baseRows.length; i++) {
        final row = baseRows[i];

        final draft = draftMap[row.itemCode];

        if (draft == null) continue;

        baseRows[i] = DailyOrderRowModel(
          branch: row.branch,
          itemCode: row.itemCode,
          itemName: row.itemName,
          branchStock: row.branchStock,
          mismatchStock: row.mismatchStock,
          storeStock: row.storeStock,
          pendingStockReceived: row.pendingStockReceived,
          isLimitedStock: row.isLimitedStock,
          extraQtyMoreThanMonth: row.extraQtyMoreThanMonth,
          maxAdjustment30d: row.maxAdjustment30d,
          demandFor30Days: row.demandFor30Days,
          finalReorderQtyStoreStockGt0: row.finalReorderQtyStoreStockGt0,
          qty30DaysFromLast45d: row.qty30DaysFromLast45d,
          reorderQtyNum: row.reorderQtyNum,
          totalReorderAllBranches: row.totalReorderAllBranches,
          branchFormulary: row.branchFormulary,
          totalReorderToday: row.totalReorderToday,
          assortmentQtyBaseStock: row.assortmentQtyBaseStock,
          assortmentBy: row.assortmentBy,
          itemPurchaseType: row.itemPurchaseType,
          salesOrientation: row.salesOrientation,
          category: row.category,
          subCategory: row.subCategory,
          isUpp: row.isUpp,
          uppThiqa: row.uppThiqa,
          uppBasic: row.uppBasic,
          tier: row.tier,
          minOrderUnit: row.minOrderUnit,
          company: row.company,
          supplier: row.supplier,
          barcode: row.barcode,
          reorderPointMin: row.reorderPointMin,
          reorderMax: row.reorderMax,
          reorderQty: row.reorderQty,
          dateOfLastQtyReceivedInBranch: row.dateOfLastQtyReceivedInBranch,
          reason: row.reason,
          assortmentStart: row.assortmentStart,
          assortmentEnd: row.assortmentEnd,
          tmaQty: row.tmaQty,
          tmaStart: row.tmaStart,
          tmaEnd: row.tmaEnd,
          indication: row.indication,
          activeIngredient: row.activeIngredient,
          packSize: row.packSize,
          concentration: row.concentration,
          productTypeForm: row.productTypeForm,
          retailPrice: row.retailPrice,
          vat: row.vat,
          storeItemClassifications: row.storeItemClassifications,
          goodsReceivedLast7Days: row.goodsReceivedLast7Days,
          totalSoldQtyCashLast90: row.totalSoldQtyCashLast90,
          totalSoldQtyOnlineLast90: row.totalSoldQtyOnlineLast90,
          totalSoldQtyInsuranceLast90: row.totalSoldQtyInsuranceLast90,
        );
      }
      print('✅ Loaded rows: ${baseRows.length}');

      // ==========================
      // STEP 4: STATUS
      // ==========================
      print('🔄 Fetching submission status...');
      final additionalDrafts = await repo.fetchAdditionalRequestDrafts(
        runDate: state.runDate,
        branchName: state.branchName,
      );
      final itemsToOrderRaw = await repo.fetchItemsToOrder(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      final itemsToOrder = itemsToOrderRaw.map(ItemToOrder.fromMap).toList();
      final additionalDraftMap = <String, AdditionalRequestEdit>{};

      for (final d in additionalDrafts) {
        final code = (d['item_code'] ?? '').toString();

        additionalDraftMap[code] = AdditionalRequestEdit(
          id: (d['id'] ?? '').toString(),

          itemCode: code,
          itemName: (d['item_name'] ?? '').toString(),
          requestQty: num.tryParse((d['request_qty'] ?? '0').toString()) ?? 0,

          reason: (d['reason'] ?? '').toString(),

          isUrgent:
              (d['contact_logistic'] ?? '').toString().trim().toLowerCase() ==
              'urgent',
        );
      }
      final submissionStatus = await repo.fetchSubmissionStatus(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      print('📊 Submission status: $submissionStatus');

      final sentHistory = await repo.fetchAdditionalRequestsHistoryForBranch(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      print('📦 Additional history count: ${sentHistory.length}');

      final sentAdditional = <String, num>{};
      sentHistory.forEach((code, rows) {
        num total = 0;
        for (final r in rows) {
          final v = r['request_qty'];
          total += (v is num) ? v : (num.tryParse((v ?? '').toString()) ?? 0);
        }
        sentAdditional[code] = total;
      });

      final nextVisible = Set<String>.from(state.visibleColumns);
      nextVisible.add('additional_request');

      emit(
        state.copyWith(
          status: OrdersStatus.loading,
          progress: 92,
          progressMessage: 'Applying filters...',
          submissionStatus: submissionStatus,
          visibleColumns: nextVisible,
          sentAdditionalQtyByItemCode: sentAdditional,
          finalEdits: draftMap,
          itemsToOrder: itemsToOrder,
          additionalEdits: additionalDraftMap,
          sentAdditionalHistoryByItemCode: sentHistory,
        ),
      );

      // ==========================
      // STEP 5: TRACKING
      // ==========================
      print('📡 Loading tracking data...');

      final trackingRaw = await repo.fetchAdditionalRequestsTrackingForBranch(
        runDate: state.runDate,
        branchName: state.branchName,
      );
      final usedAdditionalOrders = trackingRaw.length;
      final trackingRows = trackingRaw
          .map(AdditionalRequestRow.fromMap)
          .toList();

      print('📡 Tracking rows: ${trackingRows.length}');
      final branchAllocationTasks = await repo.fetchBranchAllocationTasks(
        runDate: state.runDate,
        branchName: state.branchName,
      );
      final branchInfo = await repo.fetchBranchInfo(
        branchName: state.branchName,
      );

      final submitStartHour = branchInfo['submit_start_hour'] ?? 21;

      final submitEndHour = branchInfo['submit_end_hour'] ?? 9;
      final maxAdjLimit = branchInfo['max_adj_limit'] ?? 25;

      final orderIncreaseLimit = branchInfo['order_increase_limit'] ?? 10;

      final orderEditLimit = branchInfo['order_edit_limit'] ?? 20;

      final additionalOrderLimit = branchInfo['additional_order_limit'] ?? 10;
      final usedSlots = branchInfo['used_slots'] ?? 0;

      final remainingSlots = branchInfo['remaining_slots'] ?? 0;
      final nextAvailableDate = branchInfo['next_available_date'];

      final daysUntilNextSlot = branchInfo['days_until_next_slot'];
      emit(
        state.copyWith(
          status: OrdersStatus.loading,
          progress: 93,
          submitStartHour: submitStartHour,
          submitEndHour: submitEndHour,
          maxAdjLimit: maxAdjLimit,
          orderIncreaseLimit: orderIncreaseLimit,
          orderEditLimit: orderEditLimit,
          usedMaxAdjSlots: usedSlots,
          usedAdditionalOrders: usedAdditionalOrders,
          nextAvailableDate: nextAvailableDate?.toString(),

          daysUntilNextSlot: daysUntilNextSlot is num
              ? daysUntilNextSlot.toInt()
              : null,
          remainingMaxAdjSlots: remainingSlots,
          additionalOrderLimit: additionalOrderLimit,
          progressMessage: 'Syncing tracking...',
          additionalTrackingRows: trackingRows,
          branchAllocationTasks: branchAllocationTasks,
        ),
      );

      // ==========================
      // STEP 6: FILTERS
      // ==========================
      print('🧠 Applying filters...');

      final searched = _applySearch(baseRows, state.search);

      final orderDays = await repo.fetchBranchOrderDays(
        branchName: state.branchName,
      );
      final orderTiming = _branchOrderTiming(
        now: OperationalDateHelper.nowUae,
        orderDays: orderDays,
        submitStartHour: submitStartHour,
        submitEndHour: submitEndHour,
      );
      final statusTiming = submissionStatus == 'submitted'
          ? _submittedNextOrderTiming(
              runDate: state.runDate,
              fallbackTiming: orderTiming,
              orderDays: orderDays,
              submitStartHour: submitStartHour,
              submitEndHour: submitEndHour,
            )
          : orderTiming;
      final hasOrderOnRunDate = _hasOrderOnRunDate(state.runDate, orderDays);
      final isOrderDay =
          hasOrderOnRunDate && orderTiming.isPreparationWindowActive;
      final isMissingOrder =
          hasOrderOnRunDate && orderTiming.hasMissedOrderWindow;
      final nextOrderDate = _dateKey(statusTiming.orderDate);

      print('Order date: $nextOrderDate | preparation active: $isOrderDay');

      final forceOffWindow = OperationalDateHelper.isMissingWindowForBranch(
        startHour: submitStartHour,
        endHour: submitEndHour,
      );
      final isOrderWindowClosed = !hasOrderOnRunDate || forceOffWindow;
      final forcedNumericFinalOnly = !isOrderDay
          ? false
          : forceOffWindow
          ? false
          : submissionStatus != 'submitted';

      final view = _applyUiFilters(
        rows: searched,
        categoryFilter: state.categoryFilter,
        formularyFilter: state.formularyFilter,
        nonWithSales45Only: state.nonWithSales45Only,
        numericFinalOnly: forcedNumericFinalOnly,
        additionalOnly: state.additionalOnly,
        additionalEdits: additionalDraftMap,
        receivedLast7DaysOnly: state.receivedLast7DaysOnly,
        isSubmitted: submissionStatus == 'submitted',
        isOrderWindowClosed: isOrderWindowClosed,
        sentAdditionalQtyByItemCode: sentAdditional,
        maxAdjZeroItemCodes: maxAdjZeroItemCodes,
      );

      print('🎯 View rows: ${view.length}');

      // ==========================
      // FINAL
      // ==========================
      print('🏁 DONE');
      final prefs = await SharedPreferences.getInstance();

      await prefs.setString('loaded_order_${state.branchName}', state.runDate);
      final uiSettings = await repo.loadUiSettings(
        branchName: state.branchName,
      );
      final savedVisible = uiSettings == null
          ? state.visibleColumns
          : Set<String>.from(
              List<String>.from(uiSettings['visible_columns'] ?? []),
            );

      final savedOrder = uiSettings == null
          ? state.columnOrder
          : List<String>.from(uiSettings['column_order'] ?? []);

      final savedWidths = uiSettings == null
          ? state.columnWidths
          : Map<String, double>.from(
              (uiSettings['column_widths'] ?? {}).map(
                (k, v) => MapEntry(k, (v as num).toDouble()),
              ),
            );
      emit(
        state.copyWith(
          status: OrdersStatus.ready,
          progress: 100,
          progressMessage: 'Done ${baseRows.length}/${baseRows.length}',
          rows: baseRows,
          showCreate: false,
          orderLoadedOnce: true,
          loadedOperationalDate: state.runDate,
          viewRows: view,
          maxAdjZeroItemCodes: maxAdjZeroItemCodes,
          isOrderDay: isOrderDay,
          isMissingOrder: isMissingOrder,
          nextOrderDate: nextOrderDate,
          nextPreparationAt: statusTiming.preparationAt.toIso8601String(),
          nextPreparationDeadlineAt: statusTiming.deadlineAt.toIso8601String(),
          visibleColumns: savedVisible,
          columnOrder: savedOrder,
          columnWidths: savedWidths,
          numericFinalOnly: forcedNumericFinalOnly,
          error: null,
        ),
      );
    } catch (err) {
      print('❌ ERROR: $err');

      emit(state.copyWith(status: OrdersStatus.failure, error: err.toString()));
    }
  }

  // ==========================
  // NEW: Load tracking list only
  // ==========================
  Future<void> _onLoadAdditionalTracking(
    OrdersLoadAdditionalTracking e,
    Emitter<OrdersState> emit,
  ) async {
    try {
      final raw = await repo.fetchAdditionalRequestsTrackingForBranch(
        branchName: state.branchName,
      );
      final rows = raw.map(AdditionalRequestRow.fromMap).toList();

      emit(state.copyWith(additionalTrackingRows: rows));
    } catch (err) {
      // keep UI stable; do not break whole page
    }
  }

  Future<void> _onLoadBranchAllocationTasks(
    OrdersLoadBranchAllocationTasks e,
    Emitter<OrdersState> emit,
  ) async {
    try {
      emit(state.copyWith(isBranchAllocationLoading: true));
      final tasks = await repo.fetchBranchAllocationTasks(
        runDate: state.runDate,
        branchName: state.branchName,
      );
      emit(
        state.copyWith(
          branchAllocationTasks: tasks,
          isBranchAllocationLoading: false,
        ),
      );
    } catch (err) {
      emit(
        state.copyWith(isBranchAllocationLoading: false, error: err.toString()),
      );
    }
  }

  Future<void> _onConfirmBranchAllocationTasks(
    OrdersConfirmBranchAllocationTasks e,
    Emitter<OrdersState> emit,
  ) async {
    final ids = state.outgoingAllocationTasks
        .where((task) => task.isSenderPending)
        .map((task) => task.id)
        .where((id) => id.trim().isNotEmpty)
        .toList();

    if (ids.isEmpty) return;

    try {
      final now = DateTime.now();
      final currentTasks = state.branchAllocationTasks;
      final optimisticTasks = currentTasks.map((task) {
        if (!ids.contains(task.id)) return task;
        return task.copyWith(
          senderStatus: 'confirmed',
          senderNote: e.notesById[task.id] ?? task.senderNote,
          senderConfirmedAt: now,
        );
      }).toList();

      emit(state.copyWith(branchAllocationTasks: optimisticTasks, error: null));
      await repo.confirmBranchAllocationTasks(ids: ids, notesById: e.notesById);
      await _finishCompletedAllocationBatches(
        tasks: optimisticTasks,
        emit: emit,
      );
    } catch (err) {
      emit(state.copyWith(error: err.toString()));
    }
  }

  Future<void> _onSaveBranchAllocationTask(
    OrdersSaveBranchAllocationTask e,
    Emitter<OrdersState> emit,
  ) async {
    final previousTasks = state.branchAllocationTasks;
    final savedTask = previousTasks
        .where((task) => task.id == e.id)
        .cast<BranchAllocationTask?>()
        .firstOrNull;
    final normalizedStatus = e.senderStatus.trim().toLowerCase();
    final isDone =
        normalizedStatus == 'confirmed' ||
        normalizedStatus == 'no_send' ||
        normalizedStatus == 'rejected' ||
        normalizedStatus == 'reject';
    final now = DateTime.now();
    final optimisticTasks = previousTasks.map((task) {
      if (task.id != e.id) return task;
      return task.copyWith(
        qtySend: e.qtySend,
        senderStatus: normalizedStatus,
        senderNote: e.senderNote,
        senderConfirmedAt: isDone ? now : task.senderConfirmedAt,
      );
    }).toList();

    emit(state.copyWith(branchAllocationTasks: optimisticTasks, error: null));

    try {
      await repo.saveBranchAllocationTask(
        id: e.id,
        qtySend: e.qtySend,
        senderStatus: e.senderStatus,
        senderNote: e.senderNote,
      );
      if (isDone && savedTask != null) {
        await _finishCompletedAllocationBatches(
          tasks: optimisticTasks,
          emit: emit,
        );
      }
    } catch (err) {
      emit(
        state.copyWith(
          branchAllocationTasks: previousTasks,
          error: err.toString(),
        ),
      );
    }
  }

  Future<void> _finishCompletedAllocationBatches({
    required List<BranchAllocationTask> tasks,
    required Emitter<OrdersState> emit,
  }) async {
    final byBatch = <String, List<BranchAllocationTask>>{};
    for (final task in tasks) {
      if (task.fromBranch != state.branchName || task.isBatchFinished) {
        continue;
      }
      final key = task.batchId.trim().isEmpty
          ? '${task.runDate}::${task.fromBranch}'
          : task.batchId;
      byBatch.putIfAbsent(key, () => <BranchAllocationTask>[]).add(task);
    }

    var changed = false;
    for (final batchRows in byBatch.values) {
      if (batchRows.isEmpty || !batchRows.every((task) => task.isSenderDone)) {
        continue;
      }
      final first = batchRows.first;
      await repo.finishBranchAllocationBatch(
        runDate: first.runDate,
        branchName: state.branchName,
        batchId: first.batchId,
      );
      changed = true;
    }

    if (!changed) return;
    final refreshedTasks = await repo.fetchBranchAllocationTasks(
      runDate: state.runDate,
      branchName: state.branchName,
    );
    emit(state.copyWith(branchAllocationTasks: refreshedTasks, error: null));
  }

  Future<void> _onFinishBranchAllocationBatch(
    OrdersFinishBranchAllocationBatch e,
    Emitter<OrdersState> emit,
  ) async {
    try {
      emit(state.copyWith(isBranchAllocationLoading: true, error: null));
      await repo.finishBranchAllocationBatch(
        runDate: state.runDate,
        branchName: state.branchName,
        batchId: e.batchId,
      );
      final tasks = await repo.fetchBranchAllocationTasks(
        runDate: state.runDate,
        branchName: state.branchName,
      );
      emit(
        state.copyWith(
          branchAllocationTasks: tasks,
          isBranchAllocationLoading: false,
        ),
      );
    } catch (err) {
      emit(
        state.copyWith(isBranchAllocationLoading: false, error: err.toString()),
      );
    }
  }

  // ==========================
  // Search
  // ==========================
  void _onSearchChanged(OrdersSearchChanged e, Emitter<OrdersState> emit) {
    final nextSearch = e.search;

    final view = _applyUiFilters(
      rows: _applySearch(state.rows, nextSearch),
      categoryFilter: state.categoryFilter,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: state.additionalOnly,
      additionalEdits: state.additionalEdits,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );

    emit(state.copyWith(search: nextSearch, viewRows: view));
  }

  List<DailyOrderRow> _applySearch(List<DailyOrderRow> rows, String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return rows;

    bool hit(DailyOrderRow r) {
      final a = r.itemCode.toLowerCase();
      final b = r.itemName.toLowerCase();
      final bc = (r.barcode ?? '').toLowerCase();
      return a.contains(s) || b.contains(s) || bc.contains(s);
    }

    return rows.where(hit).toList();
  }

  // ==========================
  // Columns
  // ==========================
  void _onSetColumnVisible(
    OrdersSetColumnVisible e,
    Emitter<OrdersState> emit,
  ) {
    if (e.columnKey == 'additional_request' && !e.visible) {
      return;
    }

    final next = Set<String>.from(state.visibleColumns);

    if (e.visible) {
      next.add(e.columnKey);
    } else {
      next.remove(e.columnKey);
    }

    emit(state.copyWith(visibleColumns: next));
  }

  void _onReorderColumns(OrdersReorderColumns e, Emitter<OrdersState> emit) {
    final current = List<String>.from(state.columnOrder);

    current.removeWhere((c) => c != 'additional_request');

    final finalOrder = [...e.columns, 'additional_request'];

    emit(state.copyWith(columnOrder: finalOrder));
  }

  void _onResetColumnsToDefault(
    OrdersResetColumnsToDefault e,
    Emitter<OrdersState> emit,
  ) {
    emit(
      state.copyWith(
        visibleColumns: OrdersState.defaultVisibleInTable.toSet(),
        columnOrder: OrdersState.defaultColumnOrder,
      ),
    );
  }

  // ==========================
  // Filters
  // ==========================
  void _onCategoryChanged(OrdersCategoryChanged e, Emitter<OrdersState> emit) {
    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: e.category,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: state.additionalOnly,
      additionalEdits: state.additionalEdits,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );
    emit(state.copyWith(categoryFilter: e.category, viewRows: view));
  }

  void _onFormularyChanged(
    OrdersFormularyChanged e,
    Emitter<OrdersState> emit,
  ) {
    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: state.categoryFilter,
      formularyFilter: e.formulary,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: state.additionalOnly,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      additionalEdits: state.additionalEdits,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );
    emit(state.copyWith(formularyFilter: e.formulary, viewRows: view));
  }

  void _onNonWithSales45Toggled(
    OrdersNonWithSales45Toggled e,
    Emitter<OrdersState> emit,
  ) {
    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: state.categoryFilter,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: e.value,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: state.additionalOnly,
      additionalEdits: state.additionalEdits,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );
    emit(state.copyWith(nonWithSales45Only: e.value, viewRows: view));
  }

  void _onNumericFinalOnlyToggled(
    OrdersNumericFinalOnlyToggled e,
    Emitter<OrdersState> emit,
  ) {
    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: state.categoryFilter,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: e.value,
      additionalOnly: state.additionalOnly,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      additionalEdits: state.additionalEdits,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );

    emit(state.copyWith(numericFinalOnly: e.value, viewRows: view));
  }

  void _onAdditionalOnlyToggled(
    OrdersAdditionalOnlyToggled e,
    Emitter<OrdersState> emit,
  ) {
    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: state.categoryFilter,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: e.value,
      additionalEdits: state.additionalEdits,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );

    emit(state.copyWith(additionalOnly: e.value, viewRows: view));
  }

  void _onClearAllFilters(OrdersClearAllFilters e, Emitter<OrdersState> emit) {
    const category = 'ALL';
    const formulary = 'ALL';
    const nonSales = false;
    const search = '';
    const receivedLast7DaysOnly = false;
    const numericFinalOnly = false;
    const additionalOnly = false;

    final view = _applyUiFilters(
      rows: _applySearch(state.rows, search),
      categoryFilter: category,
      formularyFilter: formulary,
      nonWithSales45Only: nonSales,
      numericFinalOnly: numericFinalOnly,
      additionalOnly: additionalOnly,
      additionalEdits: state.additionalEdits,
      receivedLast7DaysOnly: receivedLast7DaysOnly,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );
    emit(
      state.copyWith(
        search: search,
        categoryFilter: category,
        formularyFilter: formulary,
        nonWithSales45Only: nonSales,
        numericFinalOnly: numericFinalOnly,
        additionalOnly: additionalOnly,
        receivedLast7DaysOnly: false,
        viewRows: view,
      ),
    );
  }

  List<DailyOrderRow> _applyUiFilters({
    required List<DailyOrderRow> rows,
    required String categoryFilter,
    required String formularyFilter,
    required bool nonWithSales45Only,
    required bool numericFinalOnly,
    required bool additionalOnly,
    required bool receivedLast7DaysOnly,
    required bool isSubmitted,
    required bool isOrderWindowClosed,
    required Map<String, AdditionalRequestEdit> additionalEdits,
    required Map<String, num> sentAdditionalQtyByItemCode,
    Set<String>? maxAdjZeroItemCodes,
  }) {
    final zeroMaxAdjCodes = maxAdjZeroItemCodes ?? state.maxAdjZeroItemCodes;

    bool matchCategory(DailyOrderRow r) {
      if (categoryFilter == 'ALL') return true;
      final cat = (r.category ?? '').toString().trim();
      return cat == categoryFilter;
    }

    bool matchFormulary(DailyOrderRow r) {
      if (formularyFilter == 'ALL') return true;
      final f = (r.branchFormulary ?? '').toString().trim().toUpperCase();
      return f == formularyFilter.toUpperCase();
    }

    bool matchNonWithSales45(DailyOrderRow r) {
      if (!nonWithSales45Only) return true;
      final sales45 = _toNum(r.qty30DaysFromLast45d);
      return zeroMaxAdjCodes.contains(r.itemCode) && sales45 > 0;
    }

    bool matchNumericFinalOnly(DailyOrderRow r) {
      if (!numericFinalOnly) return true;

      return _isStrictNumericFinalReorder(r.finalReorderQtyStoreStockGt0);
    }

    bool matchAdditionalOnly(DailyOrderRow r) {
      if (!additionalOnly) return true;
      final hasLocalDraft = additionalEdits.containsKey(r.itemCode);
      final sentQty = sentAdditionalQtyByItemCode[r.itemCode] ?? 0;
      final hasSent = sentQty > 0;
      return hasLocalDraft || hasSent;
    }

    bool matchReceivedLast7Days(DailyOrderRow r) {
      if (!receivedLast7DaysOnly) {
        return true;
      }

      final received = (r.goodsReceivedLast7Days ?? '')
          .toString()
          .toLowerCase();

      final storeStock = _toNum(r.storeStock);

      final totalReorderToday = _toNum(r.totalReorderToday);

      if (!received.contains('received')) {
        return false;
      }

      if (storeStock <= 0) {
        return false;
      }

      // =========================
      // AFTER SUBMIT OR WINDOW CLOSED
      // =========================

      if (isSubmitted || isOrderWindowClosed) {
        return true;
      }

      // =========================
      // ACTIVE ORDER WINDOW
      // =========================

      return storeStock > totalReorderToday;
    }

    return rows.where((r) {
      return matchCategory(r) &&
          matchFormulary(r) &&
          matchNonWithSales45(r) &&
          matchNumericFinalOnly(r) &&
          matchAdditionalOnly(r) &&
          matchReceivedLast7Days(r);
    }).toList();
  }

  bool _isStrictNumericFinalReorder(String? v) {
    final s = (v ?? '').toString().trim();
    if (s.isEmpty) return false;
    final normalized = s.replaceAll(',', '');
    return num.tryParse(normalized) != null;
  }

  num _toNum(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v;
    final s = v.toString().trim();
    if (s.isEmpty) return 0;
    return num.tryParse(s.replaceAll(',', '')) ?? 0;
  }

  // ==========================
  // Side panel selection
  // ==========================
  void _onSelectItemForEdit(
    OrdersSelectItemForEdit e,
    Emitter<OrdersState> emit,
  ) {
    emit(state.copyWith(selectedItemCode: e.itemCode));
  }

  void _onClearSelection(OrdersClearSelection e, Emitter<OrdersState> emit) {
    emit(state.copyWith(selectedItemCode: null));
  }

  // ==========================
  // Final edits
  // ==========================
  void _onApplyFinalEdit(OrdersApplyFinalEdit e, Emitter<OrdersState> emit) {
    final next = Map<String, FinalReorderEdit>.from(state.finalEdits);
    final reason = e.reason.trim();

    if (e.newQty == e.oldQty) {
      next.remove(e.itemCode);
      emit(state.copyWith(finalEdits: next));
      return;
    }

    if (reason.isEmpty) return;

    next[e.itemCode] = FinalReorderEdit(
      itemCode: e.itemCode,
      oldQty: e.oldQty,
      newQty: e.newQty,
      reason: reason,
      applyMaxAdj: e.applyMaxAdj,
    );

    emit(state.copyWith(finalEdits: next));
  }

  Future<void> _onResetFinalEdit(
    OrdersResetFinalEdit e,
    Emitter<OrdersState> emit,
  ) async {
    await _resetSavedEdits(emit, [e.itemCode]);
  }

  Future<void> _onClearAllEdits(
    OrdersClearAllEdits e,
    Emitter<OrdersState> emit,
  ) async {
    await _resetSavedEdits(emit, null);
  }

  Future<void> _resetSavedEdits(
    Emitter<OrdersState> emit,
    List<String>? codes,
  ) async {
    final date = state.runDate;
    final branch = state.branchName;
    try {
      final snapshot = await repo.prepareOrderSubmission(
        runDate: date,
        branchName: branch,
      );
      final reset = await repo.resetSavedOrderDrafts(
        snapshot,
        codes ?? snapshot.drafts.map((d) => d.itemCode).toList(),
      );
      if (state.runDate != date || state.branchName != branch) return;
      emit(state.copyWith(finalEdits: savedDraftEdits(reset), error: null));
    } catch (error) {
      if (state.runDate == date && state.branchName == branch) {
        emit(state.copyWith(error: 'The saved change was not reset. $error'));
      }
    }
  }

  static Map<String, FinalReorderEdit> savedDraftEdits(
    OrderSubmissionSnapshot snapshot,
  ) => {
    for (final d in snapshot.drafts)
      d.itemCode: FinalReorderEdit(
        itemCode: d.itemCode,
        oldQty: d.oldQty,
        newQty: d.newQty,
        reason: d.reason,
        applyMaxAdj: d.applyMaxAdj,
      ),
  };

  void _onColumnResized(OrdersColumnResized e, Emitter<OrdersState> emit) {
    final next = Map<String, double>.from(state.columnWidths);
    next[e.columnKey] = e.width;
    emit(state.copyWith(columnWidths: next));
  }

  // ==========================
  // Additional requests (local draft)
  // ==========================
  Future<void> _onApplyAdditionalRequest(
    OrdersApplyAdditionalRequest e,
    Emitter<OrdersState> emit,
  ) async {
    final code = e.itemCode.trim();
    final name = e.itemName.trim();
    final reason = e.reason.trim();

    if (code.isEmpty) return;
    if (name.isEmpty) return;
    if (e.requestQty <= 0) return;
    if (reason.isEmpty) return;

    await repo.upsertAdditionalRequestDraft(
      runDate: state.runDate,
      branchName: state.branchName,
      itemCode: code,
      itemName: name,
      requestQty: e.requestQty,
      reason: reason,
      isUrgent: e.isUrgent,
    );

    final drafts = await repo.fetchAdditionalRequestDrafts(
      runDate: state.runDate,
      branchName: state.branchName,
    );

    final next = <String, AdditionalRequestEdit>{};

    for (final d in drafts) {
      final code = (d['item_code'] ?? '').toString();

      next[code] = AdditionalRequestEdit(
        id: (d['id'] ?? '').toString(),
        itemCode: code,
        itemName: (d['item_name'] ?? '').toString(),
        requestQty: num.tryParse((d['request_qty'] ?? '0').toString()) ?? 0,
        reason: (d['reason'] ?? '').toString(),
        isUrgent:
            (d['contact_logistic'] ?? '').toString().trim().toLowerCase() ==
            'urgent',
      );
    }

    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: state.categoryFilter,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: state.additionalOnly,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      additionalEdits: next,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );

    emit(
      state.copyWith(
        additionalEdits: next,
        viewRows: view,

        usedAdditionalOrders: state.additionalTrackingRows.length + next.length,
      ),
    );
  }

  Future<void> _onRemoveAdditionalRequest(
    OrdersRemoveAdditionalRequest e,
    Emitter<OrdersState> emit,
  ) async {
    final next = Map<String, AdditionalRequestEdit>.from(state.additionalEdits);

    final draft = next[e.itemCode];

    if (draft != null) {
      await repo.deleteAdditionalRequestDraft(id: draft.id);
    }

    next.remove(e.itemCode);

    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: state.categoryFilter,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: state.additionalOnly,
      receivedLast7DaysOnly: state.receivedLast7DaysOnly,
      additionalEdits: next,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );

    emit(
      state.copyWith(
        additionalEdits: next,
        viewRows: view,

        usedAdditionalOrders: state.additionalTrackingRows.length + next.length,
      ),
    );
  }

  // ==========================
  // Send additional requests to DB
  // ==========================
  Future<void> _onSendAdditionalRequestsPressed(
    OrdersSendAdditionalRequestsPressed e,
    Emitter<OrdersState> emit,
  ) async {
    final zone = e.zone.trim();
    if (zone.isEmpty) return;
    if (state.branchName.trim().isEmpty) return;

    if (state.additionalEdits.isEmpty) return;

    emit(
      state.copyWith(
        status: OrdersStatus.loading,
        error: null,
        progressMessage: 'Sending additional requests...',
      ),
    );

    try {
      final closure = await repo.fetchAdditionalClosure();
      if (closure != null) {
        emit(state.copyWith(status: OrdersStatus.failure, error: closure));
        return;
      }
      final nowIso = DateTime.now().toIso8601String();

      const uuid = Uuid();
      final requestGroupId = uuid.v4();
      final rowsByCode = <String, DailyOrderRow>{};
      for (final r in state.rows) {
        rowsByCode[r.itemCode] = r;
      }
      final payload = state.additionalEdits.values.map((a) {
        final row = rowsByCode[a.itemCode];

        return <String, dynamic>{
          'request_group_id': requestGroupId,
          'run_date': state.runDate,
          'zone': zone,
          'branch_name': state.branchName,
          'item_code': a.itemCode,
          'item_name': a.itemName,
          'request_qty': a.requestQty,
          'reason': a.reason,
          'status': 'pending',
          'contact_logistic': a.isUrgent ? 'urgent' : null,
          'created_at': nowIso,

          'branch_stock': row?.branchStock,
          'store_stock': row?.storeStock,
          'sales_45d': row?.qty30DaysFromLast45d,
          'final_reorder_qty': row?.finalReorderQtyStoreStockGt0,
          'item_purchase_type': row?.itemPurchaseType,
          'store_item_classifications': row?.storeItemClassifications,
          'supplier': row?.supplier,
          'barcode': row?.barcode,
          'category': row?.category,
          'max_type': null,
        };
      }).toList();
      await repo.insertAdditionalRequests(
        runDate: state.runDate,
        zone: zone,
        branchName: state.branchName,
        rows: payload,
      );
      for (final a in state.additionalEdits.values) {
        await repo.deleteAdditionalRequestDraft(id: a.id);
      }
      final sentAdditionalQty = await repo.fetchAdditionalRequestsForBranch(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      final sentHistory = await repo.fetchAdditionalRequestsHistoryForBranch(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      final trackingRaw = await repo.fetchAdditionalRequestsTrackingForBranch(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      final trackingRows = trackingRaw
          .map(AdditionalRequestRow.fromMap)
          .toList();
      final usedAdditionalOrders = trackingRows.length;
      final view = _applyUiFilters(
        rows: _applySearch(state.rows, state.search),
        categoryFilter: state.categoryFilter,
        formularyFilter: state.formularyFilter,
        nonWithSales45Only: state.nonWithSales45Only,
        numericFinalOnly: state.numericFinalOnly,
        receivedLast7DaysOnly: state.receivedLast7DaysOnly,
        additionalOnly: state.additionalOnly,
        additionalEdits: const {},
        sentAdditionalQtyByItemCode: sentAdditionalQty,
        isSubmitted: state.isSubmitted,
        isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
          startHour: state.submitStartHour,
          endHour: state.submitEndHour,
        ),
      );

      emit(
        state.copyWith(
          status: OrdersStatus.ready,
          additionalEdits: const {},
          sentAdditionalQtyByItemCode: sentAdditionalQty,
          sentAdditionalHistoryByItemCode: sentHistory,
          additionalTrackingRows: trackingRows,

          usedAdditionalOrders: usedAdditionalOrders,

          viewRows: view,
          progressMessage: 'Additional requests sent',
        ),
      );
    } catch (err) {
      final message = err is PostgrestException && err.code == 'PT423'
          ? err.message
          : err.toString();
      emit(state.copyWith(status: OrdersStatus.failure, error: message));
    }
  }

  // ==========================
  // Submit order (save edits + status -> submitted)
  // ==========================
  Future<void> _onSubmitOrderPressed(
    OrdersSubmitOrderPressed e,
    Emitter<OrdersState> emit,
  ) async {
    if (!state.isOrderDay || _submissionInFlight) return;
    final zone = e.zone.trim();
    if (zone.isEmpty) return;
    if (state.branchName.trim().isEmpty) return;
    final snapshot = e.snapshot;
    if (snapshot.branch != state.branchName ||
        snapshot.runDate != state.runDate) {
      return;
    }
    _submissionInFlight = true;

    emit(
      state.copyWith(
        status: OrdersStatus.loading,
        error: null,
        progressMessage: 'Submitting order...',
      ),
    );

    try {
      await repo.submitSavedOrderDrafts(snapshot);
      if (state.runDate != snapshot.runDate ||
          state.branchName != snapshot.branch) {
        return;
      }
      // A failed display reload cannot turn a committed submission into a
      // failed save. Keep the confirmed edits visible until a later refresh.
      var submittedRows = state.rows;
      var reloadFailed = false;
      try {
        submittedRows = await repo.fetchOrdersAll(
          runDate: snapshot.runDate,
          branchName: snapshot.branch,
          batchSize: DataBatchConfig.batchSize,
        );
      } catch (_) {
        reloadFailed = true;
      }
      if (state.runDate != snapshot.runDate ||
          state.branchName != snapshot.branch) {
        return;
      }
      final nextVisible = Set<String>.from(state.visibleColumns);
      nextVisible.add('additional_request');

      final view = _applyUiFilters(
        rows: _applySearch(submittedRows, state.search),
        categoryFilter: state.categoryFilter,
        formularyFilter: state.formularyFilter,
        nonWithSales45Only: state.nonWithSales45Only,
        numericFinalOnly: false,
        additionalOnly: state.additionalOnly,
        receivedLast7DaysOnly: state.receivedLast7DaysOnly,
        additionalEdits: state.additionalEdits,
        sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
        isSubmitted: state.isSubmitted,
        isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
          startHour: state.submitStartHour,
          endHour: state.submitEndHour,
        ),
      );

      emit(
        state.copyWith(
          status: OrdersStatus.ready,
          submissionStatus: 'submitted',
          rows: submittedRows,
          visibleColumns: nextVisible,
          numericFinalOnly: false,
          viewRows: view,
          progressMessage: reloadFailed
              ? 'Submitted successfully. Refresh to reload the order.'
              : 'Submitted',
          finalEdits: reloadFailed ? savedDraftEdits(snapshot) : const {},
        ),
      );
    } catch (err) {
      if (state.runDate == snapshot.runDate &&
          state.branchName == snapshot.branch) {
        emit(
          state.copyWith(status: OrdersStatus.failure, error: err.toString()),
        );
      }
    } finally {
      _submissionInFlight = false;
    }
  }

  Future<void> _onLoadMismatch(
    OrdersLoadMismatch e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isMismatchLoading: true));

    final data = await repo.fetchMismatch(branch: state.branchName);

    emit(
      state.copyWith(
        status: OrdersStatus.ready,
        mismatchItems: data,
        isMismatchLoading: false,
      ),
    );
  }

  Future<void> _onAddMismatch(
    OrdersAddMismatch e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isMismatchLoading: true));

    try {
      await repo.insertMismatch(e.data);

      final newList = await repo.fetchMismatch(branch: state.branchName);

      emit(
        state.copyWith(
          status: OrdersStatus.ready,
          mismatchItems: newList,
          error: null,
          isMismatchLoading: false,
          lastActionSuccess: true,
          showMismatchResult: true,
        ),
      );
    } catch (err) {
      emit(
        state.copyWith(
          status: OrdersStatus.ready,
          error: err.toString(),
          lastActionSuccess: false,
          showMismatchResult: true,
          isMismatchLoading: false,
        ),
      );
    }
  }

  Future<void> _onUpdateMismatch(
    OrdersUpdateMismatch e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isMismatchLoading: true));

    await repo.updateMismatch(
      id: e.id,
      system: e.system,
      actual: e.actual,
      old: e.old,
    );
    emit(state.copyWith(isMismatchLoading: true));

    add(const OrdersLoadMismatch());
  }

  Future<void> _onDeleteMismatch(
    OrdersDeleteMismatch e,
    Emitter<OrdersState> emit,
  ) async {
    if (state.isMismatchLoading) return;

    emit(state.copyWith(isMismatchLoading: true));

    try {
      await repo.deleteMismatch(e.id);

      add(const OrdersLoadMismatch());
    } catch (err) {
      emit(state.copyWith(error: err.toString()));
    }

    emit(state.copyWith(isMismatchLoading: false));
  }

  void _onToggleMismatchEdit(
    OrdersToggleMismatchEdit e,
    Emitter<OrdersState> emit,
  ) {
    emit(state.copyWith(editingMismatchId: e.id));
  }

  void _onSearchMismatchList(
    OrdersSearchMismatchList e,
    Emitter<OrdersState> emit,
  ) {
    emit(state.copyWith(mismatchSearch: e.query));
  }

  EventTransformer<T> debounce<T>() {
    return (events, mapper) =>
        events.debounce(const Duration(milliseconds: 300)).switchMap(mapper);
  }

  Future<void> _onSearchByCode(
    OrdersSearchMismatchItemsCode e,
    Emitter<OrdersState> emit,
  ) async {
    final res = await repo.searchItemsByCode(e.query);
    emit(state.copyWith(mismatchSuggestions: res));
  }

  Future<void> _onSearchByName(
    OrdersSearchMismatchItemsName e,
    Emitter<OrdersState> emit,
  ) async {
    final res = await repo.searchItemsByName(e.query);
    emit(state.copyWith(mismatchSuggestions: res));
  }

  Future<void> _onSearchMismatch(
    OrdersSearchMismatchItems e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(mismatchSuggestions: []));
  }

  Future<void> _onLoadMaxAdj(
    OrdersLoadMaxAdj e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isMaxAdjLoading: true));

    final data = await repo.fetchMaxAdj(branch: state.branchName);

    final branchInfo = await repo.fetchBranchInfo(branchName: state.branchName);

    emit(
      state.copyWith(
        status: OrdersStatus.ready,
        maxAdjItems: data,
        usedMaxAdjSlots: branchInfo['used_slots'] ?? 0,
        remainingMaxAdjSlots: branchInfo['remaining_slots'] ?? 0,
        isMaxAdjLoading: false,
      ),
    );
  }

  Future<void> _onAddMaxAdj(
    OrdersAddMaxAdj e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isMaxAdjLoading: true));

    try {
      await repo.insertMaxAdj(e.data);

      final newList = await repo.fetchMaxAdj(branch: state.branchName);
      final branchInfo = await repo.fetchBranchInfo(
        branchName: state.branchName,
      );
      emit(
        state.copyWith(
          status: OrdersStatus.ready,
          maxAdjItems: newList,

          usedMaxAdjSlots: branchInfo['used_slots'] ?? 0,

          remainingMaxAdjSlots: branchInfo['remaining_slots'] ?? 0,

          error: null,
          isMaxAdjLoading: false,
          lastActionSuccess: true,
          showMismatchResult: true,
        ),
      );
    } catch (err) {
      String message = err.toString();

      if (message.contains('Item already exists')) {
        message = 'This item already in the Max list.';
      }

      if (message.contains('Max limit reached')) {
        message =
            'You have reached your Max Adjustment limit.\n'
            'Deleted items remain reserved for 30 days.';
      }

      emit(state.copyWith(showMismatchResult: false));

      await Future.delayed(const Duration(milliseconds: 50));

      emit(
        state.copyWith(
          status: OrdersStatus.ready,
          error: message,
          lastActionSuccess: false,
          showMismatchResult: true,
          isMaxAdjLoading: false,
        ),
      );
    }
  }

  Future<void> _onDeleteMaxAdj(
    OrdersDeleteMaxAdj e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isMaxAdjLoading: true));

    await repo.deleteMaxAdj(e.id);

    add(const OrdersLoadMaxAdj());
  }

  void _onSearchMaxAdjList(
    OrdersSearchMaxAdjList e,
    Emitter<OrdersState> emit,
  ) {
    emit(state.copyWith(maxAdjSearch: e.query));
  }

  Future<void> _onExportPressed(
    OrdersExportPressed e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isExporting: true));

    await Future.delayed(const Duration(milliseconds: 100));

    try {
      final columns = state.columnOrder
          .where((c) => state.visibleColumns.contains(c))
          .toList();

      final rows = state.viewRows.map((r) {
        final map = <String, dynamic>{};

        for (final col in columns) {
          map[col] = OrderRowMapper.getValue(
            r,
            col,
            state.sentAdditionalQtyByItemCode,
          );
        }

        return map;
      }).toList();

      await ExcelExporter.exportOrdersWeb(rows: rows, columns: columns);

      emit(state.copyWith(isExporting: false));
    } catch (e) {
      emit(state.copyWith(isExporting: false));
    }
  }

  Future<void> _onClearFiltersOnly(
    OrdersClearFiltersOnly e,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isRemovingFilters: true));

    await Future.delayed(const Duration(milliseconds: 250));

    const category = 'ALL';
    const formulary = 'ALL';
    const nonSales = false;
    const numericFinalOnly = false;
    const additionalOnly = false;
    const receivedLast7DaysOnly = false;

    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: category,
      formularyFilter: formulary,
      nonWithSales45Only: nonSales,
      numericFinalOnly: numericFinalOnly,
      additionalOnly: additionalOnly,
      additionalEdits: state.additionalEdits,
      receivedLast7DaysOnly: receivedLast7DaysOnly,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );

    emit(
      state.copyWith(
        categoryFilter: category,
        formularyFilter: formulary,
        nonWithSales45Only: nonSales,
        numericFinalOnly: numericFinalOnly,
        additionalOnly: additionalOnly,
        receivedLast7DaysOnly: receivedLast7DaysOnly,
        viewRows: view,
        isRemovingFilters: false,
      ),
    );
  }

  Future<void> _onRefreshOperationalDate(
    OrdersRefreshOperationalDate event,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(runDate: OperationalDateHelper.operationalDate));
  }

  void _onReceivedLast7DaysToggled(
    OrdersReceivedLast7DaysToggled e,
    Emitter<OrdersState> emit,
  ) {
    final view = _applyUiFilters(
      rows: _applySearch(state.rows, state.search),
      categoryFilter: state.categoryFilter,
      formularyFilter: state.formularyFilter,
      nonWithSales45Only: state.nonWithSales45Only,
      numericFinalOnly: state.numericFinalOnly,
      additionalOnly: state.additionalOnly,
      receivedLast7DaysOnly: e.value,
      additionalEdits: state.additionalEdits,
      sentAdditionalQtyByItemCode: state.sentAdditionalQtyByItemCode,
      isSubmitted: state.isSubmitted,
      isOrderWindowClosed: OperationalDateHelper.isMissingWindowForBranch(
        startHour: state.submitStartHour,
        endHour: state.submitEndHour,
      ),
    );

    emit(state.copyWith(receivedLast7DaysOnly: e.value, viewRows: view));
  }

  Future<void> _onLoadItemsToOrder(
    OrdersLoadItemsToOrder event,
    Emitter<OrdersState> emit,
  ) async {
    try {
      final raw = await repo.fetchItemsToOrder(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      final items = raw.map(ItemToOrder.fromMap).toList();

      emit(state.copyWith(itemsToOrder: items));
    } catch (_) {}
  }

  Future<void> _onAddItemToOrder(
    OrdersAddItemToOrder event,
    Emitter<OrdersState> emit,
  ) async {
    emit(state.copyWith(isAddingItemToOrder: true));

    try {
      await repo.createItemToOrder(
        runDate: state.runDate,
        branchName: state.branchName,
        itemCode: event.itemCode,
        itemName: event.itemName,
        qty: event.qty,
        reason: event.reason,
        requestedBy: event.requestedBy,
      );

      final raw = await repo.fetchItemsToOrder(
        runDate: state.runDate,
        branchName: state.branchName,
      );

      final items = raw.map(ItemToOrder.fromMap).toList();

      emit(state.copyWith(itemsToOrder: items, isAddingItemToOrder: false));
    } catch (e) {
      emit(state.copyWith(isAddingItemToOrder: false));
    }
  }

  Future<void> _onDeleteItemToOrder(
    OrdersDeleteItemToOrder event,
    Emitter<OrdersState> emit,
  ) async {
    await repo.deleteItemToOrder(id: event.id);

    final itemsRaw = await repo.fetchItemsToOrder(
      runDate: state.runDate,
      branchName: state.branchName,
    );

    final items = itemsRaw.map(ItemToOrder.fromMap).toList();

    emit(state.copyWith(itemsToOrder: items));
  }

  Future<void> _onIgnoreItemToOrder(
    OrdersIgnoreItemToOrder event,
    Emitter<OrdersState> emit,
  ) async {
    await repo.updateItemToOrderStatus(id: event.id, status: 'ignored');

    add(const OrdersLoadItemsToOrder());
  }

  Future<void> _onSearchItemsToOrder(
    OrdersSearchItemsToOrder event,
    Emitter<OrdersState> emit,
  ) async {
    try {
      if (event.query.trim().length < 2) {
        emit(state.copyWith(mismatchSuggestions: []));
        return;
      }

      final result = await repo.searchItemsToOrderSuggestions(event.query);

      emit(state.copyWith(mismatchSuggestions: result));
    } catch (_) {}
  }

  Future<void> _onCheckAutoLoad(
    OrdersCheckAutoLoad event,
    Emitter<OrdersState> emit,
  ) async {
    final prefs = await SharedPreferences.getInstance();

    final key = 'loaded_order_${state.branchName}';

    final savedDate = prefs.getString(key);

    final currentDate = OperationalDateHelper.operationalDate;

    print('SAVED DATE = $savedDate');
    print('CURRENT DATE = $currentDate');

    if (savedDate == currentDate) {
      add(const OrdersLoadAll());
    } else {
      emit(state.copyWith(showCreate: true, status: OrdersStatus.ready));
    }
  }

  Future<void> _onSaveUiSettings(
    OrdersSaveUiSettings event,
    Emitter<OrdersState> emit,
  ) async {
    await repo.saveUiSettings(
      branchName: state.branchName,
      visibleColumns: state.visibleColumns.toList(),
      columnOrder: state.columnOrder,
      columnWidths: state.columnWidths,
    );
  }

  Future<void> _onLoadUiSettings(
    OrdersLoadUiSettings event,
    Emitter<OrdersState> emit,
  ) async {
    final data = await repo.loadUiSettings(branchName: state.branchName);

    if (data == null) return;

    emit(
      state.copyWith(
        visibleColumns: Set<String>.from(
          List<String>.from(data['visible_columns'] ?? []),
        ),

        columnOrder: List<String>.from(data['column_order'] ?? []),

        columnWidths: Map<String, double>.from(
          (data['column_widths'] ?? {}).map(
            (k, v) => MapEntry(k, (v as num).toDouble()),
          ),
        ),
      ),
    );
  }

  Future<void> _onDeleteUiSettings(
    OrdersDeleteUiSettings event,
    Emitter<OrdersState> emit,
  ) async {
    await repo.deleteUiSettings(branchName: state.branchName);

    emit(
      state.copyWith(
        visibleColumns: OrdersState.defaultVisibleInTable.toSet(),

        columnOrder: OrdersState.defaultColumnOrder,

        columnWidths: const {},

        viewRows: state.viewRows,
      ),
    );
  }

  _BranchOrderTiming _branchOrderTiming({
    required DateTime now,
    required List<String> orderDays,
    required int submitStartHour,
    required int submitEndHour,
  }) {
    const dayNumbers = {
      'monday': 1,
      'tuesday': 2,
      'wednesday': 3,
      'thursday': 4,
      'friday': 5,
      'saturday': 6,
      'sunday': 7,
    };

    final normalized = orderDays
        .map((e) => e.trim().toLowerCase())
        .where(dayNumbers.containsKey)
        .map((e) => dayNumbers[e]!)
        .toSet();

    final fallbackOrderDate = OperationalDateHelper.operationalNow;
    if (normalized.isEmpty) {
      return _BranchOrderTiming.fromOrderDate(
        fallbackOrderDate,
        now: now,
        submitStartHour: submitStartHour,
        submitEndHour: submitEndHour,
        hasMissedOrderWindow: false,
      );
    }

    final today = DateTime(now.year, now.month, now.day);
    _BranchOrderTiming? lastEndedTiming;

    for (var offset = -14; offset <= 14; offset++) {
      final candidate = DateTime(today.year, today.month, today.day + offset);
      if (normalized.contains(candidate.weekday)) {
        final timing = _BranchOrderTiming.fromOrderDate(
          candidate,
          now: now,
          submitStartHour: submitStartHour,
          submitEndHour: submitEndHour,
          hasMissedOrderWindow: false,
        );

        if (!now.isBefore(timing.deadlineAt)) {
          lastEndedTiming = timing;
          continue;
        }

        final missedToday =
            lastEndedTiming != null &&
            _isSameDate(now, lastEndedTiming.orderDate);

        return timing.copyWith(
          hasMissedOrderWindow:
              !timing.isPreparationWindowActive && missedToday,
        );
      }
    }

    return _BranchOrderTiming.fromOrderDate(
      fallbackOrderDate,
      now: now,
      submitStartHour: submitStartHour,
      submitEndHour: submitEndHour,
      hasMissedOrderWindow:
          lastEndedTiming != null &&
          _isSameDate(now, lastEndedTiming.orderDate),
    );
  }

  _BranchOrderTiming _submittedNextOrderTiming({
    required String runDate,
    required _BranchOrderTiming fallbackTiming,
    required List<String> orderDays,
    required int submitStartHour,
    required int submitEndHour,
  }) {
    final submittedOrderDate = DateTime.tryParse(runDate);
    if (submittedOrderDate == null) {
      return _branchOrderTiming(
        now: fallbackTiming.deadlineAt.add(const Duration(seconds: 1)),
        orderDays: orderDays,
        submitStartHour: submitStartHour,
        submitEndHour: submitEndHour,
      );
    }

    final submittedTiming = _BranchOrderTiming.fromOrderDate(
      submittedOrderDate,
      now: OperationalDateHelper.nowUae,
      submitStartHour: submitStartHour,
      submitEndHour: submitEndHour,
      hasMissedOrderWindow: false,
    );

    return _branchOrderTiming(
      now: submittedTiming.deadlineAt.add(const Duration(seconds: 1)),
      orderDays: orderDays,
      submitStartHour: submitStartHour,
      submitEndHour: submitEndHour,
    );
  }

  bool _isSameDate(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  bool _hasOrderOnRunDate(String runDate, List<String> orderDays) {
    const dayNumbers = {
      'monday': 1,
      'tuesday': 2,
      'wednesday': 3,
      'thursday': 4,
      'friday': 5,
      'saturday': 6,
      'sunday': 7,
    };

    final date = DateTime.tryParse(runDate);
    if (date == null) return false;

    final normalized = orderDays
        .map((e) => e.trim().toLowerCase())
        .where(dayNumbers.containsKey)
        .map((e) => dayNumbers[e]!)
        .toSet();

    return normalized.contains(date.weekday);
  }

  String _dateKey(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _BranchOrderTiming {
  final DateTime orderDate;
  final DateTime preparationAt;
  final DateTime deadlineAt;
  final bool isPreparationWindowActive;
  final bool hasMissedOrderWindow;

  const _BranchOrderTiming({
    required this.orderDate,
    required this.preparationAt,
    required this.deadlineAt,
    required this.isPreparationWindowActive,
    required this.hasMissedOrderWindow,
  });

  factory _BranchOrderTiming.fromOrderDate(
    DateTime orderDate, {
    required DateTime now,
    required int submitStartHour,
    required int submitEndHour,
    required bool hasMissedOrderWindow,
  }) {
    final cleanOrderDate = DateTime(
      orderDate.year,
      orderDate.month,
      orderDate.day,
    );
    final isFullDayWindow = submitStartHour == 0 && submitEndHour == 24;
    final preparationDay = isFullDayWindow
        ? cleanOrderDate
        : cleanOrderDate.subtract(const Duration(days: 1));
    final preparationAt = DateTime(
      preparationDay.year,
      preparationDay.month,
      preparationDay.day,
      submitStartHour,
    );

    final deadlineDay = isFullDayWindow
        ? cleanOrderDate
        : submitStartHour > submitEndHour
        ? cleanOrderDate
        : preparationDay;
    final deadlineAt = _timeOnDay(deadlineDay, submitEndHour);

    return _BranchOrderTiming(
      orderDate: cleanOrderDate,
      preparationAt: preparationAt,
      deadlineAt: deadlineAt,
      isPreparationWindowActive:
          !now.isBefore(preparationAt) && now.isBefore(deadlineAt),
      hasMissedOrderWindow: hasMissedOrderWindow,
    );
  }

  _BranchOrderTiming copyWith({bool? hasMissedOrderWindow}) {
    return _BranchOrderTiming(
      orderDate: orderDate,
      preparationAt: preparationAt,
      deadlineAt: deadlineAt,
      isPreparationWindowActive: isPreparationWindowActive,
      hasMissedOrderWindow: hasMissedOrderWindow ?? this.hasMissedOrderWindow,
    );
  }

  static DateTime _timeOnDay(DateTime day, int hour) {
    if (hour >= 24) {
      return DateTime(day.year, day.month, day.day + 1);
    }

    return DateTime(day.year, day.month, day.day, hour.clamp(0, 23));
  }
}
