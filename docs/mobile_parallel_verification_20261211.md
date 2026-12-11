# Parallel preparation and blind verification — 2026-12-11

## Behavior

Medicine and General become independently available for blind scanning once their
background batch reservation is ready. Preparation upload is no longer needed
to start counting. The verifier's name and device claim remain independent of
the preparer's claim; a second verifier cannot open the same section and the
same human name cannot prepare and verify it in either claim order.

The mobile preparer confirms **Finish & upload** for the final section upload.
Partial uploads remain available. **Scanning is done** remains disabled on mobile
and desktop until the authoritative complete upload has closed the preparation
pin. Both interfaces explain that counting can continue while preparation is in
progress. Existing metadata Realtime unlocks the button; no item reload or
per-scan RPC is needed. Preparation monitor displays an active verifier even
before preparation completion.

Counts persist locally and may be saved/released online before preparation is
complete, allowing another verifier to continue them. A definitive server refusal
of an early finish clears only the rejected finish intent and leaves counts
editable. Lost responses still recover their original immutable request.

## Server activation

Installed migration `20261211093841_mobile_parallel_verification.sql`, matching
the hosted migration history. No table or allocation schema changed. Three
private read helpers provide readiness, full-upload completion and a blind
catalog. Seven existing functions changed; 428 other function hashes matched.

Claim/download responses expose only product code, name, barcode aliases, own
counts and a preparation-complete boolean. Prepared/requested quantities remain
hidden. Preparation corrections no longer revoke an active independent verifier.
The final comparison is constructed from the completed protected preparation
snapshot, not the earlier claim-time preparation values. Finished or approved
results still become stale after later corrections; every export route retains
the protected completion, revision/source and Store approval gates. Medicine,
General and combined export remain independently guarded.

Existing actor/payload receipts, device fencing, reservation retention, stock
allocation workers, Submit/import behavior, cron settings and ERP template are
unchanged. Scanner claims never reserve or release batch stock. No real order
was submitted/prepared/scanned for tests.

The first activation attempt was atomically rolled back because the SQL transport
introduced CRLF into a literal matched against an LF function body. Before retry,
all original function hashes and row counts matched. Normalizing the transmitted
query to LF allowed activation. Post-activation counts remained:

| Table | Rows |
| --- | ---: |
| lines | 13,506 |
| allocations | 9,732 |
| category_claims | 17 |
| verifications | 2 |
| verification_operations | 8 |
| operations | 100 |

## Verification

- Disposable PostgreSQL schemas covered readiness before any upload, independent
  people/devices, partial save/leave/reclaim, simultaneous uploads and corrections,
  reopening while another verifier is working, early finish rejection, immutable
  receipt replay, final matching export, mismatches, Store correction/approval,
  retained zero budgets, stale approval invalidation, independent Medicine/General/
  Both gates, and competing verifier claims. Only one competing claim succeeded.
  Actual concurrent reopen-versus-finish and final-upload-versus-finish tests
  also passed: either completion serialized safely or finish received PT425;
  replay created one receipt and never bypassed export review.
- Full mobile tests: **99 passed**. Store tests: **36 passed**, recorded in
  `outputs/parallel_verification_20261211/store_tests_final.log`.
- Focused Dart analysis passed on mobile and Store/shared sources.
- Metadata test coalesced 100 events to one directory refresh, preserved counts,
  and unlocked finish without product reload. Existing 4,000-product performance
  and no-idle-polling tests passed.
- Read-only live directory: **28 branches / 56 ready sections**, zero complete
  preparation sections. A catalog read verified blind-only fields; all three
  new private helpers deny direct anonymous/authenticated execution.
- Five live directory round trips: median **191 ms**; one database execution
  measured **22 ms**. These are directory timings, not phone camera/FPS guarantees.
- Project advisor checks added no findings relative to the existing baseline.

Receipts and logs are under `outputs/parallel_verification_20261211/`, including
`activation_before.json`, `activation_check.json`, `live_read_receipt.json`,
`db_tests_final.log`, `db_tests_races_final.log`, UI test and analysis logs. This was not a physical-device
camera test. Mobile/web source is updated locally; no Release build, APK, Git
push or website publication was performed.
