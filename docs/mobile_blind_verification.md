# Independent blind verification — local implementation, 10 December 2026

## Delivery status

Shared session logic is in `packages/picking_verification`. UI is implemented in
`mobile_order_picking/lib/verification/`, AppShell and the existing
Store Preparation monitor. Backend migration:
`supabase/migrations/20261210063236_mobile_blind_verification.sql`.

Installed on the server on 10 December 2026 after the user explicitly requested a
real preparation demo and clarified there are no active preparers. The global
export gate is active. Existing lines/allocations and background/offline helper
definitions were verified unchanged during installation. No Release, push or web
publication was performed.

The authorized demo is HRT Center / General / 2026-12-10. Its four products were
prepared and uploaded with Qty 1 each as Demo Preparation through guarded existing
RPCs. These are user-authorized synthetic counts, not physical preparation.
Authenticated verification download and release passed. The section is available
for the user to scan. The final workbook and activation/read-back receipts are in
`outputs/scanning_demo_20261210/`. Preserve the demo until cleanup is requested.

The user requested a second demo for the two-column desktop layout. SPANISH /
General / 2026-12-10 was prepared and uploaded as Demo Preparation 2, seven products
with Qty 1 each, through existing guarded claim/download/sync RPCs after checking
that no device had started or pinned the section. General is ready and available
for verification; Medicine remains pending. The synthetic preparation is not a
physical scan. Receipts and original line snapshots are in
`outputs/scanning_demo_spanish_20261210/`. No verification was finished for this demo.

Desktop entry now requires name confirmation before displaying branches, with
account-scoped recent-name choices. Identity, cycle and metrics share one desktop
header row. Branches use two columns where space allows; fully scanned branches
move below unfinished branches without changing the server directory or polling.

## Workflow

### Mobile name first and returning work

Mobile Verification Scanning now asks Who is scanning? before showing branches.
The name is confirmed explicitly, with account-scoped recent choices and New
person. Returning saved work shows its existing verifier name first. The same
person can resume offline. A different person must synchronize and release the
old claim online, then select the section under the new name. An uncertain leave
keeps the original frozen request/verifier/counts until recovery; no new claim is
made automatically. The server still rejects the original preparer as verifier.

Existing counted work offers Continue saved counts or Start again. Restart
archives the previous blind draft before clearing the active counts; failure
preserves old counts, and fenced/uncertain claims cannot restart. This does not
change batch reservations, hidden source quantities, or server ownership rules.
Changing identity and listing recent names add no per-scan RPC or polling.

The user requested one reset of SPANISH / General / 2026-12-10 for another demo.
Its verification is available with zero counts, a new generation/revision and an
audit snapshot of the old scan. All seven preparation lines and allocations
matched before/after. Old operation receipts and other branches/sections remain.
The one-time evidence is in
`outputs/scanning_demo_spanish_20261210/scanner_reset_receipt.json`.

The old preparation leave-failure text promising availability after two minutes
was replaced with an unconfirmed-exit/reconnect message. Offline claim lifetime
and Store handoff rules did not change. Current mobile UI remains local; no
Release build, Git push or web publication was made.

Store review is reached through Store Dashboard > Preparation monitor. A red
warning counts sections needing scan review; Show scan reviews filters metadata
locally. The branch's Review scan differences button opens the affected section
directly. The comparison shows prepared Qty, scanned Qty and signed BOX difference.
Review Qty reuses the existing correction guards. Reloading after a correction
requires fresh confirmation before approval. A note and confirmation enable
Approve & unlock [section] Excel. The server approves current prepared quantities,
not an automatic copy of verifier counts; Both stays locked until both nonempty
sections satisfy the existing gates. Existing Realtime updates refresh the badges;
no polling, schema change or verifier quantity disclosure was added.

* The authenticated entry offers Order Preparation and Verification Scanning.
  Preparation retains its existing camera-first, FEFO and offline workflow.
* Verification directory uses the **server's current UAE work cycle**: 9 PM to
  9 PM, keyed by closing date. It offers no history/date picker. At the boundary,
  on reconnect and on resume, it follows the current server cycle. A downloaded
  unsynchronized workspace survives the boundary for recovery; it is never
  deleted by a clock. A historical section cannot acquire a new verification.
* A section becomes available after its own complete authoritative upload.
  Opening a branch does not claim either section. Medicine and General are
  independently locked. A verifier name matching any original preparer is denied.
* Claim online once, download an allowlisted product/barcode catalog, scan and
  count locally. New scan Qty starts blank; another scan adds to the verifier's
  own accumulated total. Tapping a counted row amends that total. There are no
  required/prepared Qty, batch quantities or mismatch hints in the blind response,
  catalog, directory or local workspace. The matching/nonmatching finish response
  is deliberately identical. Counts are saved to disk before success is shown.
* Scanning is done freezes an actor/device-scoped UUID and exact request on disk,
  then uploads the whole count once online. Missing entries count as zero. An
  uncertain response freezes edits and replays the same receipt after restart.
  No individual scan/count operation calls the server.
