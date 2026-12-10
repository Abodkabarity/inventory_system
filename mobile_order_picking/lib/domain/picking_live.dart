import 'package:equatable/equatable.dart';
import 'entities.dart';

enum ReservationReadiness {
  unknown,
  reserving,
  ready,
  attention,
  notRequired;

  static ReservationReadiness parse(Object? value) => switch (value) {
    'reserving' => reserving,
    'ready' => ready,
    'attention' => attention,
    'not_required' => notRequired,
    _ => unknown,
  };
  bool get blocksDownload => this == reserving || this == attention;
  String get label => switch (this) {
    reserving => 'Reserving batches',
    ready => 'Ready to prepare',
    attention => 'Needs review',
    notRequired => 'No items',
    unknown => '',
  };
}

class CategoryWorkStatus extends Equatable {
  final String category, status, pickerName;
  final bool partiallyCompleted;
  final ReservationReadiness reservation;
  const CategoryWorkStatus(
    this.category,
    this.status,
    this.pickerName, {
    this.partiallyCompleted = false,
    this.reservation = ReservationReadiness.unknown,
  });
  factory CategoryWorkStatus.fromJson(Map<String, dynamic> j) =>
      CategoryWorkStatus(
        '${j['category']}',
        '${j['status']}',
        (j['picker_name'] ?? '').toString(),
        partiallyCompleted: j['is_partially_completed'] == true,
        reservation: ReservationReadiness.parse(j['reservation_state']),
      );
  bool get completed => status == 'completed';
  bool get inProcess => status == 'in_process' && !completed;
  bool get reservedOffline => status == 'reserved_offline';
  @override
  List<Object?> get props => [
    category,
    status,
    pickerName,
    partiallyCompleted,
    reservation,
  ];
}

class CategoryLease extends Equatable {
  final String id, branch, pickerName;
  final DateTime date, expiresAt;
  final PickCategory category;
  const CategoryLease({
    required this.id,
    required this.branch,
    required this.pickerName,
    required this.date,
    required this.expiresAt,
    required this.category,
  });
  factory CategoryLease.fromJson(Map<String, dynamic> j) => CategoryLease(
    id: '${j['claim_id']}',
    branch: '${j['branch']}',
    pickerName: '${j['picker_name']}',
    date: DateTime.parse('${j['date']}'),
    expiresAt: DateTime.parse('${j['lease_until']}'),
    category: j['category'] == 'General'
        ? PickCategory.general
        : PickCategory.medicine,
  );
  @override
  List<Object?> get props => [
    id,
    branch,
    pickerName,
    date,
    expiresAt,
    category,
  ];
}

class PickingLiveUpdate {
  final bool refresh;
  final bool? connected;
  final Map<String, List<String>>? viewers;
  const PickingLiveUpdate({this.refresh = false, this.connected, this.viewers});
}
