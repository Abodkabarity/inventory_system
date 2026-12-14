/// Device-local evidence is deliberately separate from a new server claim.
class PreparationArchived implements Exception {
  static const message =
      'Previous session saved for review. You can open a section to start a new session.';
  const PreparationArchived();
  @override
  String toString() => message;
}

abstract interface class PreparationRecovery {
  String? takeRecoveryNotice();
  Future<List<Map<String, dynamic>>> reviewArchives();
}
