import '../../domain/offline_picking.dart';
import '../../domain/preparation_recovery.dart';
import '../../domain/verification_account_access.dart';
import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../domain/picking_live.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/date_utils_uae.dart';
import '../../core/preparation_employee_id.dart';
import '../../core/store_branch_identity_registry.dart';
import '../../domain/entities.dart';
import '../../domain/batch_pick.dart';
import '../../domain/mobile_order_repository.dart';

part 'mobile_order_event.dart';
part 'mobile_order_state.dart';

class MobileOrderBloc extends Bloc<MobileOrderEvent, MobileOrderState> {
  final MobileOrderRepository repository;
  final DateTime Function() currentWorkDate;
  Timer? _cycleBoundary;
  bool _cycleChanging = false;

  bool get _expiredCycle => ymd(state.date) != ymd(currentWorkDate());
  bool get _verificationOnly =>
      repository is VerificationAccountAccess &&
      (repository as VerificationAccountAccess).verificationOnly;

  void _scheduleCycleBoundary() {
    _cycleBoundary?.cancel();
    final now = DateTime.now().toUtc();
    final uae = now.add(const Duration(hours: 4));
    var next = DateTime.utc(uae.year, uae.month, uae.day, 17);
    if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
    _cycleBoundary = Timer(next.difference(now), () {
      if (!isClosed) add(WorkCycleChanged());
      _scheduleCycleBoundary();
    });
  }

  Future<void> _onCycleChanged(
    WorkCycleChanged event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (_verificationOnly ||
        _cycleChanging ||
        !_foreground ||
        !_expiredCycle ||
        state.status == MobileOrderStatus.unauthenticated ||
        state.status == MobileOrderStatus.authenticating ||
        state.status == MobileOrderStatus.booting) {
      return;
    }
    _cycleChanging = true;
    _navigationEpoch++;
    _heartbeat?.cancel();
    // Fence dialogs and in-flight responses before waiting for any I/O.
    emit(
      MobileOrderState.initial().copyWith(
        status: MobileOrderStatus.branchSelection,
        date: currentWorkDate(),
        pickerName: state.pickerName,
        info: 'A new work cycle has started.',
      ),
    );
    try {
      await repository.releaseCategory().catchError((Object _) {});
      if (!isClosed) add(BranchesRequested(date: currentWorkDate()));
    } finally {
      _cycleChanging = false;
    }
  }

  int _workspaceUpdates = 0;
  String? _takeRecoveryNotice() => repository is PreparationRecovery
      ? (repository as PreparationRecovery).takeRecoveryNotice()
      : null;

  void _archived(Emitter<MobileOrderState> emit) {
    _navigationEpoch++;
    _heartbeat?.cancel();
    emit(
      state.copyWith(
        status: state.selectedBranch.isEmpty
            ? MobileOrderStatus.branchSelection
            : MobileOrderStatus.categorySelection,
        clearCategory: true,
        clearLease: true,
        leaseLost: false,
        batchPicks: const {},
        picked: const {},
        busyMessage: '',
        error: '',
        info: _takeRecoveryNotice() ?? PreparationArchived.message,
      ),
    );
    add(DirectoryRefreshRequested());
  }

  int _restoreRequests = 0;
  int _navigationEpoch = 0;
  bool _foreground = true;
  bool _opening = false;
  bool _renewing = false;
  bool _refreshing = false;
  bool _refreshPending = false;
  bool _closing = false;
  DateTime? _liveDate;
  StreamSubscription<PickingLiveUpdate>? _live;
  Timer? _refreshTimer, _expiryRefresh, _heartbeat;

  void _watch(DateTime date) {
    if (_liveDate == date && _live != null) return;
    _live?.cancel();
    _liveDate = date;
    _live = repository
        .watchBranches(date)
        .listen(
          (update) {
            if (!isClosed && _liveDate == date) {
              add(LiveDirectoryUpdate(update));
            }
          },
          onError: (Object _) {
            if (!isClosed) {
              add(
                const LiveDirectoryUpdate(PickingLiveUpdate(connected: false)),
              );
            }
          },
        );
  }

