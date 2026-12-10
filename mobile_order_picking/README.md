# Mobile Order Picking

Store/Inventory app with separate preparation and blind Verification Scanning.

- Preparation: choose the work cycle, branch, preparer and Medicine/General section.
  Download its authoritative batch reservation online, then scan/record locally
  offline. First Qty is blank; rescanning shows the prior total for editing. Zero
  records Not found. A successful durable save closes the form and shows green
  feedback for five seconds. Upload synchronizes changes through frozen receipts.
- The original device owns its downloaded budget. Another device, even on the
  same account, needs guarded Store handoff. Empty intentional exits can release
  device ownership; actual work stays Reserved offline. Batch stock is retained.
- Uploaded changes enable Upload updates. Reopening a fully uploaded section
  requires internet once and proves its original claim/revision. Settled Transfers
  and an active verifier prevent edits. Changed preparation invalidates old export
  approval; quantities and unused batches remain protected for the branch.
- Verification requires an independent name before branches. It currently starts
  after authoritative section upload. Source Qty is hidden. Each camera match
  closes the camera; enter a blank count and press Scan product for the next scan.
  Scanning is done submits the frozen blind count. Store reviews differences.
- Work cycles are 9 PM to 9 PM UAE, keyed by their closing date. History survives
  cycle changes. Mobile Transfer Excel controls are removed; Store Dashboard owns
  guarded Medicine/General/Both export using the exact ERP template.

Run `flutter pub get`, then `flutter run` in this directory. The relative local
dependency `../packages/picking_verification` must be present. For Android scanner
Release verification, keep `android/app/proguard-rules.pro` and run
`python test/verify_release_scanner.py build/app/outputs/flutter-apk/app-release.apk`.
Future APK builds require the user's explicit request. Last delivered version is
1.0.6+7. Do not change signing keys when building a routine update.

Backend migration history and architecture are in the root `supabase/migrations/`
and `docs/mobile_*.md`. Database integration tests use disposable schemas through
existing SUPABASE_DB_* environment variables; never run them against real branch
fixtures. Do not blindly replay already installed migrations.
