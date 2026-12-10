# Mobile picking offline preparation — 7 December 2026

Backend installed: `20261207103817_mobile_picking_offline_sessions.sql`, followed by
`20261207104831_mobile_offline_completion_fence.sql`.
Flutter/UI remains local. No Release APK, push or website publication is authorized.

9 December follow-up: the user explicitly authorized and activated background
reservation after complete verified ledger publication. Submit now only enqueues
metadata, while independent Medicine/General worker jobs prepare budgets before a
fresh offline download. Existing pinned workspaces and receipt replay are preserved.
This supersedes the earlier publication deferral below. See
[installed background workflow](mobile_picking_background_reservations.md).

Historical follow-up: `20261207190458_disable_submit_time_batch_reservation.sql`.
The user canceled Submit-time reservations and deferred moving them to ledger
publication. Only the Submit reservation trigger was removed; the original
Submit movement/completion/monitor steps and existing commitments are retained.
Verification: `mobile_order_picking/test/disable_submit_reservation_db_test.py`
passed in disposable schemas. A 405-product submission completed in 0.307 seconds
under an 8-second statement limit, created no reservations, and preserved all
pre-existing reservation rows exactly. No real branch was submitted by the test.

## Workflow

Branch Submit does not create FEFO reservations. A complete verified ledger
publication queues background jobs; a later Submit appends only a signal. Fresh
offline preparation consumes the finished section budget, without a synchronous
whole-section allocation fallback. Any existing reservation belongs to its raw branch/order/category
and remains counted by the allocator, so another branch receives only the remainder.
Blank batches stay blank. Existing reservations are not physical scans or completion.
A coherent current-cycle ledger is required; unavailable reports cannot produce
positive reservations. Zero or insufficient stock remains explicit. Existing orders
are prepared in bounded background pages before fresh download. Prior allocations are never replaced
or cleared simply because a new report, date or device arrives.

The picker connects, chooses a branch and Medicine/General and downloads that
section successfully before going offline. Downloading a directory alone does not
assign every branch to that device. Other devices can work other branches/sections.
Matching scans, actual Qty, amendments within downloaded Qty, Not found and Barcode
unreadable then save locally without a per-product RPC. The initial Qty stays blank;
confirmed rescans retain the previous total. Camera confirmation and colors remain.
Zero reservation has an explicit message rather than an impossible Qty field.

One durable account/branch/date/category document contains the lease, original
server revisions, allocation budgets, local lines and pending outcomes. Each mutation
is saved before UI success; storage failure cannot be treated as completion. Restart
restores the downloaded workspace using the saved signed-in account. Android backup
is disabled so device proofs/workspaces are not cloned through app backup.

Upload needs internet. Its UUID and exact final per-item payload are persisted before
sending, and uncertain attempts freeze further editing until that same upload is
retried. One transaction checks original revisions, barcode/source authority and
reserved Qty, applies outcomes and uploads the confirmed results. A receipt replay
returns the original response instead of inserting duplicates. Partial uploads remain
partial and keep the device pin. When every current section product is uploaded,
the server closes the pin automatically. Exact receipt replay still works after
that closure, so a lost completion reply does not become an ambiguous new write. A fully uploaded
section can be reviewed again without being left pinned. Existing explicit physical-return and Transfer reconciliation rules remain;
leaving, disconnecting or a work-cycle boundary never releases physical commitments.
Excel continues to export only guarded uploaded positive results in the exact ERP
six-column template. Local drafts do not enter the file.

## Device handoff

Offline-prepared sections stay pinned despite the ordinary 120-second heartbeat
expiring. The directory retains In process; monitor connection status can show lost
connection. Heartbeats remain one small private renewal per minute, not SKU polling.
Opening a section alone and prefetching its allocation do not count as physical work.

Preparation monitor offers Offline · Disconnect for a pinned section whose heartbeat
expired. The responsible Store/Inventory user must confirm a physical stock handoff
and enter a note. The action checks a monotonic generation under the category lock,
fences the old claim, records the action and makes the section available. It preserves
all batch allocations and previously uploaded/prepared server results. A live device
or stale generation cannot be disconnected by this action.

The next claimant inherits the same server allocations. Unsynced scans/Qty exist only
on the old device and cannot automatically appear on the new device. The handoff must
review those physical pieces. The old device's subsequent synchronization is rejected;
its local work is retained for review rather than overwriting the successor's work.
No system can notify a completely disconnected device immediately; fencing is enforced
by the server when it reconnects. A definitive access/claim failure blocks that local
workspace. The monitor does not claim instant physical-connectivity detection.

## Security and scope

All new public RPCs require active Store/Inventory, empty search paths and revoked
anonymous execution. Claims require original account/client/claim proof. Private
trigger/helper functions remain inaccessible to clients. A guard prevents other
picking/correction writes to pinned lines; administrative handoff happens first.
The Submit signal trigger retains the existing authoritative movement synchronizer
and source calculations. Background pages use existing category and global SKU
locks with stable SKU ordering. Source calculation jobs and frozen studies are not
modified. No historical production business data was written for tests or backfilled.

## Verification

- Five-item local offline simulation: save, full/partial Qty, blank/leading-zero
  batches, restart and immutable pending-sync replay. Wrong barcode, excessive Qty
  and unreturned reductions are rejected.
- Disposable real PostgreSQL tests: five Submit-time reservations, second branch
  receives only the remaining stock, no false scan progress, pinned ownership after
  heartbeat expiry, atomic five-item upload, receipt replay, administrative fencing,
  retained allocations, live-device rejection and anonymous/inactive denial.
- Mobile and Store monitor suites/static analysis; Debug builds only. Native DEX
  registrar verification is performed against the resulting Debug APK. These checks
  do not claim a physical handset camera/network test.

Supabase issue checks completed for security, performance and health. Two expected
additional authenticated SECURITY DEFINER warnings correspond to the guarded RPCs;
no other issue count/category changed in the before/after comparison. Existing unrelated
[RLS findings](https://supabase.com/docs/guides/database/database-linter?lint=0013_rls_disabled_in_public)
and other pre-existing project issues remain a separate review.

Installed-server read-only verification returned 31 branches / 62 sections, zero
confirmed-allocation mismatch, no blocked sessions and no retained test schemas.
Warm monitor execution was 7.591 ms in that sample. This is not a load-test or a
network latency guarantee. All security/performance/health issue checks completed;
the only changed finding count was the two deliberately guarded authenticated RPCs.

Final validation: 56 mobile tests and 21 Store monitor tests, scoped static analysis,
Web Debug and Android Debug builds. ML Kit registrar constructors are checked in
the produced Debug APK; the bundled Android scanner dependency does not require
an extra barcode-model download. No new Release build was produced.

Debug test artifact: `outputs/mobile_order_picking/mobile_order_picking-offline-debug-20261207.apk`.
SHA-256: `5d43ffefffac5baf82c676e5eae4d012a18faf3eef025a354043cab996456c8a`.
The three native ML Kit registrars retain public no-arg constructors, and all three
barcode model files are bundled in the APK. A narrow-screen administrative dialog
regression caught and repaired premature controller disposal during route animation.