  Future<String?> _leaveSection() async {
    _navigationEpoch++;
    _heartbeat?.cancel();
    try {
      await repository.releaseCategory();
      return null;
    } catch (_) {
      return 'Could not confirm leaving this section. Reconnect and refresh. Your saved offline work is protected.';
    }
  }

  Future<void> _presence(String? branch) async {
    try {
      await repository.setBranchPresence(branch, state.date, state.pickerName);
    } catch (_) {
      /* Reconnect publishes current presence. */
    }
  }

  Future<void> _refreshDirectory(
    DirectoryRefreshRequested event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (_closing || _liveDate == null) return;
    if (_refreshing) {
      _refreshPending = true;
      return;
    }
    final date = state.date;
    _refreshing = true;
    try {
      final branches = await repository.fetchBranchesForDate(date);
      if (!_closing &&
          !emit.isDone &&
          state.date == date &&
          state.status != MobileOrderStatus.unauthenticated) {
        BranchOption? incoming;
        for (final branch in branches) {
          if (branch.name == state.selectedBranch) incoming = branch;
        }
        final completionChanged =
            incoming != null &&
            incoming.completionLabel.isNotEmpty &&
            incoming.completionStatus !=
                state.selectedBranchOption?.completionStatus;
        emit(
          state.copyWith(
            branches: branches,
            serverReachable: true,
            info: completionChanged
                ? '${StoreBranchIdentityRegistry.displayName(incoming.name)} · ${incoming.completionLabel}'
                : state.info,
            selectedBranch:
                state.status == MobileOrderStatus.branchSelection &&
                    !branches.any((b) => b.name == state.selectedBranch)
                ? ''
                : state.selectedBranch,
            error:
                state.error.startsWith('No submitted branches found') &&
                    branches.isNotEmpty
                ? ''
                : state.error,
          ),
        );
      }
    } catch (_) {
      if (!emit.isDone && state.date == date) {
        emit(state.copyWith(serverReachable: false));
      }
      /* Preserve the current workspace; authoritative writes remain guarded. */
    } finally {
      _refreshing = false;
      if (_refreshPending && !_closing && !isClosed) {
        _refreshPending = false;
        add(DirectoryRefreshRequested());
      }
    }
  }

  void _onLive(LiveDirectoryUpdate event, Emitter<MobileOrderState> emit) {
    emit(
      state.copyWith(
        liveConnected: event.update.connected,
        serverReachable: event.update.connected == true ? true : null,
        viewers: event.update.viewers,
      ),
    );
    if (event.update.refresh) {
      _refreshTimer?.cancel();
      _refreshTimer = Timer(const Duration(milliseconds: 300), () {
        if (!isClosed) add(DirectoryRefreshRequested());
      });
    }
    if (event.update.viewers != null) {
      // A single delayed resync handles an abandoned lease, without polling.
      _expiryRefresh ??= Timer(const Duration(seconds: 125), () {
        _expiryRefresh = null;
        if (!isClosed) add(DirectoryRefreshRequested());
      });
    }
  }

  Future<void> _onHeartbeat(
    CategoryHeartbeat event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (_expiredCycle) {
      add(WorkCycleChanged());
      return;
    }
    if (_renewing || !_foreground || state.categoryLease == null) return;
    final id = state.categoryLease!.id;
    _renewing = true;
    try {
      final lease = await repository.renewCategory();
      if (state.categoryLease?.id == id) {
        emit(state.copyWith(categoryLease: lease, serverReachable: true));
      }
    } catch (e) {
      if (e is PreparationArchived && state.categoryLease?.id == id) {
        _archived(emit);
        return;
      }
      if (repository is OfflinePicking &&
          (repository as OfflinePicking).offlineReady &&
          e is! PostgrestException) {
        return;
      }
      if (state.categoryLease?.id == id) {
        final leaving = _leaveSection();
        emit(
          state.copyWith(
            status: MobileOrderStatus.categorySelection,
            clearCategory: true,
            clearLease: true,
            leaseLost: true,
            error:
                'Preparation connection changed. Reopen the section to continue.',
            busyMessage: '',
          ),
        );
        await leaving;
      }
    } finally {
      _renewing = false;
    }
  }

