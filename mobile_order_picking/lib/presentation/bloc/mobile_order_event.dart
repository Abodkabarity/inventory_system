part of 'mobile_order_bloc.dart';

class WorkCycleChanged extends MobileOrderEvent {}

class PreparationSessionArchived extends MobileOrderEvent {
  final String claimId;
  const PreparationSessionArchived(this.claimId);
}

abstract class MobileOrderEvent extends Equatable {
  const MobileOrderEvent();

  @override
  List<Object?> get props => [];
}

class AppStarted extends MobileOrderEvent {}

class LoginSubmitted extends MobileOrderEvent {
  final String email;
  final String password;

  const LoginSubmitted({required this.email, required this.password});

  @override
  List<Object?> get props => [email, password];
}

class LogoutRequested extends MobileOrderEvent {}

class BranchesRequested extends MobileOrderEvent {
  final DateTime? date;
  const BranchesRequested({this.date});
  @override
  List<Object?> get props => [date];
}

class BranchSelected extends MobileOrderEvent {
  final String branch;

  const BranchSelected(this.branch);

  @override
  List<Object?> get props => [branch];
}

class PickerNameChanged extends MobileOrderEvent {
  final String name;

  const PickerNameChanged(this.name);

  @override
  List<Object?> get props => [name];
}

class OrderRequested extends MobileOrderEvent {}

class CategorySelected extends MobileOrderEvent {
  final PickCategory category;

  const CategorySelected(this.category);

  @override
  List<Object?> get props => [category];
}

class BackToCategorySelection extends MobileOrderEvent {}

class BatchPicksRequested extends MobileOrderEvent {}

class BatchWorkspaceChanged extends MobileOrderEvent {
  final MobileOrderState workspace;
  final BatchWorkspace response;
  const BatchWorkspaceChanged(this.workspace, this.response);
  @override
  List<Object?> get props => [
    workspace.selectedBranch,
    workspace.date,
    workspace.pickerName,
    workspace.selectedCategory,
    response,
  ];
}

class CategorySubmitted extends MobileOrderEvent {}

class MessageCleared extends MobileOrderEvent {}

class LiveDirectoryUpdate extends MobileOrderEvent {
  final PickingLiveUpdate update;
  const LiveDirectoryUpdate(this.update);
  @override
  List<Object?> get props => [update];
}

class DirectoryRefreshRequested extends MobileOrderEvent {}

class CategoryHeartbeat extends MobileOrderEvent {}

class WorkspaceSuspended extends MobileOrderEvent {}

class WorkspaceResumed extends MobileOrderEvent {}
