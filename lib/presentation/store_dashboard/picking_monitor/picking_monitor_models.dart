import 'export_section_finish.dart';
import '../../../core/utils/store_branch_identity_registry.dart';

enum PreparationStatus {
  completed,
  waitingForScan,
  scanning,
  reviewRequired,
  partiallyCompleted,
  finished,
  partial,
  working,
  paused,
  openedOnly,
  notStarted,
}

class MonitorSection {
  final SectionWorkTiming timing;
  final Map<String, dynamic> verification;
  final String category, picker, connection;
  final bool offlineEnabled;
  final int offlineGeneration;
  final int required, prepared, uploaded, missing, unreadable, short, revision;
  final bool started, workStarted;
  final List<String> preparers;
  final DateTime? leaseUntil, lastSeen, lastActivity;
  const MonitorSection({
    this.timing = const SectionWorkTiming(),
    this.verification = const {},
    required this.category,
    this.offlineEnabled = false,
    this.offlineGeneration = 0,
    this.picker = '',
    this.connection = 'not_started',
    this.required = 0,
    this.prepared = 0,
    this.uploaded = 0,
    this.missing = 0,
    this.unreadable = 0,
    this.short = 0,
    this.revision = 0,
    this.started = false,
    bool? workStarted,
    this.preparers = const [],
    this.leaseUntil,
    this.lastSeen,
    this.lastActivity,
  }) : workStarted = workStarted ?? (prepared > 0 || uploaded > 0);
  factory MonitorSection.fromJson(Map<String, dynamic> j) => MonitorSection(
    timing: SectionWorkTiming.fromJson(
      Map<String, dynamic>.from(j['timing'] as Map? ?? {}),
    ),
    verification: Map<String, dynamic>.from(j['verification'] as Map? ?? {}),
    category: j['category'] as String,
    offlineEnabled: j['offline_enabled'] == true,
    offlineGeneration: (j['offline_generation'] as num?)?.toInt() ?? 0,
    picker: j['picker'] as String? ?? '',
    connection: j['connection'] as String? ?? 'not_started',
    required: (j['required'] as num).toInt(),
    prepared: (j['prepared'] as num).toInt(),
    uploaded: (j['uploaded'] as num).toInt(),
    missing: (j['not_found'] as num).toInt(),
    unreadable: (j['unreadable'] as num).toInt(),
    short: (j['short'] as num).toInt(),
    revision: (j['revision'] as num).toInt(),
    started: j['started'] == true,
    workStarted: j['work_started'] as bool?,
    preparers: List<String>.from(j['preparers'] as List),
    leaseUntil: DateTime.tryParse('${j['lease_until']}'),
    lastSeen: DateTime.tryParse('${j['last_seen']}'),
    lastActivity: DateTime.tryParse('${j['last_activity']}'),
  );
  bool get completed => required > 0 && uploaded == required;
  bool get verificationExportAllowed =>
      completed &&
      verification['phase'] == 'completed' &&
      verification['export_allowed'] == true;
  bool get verificationNeedsReview =>
      completed &&
      !verificationExportAllowed &&
      (verification['phase'] == 'completed' ||
          verification['phase'] == 'stale');
  String get verificationLabel => verification['phase'] == 'working'
      ? 'Verification in progress'
      : !completed
      ? 'Awaiting preparation'
      : verification['phase'] == 'stale'
      ? 'Verification needs review'
      : verification['phase'] == 'completed'
      ? (verificationExportAllowed
            ? 'Verified · Export ready'
            : missing > 0
            ? '$missing Not found · Review'
            : unreadable > 0
            ? '$unreadable Barcode unreadable · Review'
            : 'Count differences · Review')
      : 'Ready for verification';
  PreparationStatus get workflowStatus {
    if (verificationExportAllowed) return PreparationStatus.completed;
    if (verificationNeedsReview) return PreparationStatus.reviewRequired;
    if (verification['phase'] == 'working') return PreparationStatus.scanning;
    if (completed) return PreparationStatus.waitingForScan;
    if (partial) return PreparationStatus.partial;
    if (working) return PreparationStatus.working;
    if (workStarted) return PreparationStatus.paused;
    if (started) return PreparationStatus.openedOnly;
    return PreparationStatus.notStarted;
  }