  Future<void> _onSuspended(
    WorkspaceSuspended event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (!_foreground) return;
    _foreground = false;
    if (repository is OfflinePicking &&
        (repository as OfflinePicking).offlineReady) {
      return;
    }
    final hadSection =
        state.categoryLease != null ||
        state.status == MobileOrderStatus.picking;
    final pending =
        state.status == MobileOrderStatus.categorySelection &&
        state.busyMessage.isNotEmpty;
    if (state.status == MobileOrderStatus.unauthenticated ||
        state.status == MobileOrderStatus.authenticating ||
        state.status == MobileOrderStatus.booting) {
      return;
    }
    final leaving = _leaveSection();
    if (hadSection || pending) {
      emit(
        state.copyWith(
          status: MobileOrderStatus.categorySelection,
          clearCategory: true,
          clearLease: true,
          leaseLost: true,
          busyMessage: '',
          info: 'Work saved. Reopen a section to continue.',
        ),
      );
    }
    if (!hadSection && !pending && state.busyMessage.isNotEmpty) {
      emit(state.copyWith(busyMessage: ''));
    }
    await _presence(null);
    final error = await leaving;
    if (error != null && !isClosed) emit(state.copyWith(error: error));
  }

  Future<void> _onResumed(
    WorkspaceResumed event,
    Emitter<MobileOrderState> emit,
  ) async {
    _foreground = true;
    if (_expiredCycle) {
      add(WorkCycleChanged());
      return;
    }
    if (state.status == MobileOrderStatus.categorySelection) {
      await _presence(state.selectedBranch);
    }
    if (_liveDate != null) add(DirectoryRefreshRequested());
    if (_liveDate != null && state.liveConnected == false) {
      final date = _liveDate!;
      await _live?.cancel();
      _live = null;
      _liveDate = null;
      _watch(date);
    }
  }

