/// Optional capability for repositories; existing preparation fakes stay intact.
abstract interface class VerificationAccountAccess {
  bool get verificationOnly;
  Future<void> loadCachedAccountAccess();
}