  bool get partial => uploaded > 0 && !completed;
  bool get working => connection == 'working' && !completed;
  bool get disconnected => connection == 'disconnected' && !completed;
  String get label => required == 0
      ? 'No items'
      : completed
      ? verificationExportAllowed
            ? 'Completed'
            : verificationNeedsReview
            ? 'Review required'
            : verification['phase'] == 'working'
            ? 'Scanning in progress'
            : 'Waiting for scanning'
      : partial
      ? 'Partial $category'
      : working
      ? 'In progress'
      : workStarted
      ? 'Paused'
      : started
      ? 'Opened only'
      : 'Not started';
  List<String> get names =>
      {if (picker.isNotEmpty) picker, ...preparers}.toList();
}

class SectionWorkTiming {
  final DateTime? preparationStartedAt, preparationCompletedAt;
  final DateTime? scanStartedAt, scanCompletedAt;
  final int syncedScanProducts;
  const SectionWorkTiming({
    this.preparationStartedAt,
    this.preparationCompletedAt,
    this.scanStartedAt,
    this.scanCompletedAt,
    this.syncedScanProducts = 0,
  });
  factory SectionWorkTiming.fromJson(Map<String, dynamic> j) =>
      SectionWorkTiming(
        preparationStartedAt: DateTime.tryParse(
          '${j['preparation_started_at']}',
        ),
        preparationCompletedAt: DateTime.tryParse(
          '${j['preparation_completed_at']}',
        ),
        scanStartedAt: DateTime.tryParse('${j['scan_started_at']}'),
        scanCompletedAt: DateTime.tryParse('${j['scan_completed_at']}'),
        syncedScanProducts: (j['synced_scan_products'] as num?)?.toInt() ?? 0,
      );
  static Duration? elapsed(DateTime? start, DateTime? end, DateTime asOf) {
    if (start == null) return null;
    final stop = end ?? asOf;
    if (stop.isBefore(start) || start.isAfter(asOf)) return null;
    return stop.difference(start);
  }

  Duration? preparationDuration(DateTime asOf) =>
      elapsed(preparationStartedAt, preparationCompletedAt, asOf);
  Duration? scanDuration(DateTime asOf) =>
      elapsed(scanStartedAt, scanCompletedAt, asOf);
}

class MonitorBranch {
  final String branch;
  final List<MonitorSection> sections;
  final DateTime? finishedAt;
  final Map<String, bool> exportScopes;
  final List<ExportSectionFinish> finishSections;
  const MonitorBranch(
    this.branch,
    this.sections, {
    this.finishedAt,
    this.exportScopes = const {},
    this.finishSections = const [],
  });
  bool get completed =>
      required > 0 && nonempty.every((s) => s.verificationExportAllowed);
  bool get finished => completed && finishedAt != null;
  factory MonitorBranch.fromJson(Map<String, dynamic> j) => MonitorBranch(
    j['branch'] as String,
    (j['sections'] as List)
        .map(
          (x) => MonitorSection.fromJson(Map<String, dynamic>.from(x as Map)),
        )
        .toList(),
    finishedAt: DateTime.tryParse('${j['finished_at']}'),
    exportScopes: Map<String, bool>.from(j['export_scopes'] as Map? ?? {}),
    finishSections: (j['finish_sections'] as List? ?? [])
        .map(
          (x) =>
              ExportSectionFinish.fromJson(Map<String, dynamic>.from(x as Map)),
        )
        .toList(),
  );
  String get displayName => StoreBranchIdentityRegistry.displayName(branch);
  Iterable<MonitorSection> get nonempty =>
      sections.where((s) => s.required > 0);
  Iterable<MonitorSection> get scanReviews =>
      sections.where((s) => s.verificationNeedsReview);
  bool get scanningCompleted =>
      required > 0 &&
      nonempty.every(
        (s) => s.completed && s.verification['phase'] == 'completed',
      );
  int get required => sections.fold(0, (v, s) => v + s.required);
  int get uploaded => sections.fold(0, (v, s) => v + s.uploaded);
  int get issues =>
      sections.fold(0, (v, s) => v + s.missing + s.unreadable + s.short);
  bool get disconnected => sections.any((s) => s.disconnected);
  PreparationStatus get status => finished
      ? PreparationStatus.finished
      : completed
      ? PreparationStatus.completed
      : nonempty.any((s) => s.verificationNeedsReview)
      ? PreparationStatus.reviewRequired
      : nonempty.any((s) => s.verificationExportAllowed)
      ? PreparationStatus.partiallyCompleted
      : nonempty.any((s) => s.verification['phase'] == 'working')
      ? PreparationStatus.scanning
      : required > 0 && nonempty.every((s) => s.completed)
      ? PreparationStatus.waitingForScan
      : uploaded > 0
      ? PreparationStatus.partial
      : sections.any((s) => s.working)
      ? PreparationStatus.working
      : sections.any((s) => s.workStarted)
      ? PreparationStatus.paused
      : sections.any((s) => s.started)
      ? PreparationStatus.openedOnly
      : PreparationStatus.notStarted;
  bool scopeFinished(String scope) =>
      finished || finishSections.any((s) => s.scope == scope && s.finished);
  bool get partiallyExported =>
      !finished && finishSections.any((s) => s.finished);