  @override
  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    _refreshTimer?.cancel();
    _expiryRefresh?.cancel();
    _heartbeat?.cancel();
    _cycleBoundary?.cancel();
    if (state.categoryLease != null) {
      await _leaveSection();
      await _presence(null);
    }
    await _live?.cancel();
    return super.close();
  }

  MobileOrderBloc(this.repository, {DateTime Function()? currentWorkDate})
    : currentWorkDate = currentWorkDate ?? operationalDateUae,
      super(
        MobileOrderState.initial().copyWith(
          date: (currentWorkDate ?? operationalDateUae)(),
        ),
      ) {
    on<WorkCycleChanged>(_onCycleChanged);
    on<PreparationSessionArchived>((event, emit) {
      if (state.categoryLease?.id == event.claimId) _archived(emit);
    });
    on<AppStarted>(_onStarted);
    on<LiveDirectoryUpdate>(_onLive);
    on<DirectoryRefreshRequested>(_refreshDirectory);
    on<CategoryHeartbeat>(_onHeartbeat);
    on<WorkspaceSuspended>(_onSuspended);
    on<WorkspaceResumed>(_onResumed);
    on<LoginSubmitted>(_onLogin);
    on<LogoutRequested>(_onLogout);
    on<BranchesRequested>(_onBranches);
    on<BranchSelected>(_onBranchSelected);
    on<PickerNameChanged>(_onPickerNameChanged);
    on<OrderRequested>(_onOrderRequested);
    on<CategorySelected>(_onCategorySelected);
    on<BackToCategorySelection>(_onBackToCategorySelection);
    on<BatchPicksRequested>(_onBatchPicksRequested);
    on<BatchWorkspaceChanged>((event, emit) {
      if (_expiredCycle) {
        add(WorkCycleChanged());
        return;
      }
      if (state.categoryLease?.id != event.workspace.categoryLease?.id ||
          state.leaseLost ||
          state.selectedBranch != event.workspace.selectedBranch ||
          state.date != event.workspace.date ||
          state.pickerName != event.workspace.pickerName ||
          state.selectedCategory != event.workspace.selectedCategory) {
        return;
      }
      final line = event.response.line;
      if (line == null) return;
      if ((state.batchPicks[line.itemCode]?.revision ?? -1) > line.revision) {
        return;
      }
      _workspaceUpdates++;
      final lines = {...state.batchPicks, line.itemCode: line};
      emit(
        state.copyWith(
          batchPicks: lines,
          picked: _confirmed(lines),
          submittedCategories: line.uploaded
              ? state.submittedCategories
              : state.submittedCategories
                    .where((c) => c != state.selectedCategory)
                    .toSet(),
          error: '',
          info: '',
        ),
      );
    });
    on<CategorySubmitted>(_onCategorySubmitted);
    on<MessageCleared>(_onMessageCleared);
  }

  Future<void> _onStarted(
    AppStarted event,
    Emitter<MobileOrderState> emit,
  ) async {
    _scheduleCycleBoundary();
    if (repository.currentSession == null) {
      emit(state.copyWith(status: MobileOrderStatus.unauthenticated));
      return;
    }

    try {
      if (repository is VerificationAccountAccess) {
        await (repository as VerificationAccountAccess)
            .loadCachedAccountAccess();
        if (_verificationOnly) {
          emit(
            MobileOrderState.initial().copyWith(
              status: MobileOrderStatus.verificationOnly,
            ),
          );
          return;
        }
      }
      if (repository is OfflinePicking) {
        final saved = await (repository as OfflinePicking).resumeOffline();
        if (saved != null &&
            ymd(DateTime.parse((saved['lease'] as Map)['date'] as String)) ==
                ymd(currentWorkDate())) {
          final lease = CategoryLease.fromJson(
            Map<String, dynamic>.from(saved['lease'] as Map),
          );
          final items = List<Map<String, dynamic>>.from(
            saved['items'] as List,
          ).map(MobileOrderItem.fromJson).toList();
          final lines = {
            for (final j in saved['lines'] as List)
              j['item_code'] as String: BatchPick.fromJson(
                Map<String, dynamic>.from(j as Map),
              ),
          };
          emit(
            state.copyWith(
              status: MobileOrderStatus.picking,
              selectedBranch: lease.branch,
              date: lease.date,
              selectedCategory: lease.category,
              pickerName: lease.pickerName,
              categoryLease: lease,
              items: items,
              batchPicks: lines,
              picked: _confirmed(lines),
              leaseLost: saved['blocked'] == true,
              error: saved['blocked'] == true
                  ? 'This device was disconnected. Unsynced work is retained here for physical review.'
                  : '',
              info: 'Downloaded workspace. Upload requires internet.',
            ),
          );
          _heartbeat = Timer.periodic(const Duration(seconds: 60), (_) {
            if (!isClosed) add(CategoryHeartbeat());
          });
          _watch(lease.date);
          return;
        }
      }
    } catch (_) {
      emit(
        state.copyWith(
          status: MobileOrderStatus.unauthenticated,
          error:
              'Could not read saved offline work. Keep this device data and contact Store before continuing.',
        ),
      );
      return;
    }
    try {
      await repository.ensureAllowedUser();
      if (_verificationOnly) {
        emit(
          MobileOrderState.initial().copyWith(
            status: MobileOrderStatus.verificationOnly,
          ),
        );
      } else {
        add(BranchesRequested(date: currentWorkDate()));
      }
    } catch (e) {
      await repository.signOut();
      emit(
        state.copyWith(
          status: MobileOrderStatus.unauthenticated,
          error: _cleanError(e),
        ),
      );
    }
  }

  Future<void> _onLogin(
    LoginSubmitted event,
    Emitter<MobileOrderState> emit,
  ) async {
    emit(
      state.copyWith(
        status: MobileOrderStatus.authenticating,
        busyMessage: '',
        error: '',
        info: '',
      ),
    );

    try {
      await repository.signIn(email: event.email, password: event.password);
      _scheduleCycleBoundary();
      if (_verificationOnly) {
        emit(
          MobileOrderState.initial().copyWith(
            status: MobileOrderStatus.verificationOnly,
          ),
        );
      } else {
        add(BranchesRequested(date: currentWorkDate()));
      }
    } catch (e) {
      emit(
        state.copyWith(
          status: MobileOrderStatus.unauthenticated,
          busyMessage: '',
          error: _cleanError(e),
        ),
      );
    }
  }

  Future<void> _onLogout(
    LogoutRequested event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (state.busyMessage.isNotEmpty) return;
    emit(
      state.copyWith(
        busyMessage: 'Signing out...',
        clearLease: true,
        leaseLost: true,
      ),
    );
    if (!_verificationOnly) {
      await _leaveSection();
      await _presence(null);
    }
    await _live?.cancel();
    _live = null;
    _liveDate = null;
    await repository.signOut();
    emit(
      MobileOrderState.initial().copyWith(
        status: MobileOrderStatus.unauthenticated,
      ),
    );
  }

  Future<void> _onBranches(
    BranchesRequested event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (_verificationOnly || state.busyMessage.isNotEmpty) return;
    final requestDate = currentWorkDate();
    emit(
      state.copyWith(
        busyMessage: 'Leaving branch...',
        clearLease: true,
        leaseLost: true,
      ),
    );
    final leaving = _leaveSection();
    final epoch = _navigationEpoch;
    final leaveError = await leaving;
    if (epoch != _navigationEpoch ||
        ymd(requestDate) != ymd(currentWorkDate())) {
      return;
    }
    await _presence(null);
    if (epoch != _navigationEpoch ||
        ymd(requestDate) != ymd(currentWorkDate())) {
      return;
    }
    _watch(requestDate);
    emit(
      state.copyWith(
        status: MobileOrderStatus.branchSelection,
        date: requestDate,
        busyMessage: 'Loading submitted branches...',
        clearLease: true,
        leaseLost: false,
        error: '',
        info: '',
      ),
    );

    try {
      final branches = await repository.fetchBranchesForDate(requestDate);
      final pickerNames = await repository.loadPickerNames(requestDate);
      if (epoch != _navigationEpoch) return;
      emit(
        state.copyWith(
          status: MobileOrderStatus.branchSelection,
          date: requestDate,
          branches: branches,
          serverReachable: true,
          pickerNames: pickerNames,
          selectedBranch: branches.length == 1 ? branches.first.name : '',
          clearCategory: true,
          items: const [],
          picked: const {},
          batchPicks: const {},
          submittedCategories: const {},
          busyMessage: '',
          error: branches.isEmpty
              ? 'No submitted branches found for ${ymd(requestDate)}.'
              : leaveError ?? '',
          info: _takeRecoveryNotice() ?? state.info,
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          status: MobileOrderStatus.branchSelection,
          busyMessage: '',
          error: _cleanError(e),
        ),
      );
    }
  }

  void _onBranchSelected(BranchSelected event, Emitter<MobileOrderState> emit) {
    if (_verificationOnly || state.busyMessage.isNotEmpty) return;
    _navigationEpoch++;
    emit(
      state.copyWith(
        selectedBranch: event.branch,
        items: const [],
        picked: const {},
        batchPicks: const {},
        submittedCategories: const {},
        clearCategory: true,
        error: '',
        info: '',
      ),
    );
  }

  void _onPickerNameChanged(
    PickerNameChanged event,
    Emitter<MobileOrderState> emit,
  ) {
    if (state.busyMessage.isNotEmpty) return;
    if (event.name.isNotEmpty && !isPreparationEmployeeId(event.name)) return;
    emit(state.copyWith(pickerName: event.name, error: '', info: ''));
  }

  Future<void> _onOrderRequested(
    OrderRequested event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (_verificationOnly) return;
    if (_expiredCycle) {
      add(WorkCycleChanged());
      return;
    }
    if (state.busyMessage.isNotEmpty) return;
    if (!state.canContinue) {
      emit(
        state.copyWith(error: 'Choose a branch and enter your Employee ID.'),
      );
      return;
    }

    emit(
      state.copyWith(
        status: MobileOrderStatus.branchSelection,
        busyMessage: 'Loading ${state.selectedBranch} order...',
        error: '',
        info: '',
      ),
    );

    final epoch = _navigationEpoch;
    final requested = state;
    try {
      await repository.savePickerName(requested.date, requested.pickerName);
      final pickerNames = await repository.loadPickerNames(requested.date);
      if (epoch != _navigationEpoch || !_foreground || emit.isDone) return;
      final items = await repository.fetchBranchOrder(
        branch: requested.selectedBranch,
        date: requested.date,
      );
      if (epoch != _navigationEpoch || !_foreground) return;
      await _presence(state.selectedBranch);
      if (epoch != _navigationEpoch || !_foreground || emit.isDone) return;
      emit(
        state.copyWith(
          status: MobileOrderStatus.categorySelection,
          pickerNames: pickerNames,
          items: items,
          picked: const {},
          batchPicks: const {},
          submittedCategories: const {},
          clearCategory: true,
          busyMessage: '',
          error: items.isEmpty
              ? 'No prepared order items found for ${ymd(state.date)}. Refresh the branch.'
              : '',
        ),
      );
    } catch (e) {
      if (epoch != _navigationEpoch || emit.isDone) return;
      emit(
        state.copyWith(
          status: MobileOrderStatus.branchSelection,
          busyMessage: '',
          error: _cleanError(e),
        ),
      );
    }
  }

  Future<void> _onCategorySelected(
    CategorySelected event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (_verificationOnly) return;
    if (_expiredCycle) {
      add(WorkCycleChanged());
      return;
    }
    if (state.busyMessage.isNotEmpty || _opening || !_foreground) return;
    _opening = true;
    emit(
      state.copyWith(
        busyMessage: 'Loading server reservations...',
        error: '',
        info: '',
      ),
    );
    final epoch = _navigationEpoch;
    try {
      final lease = await repository.acquireCategory(
        branch: state.selectedBranch,
        date: state.date,
        category: event.category,
        pickerName: state.pickerName,
      );
      if (epoch != _navigationEpoch || !_foreground) {
        await repository.releaseCategory();
        return;
      }
      if (repository is OfflinePicking) {
        await (repository as OfflinePicking).prepareOffline(state.items);
      }
      final lines = await repository.loadBatchPicks(
        branch: state.selectedBranch,
        date: state.date,
        category: event.category,
        pickerName: state.pickerName,
      );
      if (epoch != _navigationEpoch || !_foreground) {
        await repository.releaseCategory();
        return;
      }
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 60), (_) {
        if (!isClosed) add(CategoryHeartbeat());
      });
      emit(
        state.copyWith(
          categoryLease: lease,
          leaseLost: false,
          status: MobileOrderStatus.picking,
          selectedCategory: event.category,
          batchPicks: lines,
          picked: _confirmed(lines),
          busyMessage: '',
          error: '',
          info: '',
        ),
      );
    } catch (e) {
      if (e is PreparationArchived && epoch == _navigationEpoch) {
        _archived(emit);
        return;
      }
      await repository.releaseCategory().catchError((Object _) {});
      if (epoch == _navigationEpoch) {
        emit(state.copyWith(busyMessage: '', error: _cleanError(e)));
      }
    } finally {
      _opening = false;
    }
  }

  Map<String, PickedItem> _confirmed(Map<String, BatchPick> lines) => {
    for (final line in lines.values.where((e) => e.confirmed))
      line.itemCode: PickedItem(
        itemCode: line.itemCode,
        pickedQty: line.qty,
        scannedBarcode: line.scannedBarcode,
        pickedAt: nowUae(),
      ),
  };

  Future<void> _onBatchPicksRequested(
    BatchPicksRequested event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (state.busyMessage.isNotEmpty) return;
    final requested = state;
    final epoch = _navigationEpoch;
    final requestId = ++_restoreRequests;
    final updatesAtRequest = _workspaceUpdates;
    final category = state.selectedCategory;
    if (category == null) return;
    try {
      final lines = await repository.loadBatchPicks(
        branch: state.selectedBranch,
        date: state.date,
        category: category,
        pickerName: state.pickerName,
      );
      if (emit.isDone ||
          _closing ||
          epoch != _navigationEpoch ||
          requestId != _restoreRequests ||
          state.leaseLost ||
          state.categoryLease?.id != requested.categoryLease?.id ||
          _workspaceUpdates != updatesAtRequest ||
          state.selectedBranch != requested.selectedBranch ||
          state.date != requested.date ||
          state.pickerName != requested.pickerName ||
          state.selectedCategory != category) {
        return;
      }
      emit(
        state.copyWith(
          batchPicks: lines,
          picked: _confirmed(lines),
          error: '',
          info: '',
        ),
      );
    } catch (e) {
      if (emit.isDone ||
          _closing ||
          epoch != _navigationEpoch ||
          requestId != _restoreRequests ||
          state.categoryLease?.id != requested.categoryLease?.id) {
        return;
      }
      if (e is PreparationArchived) {
        _archived(emit);
        return;
      }
      emit(state.copyWith(error: _cleanError(e)));
    }
  }

  Future<void> _onBackToCategorySelection(
    BackToCategorySelection event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (state.busyMessage.isNotEmpty) return;
    final leaving = _leaveSection();
    emit(
      state.copyWith(
        status: MobileOrderStatus.categorySelection,
        clearCategory: true,
        clearLease: true,
        leaseLost: false,
        busyMessage: 'Saving and leaving section...',
        error: '',
        info: '',
      ),
    );
    final error = await leaving;
    emit(state.copyWith(busyMessage: '', error: error ?? ''));
    add(DirectoryRefreshRequested());
  }

  Future<void> _onCategorySubmitted(
    CategorySubmitted event,
    Emitter<MobileOrderState> emit,
  ) async {
    if (_expiredCycle) {
      add(WorkCycleChanged());
      return;
    }
    final category = state.selectedCategory;
    if (category == null ||
        state.leaseLost ||
        state.visibleItems.isEmpty ||
        state.busyMessage.isNotEmpty) {
      return;
    }
    final visiblePicked = {
      for (final item in state.visibleItems)
        if (state.picked.containsKey(item.itemCode))
          item.itemCode: state.picked[item.itemCode]!,
    };
    if (visiblePicked.isEmpty) {
      emit(
        state.copyWith(
          error:
              'Complete at least one item or mark it not found before uploading.',
        ),
      );
      return;
    }

    emit(
      state.copyWith(
        status: MobileOrderStatus.picking,
        busyMessage: 'Submitting ${category.label} picking result...',
        error: '',
        info: '',
      ),
    );

    final epoch = _navigationEpoch;
    try {
      await repository.submitPickedItems(
        branch: state.selectedBranch,
        date: state.date,
        pickerName: state.pickerName,
        category: category,
        items: state.visibleItems,
        picked: visiblePicked,
      );
      if (epoch != _navigationEpoch) return;
      final lines = await repository.loadBatchPicks(
        branch: state.selectedBranch,
        date: state.date,
        category: category,
        pickerName: state.pickerName,
      );
      if (epoch != _navigationEpoch) return;
      var branches = state.branches;
      try {
        branches = await repository.fetchBranchesForDate(state.date);
      } catch (_) {
        /* Uploads are saved; Realtime/reconnect will refresh completion metadata. */
      }
      if (epoch != _navigationEpoch) return;
      BranchOption? branch;
      for (final row in branches) {
        if (row.name == state.selectedBranch) branch = row;
      }
      final allUploaded = state.visibleItems.every(
        (item) => lines[item.itemCode]?.uploaded == true,
      );
      final displayBranch = StoreBranchIdentityRegistry.displayName(
        state.selectedBranch,
      );
      final message = branch?.completionLabel.isNotEmpty == true
          ? '$displayBranch · ${branch!.completionLabel}'
          : allUploaded
          ? '$displayBranch · ${category.label} uploaded completely.'
          : 'Completed items uploaded. Continue the remaining items.';
      emit(
        state.copyWith(
          status: MobileOrderStatus.picking,
          branches: branches,
          submittedCategories: {
            ...state.submittedCategories,
            if (allUploaded) category,
          },
          batchPicks: lines,
          picked: _confirmed(lines),
          busyMessage: '',
          info: message,
        ),
      );
    } catch (e) {
      if (epoch != _navigationEpoch) return;
      if (e is PreparationArchived) {
        _archived(emit);
        return;
      }
      emit(
        state.copyWith(
          status: MobileOrderStatus.picking,
          busyMessage: '',
          error: _cleanError(e),
        ),
      );
    }
  }

  void _onMessageCleared(MessageCleared event, Emitter<MobileOrderState> emit) {
    emit(state.copyWith(error: '', info: ''));
  }

  String _cleanError(Object error) {
    final raw = error
        .toString()
        .replaceFirst(RegExp(r'^(Exception|Bad state):\s*'), '')
        .trim();
    final postgrest = RegExp(
      r'PostgrestException\(message:\s*(.*?),\s*code:',
    ).firstMatch(raw);
    return (postgrest?.group(1) ?? raw).trim();
  }
}
