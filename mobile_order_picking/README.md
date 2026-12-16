# Mobile Order Picking

Store/Inventory app with separate preparation and blind Verification Scanning.

- Preparation opens the current work cycle. Choose a branch, employee ID and
  Medicine/General section. Download its authoritative batch reservation online,
  then scan/record locally offline. First Qty is blank; rescanning shows the prior
  total for editing. Zero records Not found. A successful durable save closes the
  form and shows green feedback for five seconds. Upload synchronizes changes
  through frozen receipts.
- If the preparation camera cannot read a barcode, Barcode Unreadable opens
  manual entry of the full registered barcode. A match opens the usual quantity
  form; Barcode not readable records the issue for Store review without entering
  a quantity.
- The original device owns its downloaded budget. Another device, even on the
  same account, needs guarded Store handoff. Empty intentional exits can release
  ownership; actual saved work stays Reserved for device. Stock remains protected
  for the branch within its cycle.
- Uploaded changes enable Upload updates. Reopening a fully uploaded section
  requires internet once and proves its original claim/revision. Settled Transfers
  and final verification prevent conflicting edits. Changed preparation invalidates
  old export approval; quantities and unused batches stay protected for the branch.
- Verification requires an independent employee ID before branches. It starts after
  batch reservations are ready, alongside preparation. Source Qty stays hidden.
  Each camera match closes the camera; enter a blank count and press Scan product
  for the next scan. Rescanning a counted product opens Already scanned with your
  previous count and a total to update; Update replaces the old total. Web saved
  rows offer Edit instead of Delete. Scanning is done unlocks only after the preparer confirms and
  uploads the full section. Store reviews differences before export can unlock.
- Work cycles are 9 PM to 9 PM UAE, keyed by their closing date. The mobile app
  exposes only current-cycle work. History survives cycle changes; a verified
  later-cycle ledger ends old reservation consumption. Mobile Transfer Excel
  controls are removed. Store Dashboard owns guarded Medicine/General/Both export
  using the exact ERP template.

Run `flutter pub get`, then `flutter run` in this directory. The relative local
dependency `../packages/picking_verification` must be present. For Android scanner
Release verification, keep `android/app/proguard-rules.pro` and run
`python test/verify_release_scanner.py build/app/outputs/flutter-apk/app-release.apk`.
Future APK builds require the user's explicit request. This requested update is
1.0.13+14. Do not change signing keys when building a routine update.

Backend migration history and architecture are in the root `supabase/migrations/`
and `docs/mobile_*.md`. Database integration tests use disposable schemas through
existing SUPABASE_DB_* environment variables; never run them against real branch
fixtures. Do not blindly replay already installed migrations.