* Matching counts permit export. Differences block export until Store compares
  the scan with current preparation, reviews quantities and explicitly approves
  current prepared quantities with a note. Review Qty opens the existing guarded
  Store correction dialog; it never writes allocations directly. Added Qty still
  requires stock, reductions still require returned stock, and settled positive
  Transfers remain read-only. Scanned totals never automatically change picking.
* Both export needs every nonempty section to pass separately. All export routes
  share the server guard, including the original mobile export RPC. The original
  six-column/template/positive-only/blank-batch export behavior is retained.
* Any later logical preparation correction invalidates approval. Server rechecks
  the source snapshot at finish, review and export. Approval receipts cannot
  reapprove changed source. Rejected stale reviews can explicitly refresh; lost
  responses remain recoverable without generating a new operation.

## Ownership, history and privacy

Private `mobile_picking_private.verifications` holds the latest session for each
raw branch/date/section, its immutable downloaded baseline, own counted totals,
verifier/device generation, and approval evidence. Finished or replaced evidence
also remains in append-only `mobile_picking_private.verification_audit`; exact
operation receipts are in `verification_operations`. No timer removes history.

Only `public.mobile_pick_verification_status` is broadcast. It contains branch,
cycle date, section, phase, verifier and semantic revision — no counts, mismatch
state, source hash, claim token or device proof. Active Store/Inventory may SELECT;
clients and anonymous users cannot write it or access private tables/helpers.

The blind interface prevents accidental disclosure. As with the existing app,
human names are selected under an authenticated Store/Inventory account; they are
not independent employee credentials. That account's separate authorized Store
tools still see preparation data. Strong adversarial employee isolation would
require individual accounts/roles; this change does not remove existing access.

An offline verification pin does not expire or release stock. Intentional Save
online and release checkpoints counts and hands off the section. After 120 seconds
without a private heartbeat, Store can disconnect the verifier with the expected
revision and explicit physical-handoff note. The old generation is fenced.
Unuploaded work cannot be known by the next device. Rejected old work can be kept
in a local archive rather than silently lost. No disconnection changes batches.

## Performance and checks

* O(1) local normalized barcode index; disk count saves; no per-scan RPC or SKU
  polling. Catalog index is reused when only counts change.
* Date-scoped Realtime, 450 ms coalescing and queued follow-up reads. Metadata
  refresh does not reload a catalog or Store products. One private ownership
  heartbeat per minute while foregrounded; no heartbeat broadcasts. One cycle
  boundary timer and existing bounded displayed-lease expiry rechecks.
* No cron, Submit/import hooks or changes to the allocation worker. One guarded
  logical-change trigger on already uploaded picking results invalidates old
  scans. Claim/finish/review share the existing section advisory lock order.
* Five-product PostgreSQL test covers blind payload, independent humans, barcode
  validity, exclusive claims, exact receipt replay, matching and mismatching
  counts, per-section/Both export, corrections and stale approvals, offline
  device fencing, real concurrent claimants, current-cycle directory/history,
  metadata RLS and inactive/anonymous denial.
* Background regression compares installed helper definitions, original Submit
  and report triggers, and exact lines/allocations before/after installing the
  migration in fixtures. Worker completes/idles unchanged. Fixture Submit was
  0.197 seconds; this is not a production load benchmark.
* Flutter tests cover offline counting/restart, no scan RPCs, frozen synchronization,
  blank Qty after a scan, temporary camera messages, small-phone layout, matched
  export eligibility and Store approval recovery. Visual snapshots cover mobile
  modes/counts and the existing raised desktop monitor. Native physical-camera
  behavior still needs a device test when the new client is installed.

Commands (from repository root unless specified):

```text
python mobile_order_picking/test/blind_verification_db_test.py
python mobile_order_picking/test/blind_background_regression_db_test.py
flutter test --no-pub test/picking_monitor
flutter analyze --no-pub lib/presentation/store_dashboard/picking_monitor
cd mobile_order_picking
flutter test --no-pub
flutter analyze --no-pub
```

Final verification: 64 mobile Flutter tests and 24 Store monitor/recovery tests passed.
Both PostgreSQL integration suites passed. Mobile and feature analysis are clean;
tracked edit whitespace checks passed. Visuals were rendered and inspected.

The isolated regression suites never wrote real branch work. The subsequent real
HRT Center demonstration was explicitly authorized as described above.


## Desktop and one-scan mobile flow

Store Dashboard's Verification Scanning entry uses the Branch Near Expiry
count-page layout, CountUi fields, an adjacent virtualized counted-product list,
a read-only product name and fixed BOX. A full exact barcode resolves locally
after a 180 ms input debounce. Partial codes and names do not resolve. Browser
camera uses the existing Near Expiry camera implementation. Native desktop
supports keyboard/USB readers and full typed barcodes.

Mobile requires a verifier name chosen or typed independently of preparation.
A matching scan removes/stops the preview, closes the camera route and opens a
blank counted-quantity form on the workspace. Saving persists the count before
showing success. The next scan requires Scan product again. Messages last five
seconds. Name selection, camera/quantity navigation and BOX display are covered
by the feature tests. Every file read/write must explicitly preserve UTF-8.

The scanner session controller is shared by both clients through the local
picking_verification package. The original mobile import remains as a reexport.
User-requested state colors apply to disabled section buttons as well as active
ones. Completed is green, preparation pending red and working/reserved orange.