  bool canExport(String category) {
    if (exportScopes.containsKey(category)) return exportScopes[category]!;
    return category == 'Both'
        ? required > 0 && nonempty.every((s) => s.verificationExportAllowed)
        : sections.any(
            (s) => s.category == category && s.verificationExportAllowed,
          );
  }

  String get signature =>
      sections.map((s) => '${s.category}:${s.revision}').join('|');
}

class MonitorSnapshot {
  final DateTime serverTime;
  final List<MonitorBranch> branches;
  final DateTime? stockUpdatedAt;
  const MonitorSnapshot(this.serverTime, this.branches, {this.stockUpdatedAt});
}

class MonitorItem {
  Map<String, dynamic> toJson() => {
    'item_code': code,
    'description': name,
    'category': category,
    'supplier': supplier,
    'status': status,
    'prepared_by': preparedBy,
    'corrected_by': correctedBy,
    'line_id': lineId,
    'revision': revision,
    'expected_qty': expected,
    'qty': qty,
    'uploaded': uploaded,
    'not_found': missing,
    'barcode_unreadable': unreadable,
    'editable': editable,
    'source_changed': sourceChanged,
    'batches': batches,
  };
  final String code, name, category, supplier, status, preparedBy, correctedBy;
  final String? lineId;
  final int revision;
  final num expected, qty;
  final bool uploaded, missing, unreadable, editable, sourceChanged;
  final List<Map<String, dynamic>> batches;
  const MonitorItem({
    required this.code,
    required this.name,
    required this.category,
    this.supplier = '',
    this.status = 'waiting',
    this.preparedBy = '',
    this.correctedBy = '',
    this.lineId,
    this.revision = 0,
    required this.expected,
    this.qty = 0,
    this.uploaded = false,
    this.missing = false,
    this.unreadable = false,
    this.editable = false,
    this.sourceChanged = false,
    this.batches = const [],
  });
  factory MonitorItem.fromJson(Map<String, dynamic> j) => MonitorItem(
    code: j['item_code'] as String,
    name: j['description'] as String,
    category: j['category'] as String,
    supplier: j['supplier'] as String? ?? '',
    status: j['status'] as String,
    preparedBy: j['prepared_by'] as String? ?? '',
    correctedBy: j['corrected_by'] as String? ?? '',
    lineId: j['line_id'] as String?,
    revision: (j['revision'] as num?)?.toInt() ?? 0,
    expected: j['expected_qty'] as num,
    qty: j['qty'] as num,
    uploaded: j['uploaded'] == true,
    missing: j['not_found'] == true,
    unreadable: j['barcode_unreadable'] == true,
    editable: j['editable'] == true,
    sourceChanged: j['source_changed'] == true,
    batches: List<Map<String, dynamic>>.from(j['batches'] as List),
  );
  bool get needsReview => uploaded && (missing || unreadable || qty < expected);
  String get outcome => sourceChanged
      ? 'Order changed'
      : missing
      ? 'Not found'
      : unreadable
      ? 'Barcode unreadable'
      : uploaded
      ? (qty >= expected ? 'Full Qty' : 'Short Qty')
      : status == 'confirmed'
      ? 'Ready to upload'
      : status == 'reserved'
      ? 'Being prepared'
      : 'Not started';
}

class MonitorSignal {
  final bool refresh;
  final bool? connected;
  const MonitorSignal({this.refresh = false, this.connected});
}
