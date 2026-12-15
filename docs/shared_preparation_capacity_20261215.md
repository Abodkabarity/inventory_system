# Nonexclusive preparation plans â€” 2026-12-15

The user explicitly permits preparing from a positive report batch even when its
quantity is already reserved on another offline device. The other preparer records
Not found if the product is no longer physically present. This supersedes the old
exclusive capacity rule for this workflow; it does not revoke the other device.

At section download/reopen, a private claim-scoped plan fills missing preparation
capacity up to the original order. Existing assigned batches remain first. Missing
capacity references a real positive latest verified APG/68/STORE batch, in FEFO
order. Positive expiry buckets must also have a positive signed whole-batch total;
expired and entirely nonpositive batches are excluded. Blank batch identifiers
remain compatible with the existing no-batch product rule. A positive report amount
may be smaller than the planned quantity, as requested. This is permission to record
what is physically found, not a claim that the report guarantees that amount.

Plans are stored separately in private `shared_preparation_capacity`; no physical
line quantity, other branch allocation, revision, claim or frozen upload changes
when a plan is downloaded. Reserved line views include the combined planned amount
and batches, so existing clients can display it. Actual saved preparation is still
entered by the preparer, not automatically filled. Server sync materializes only
the extra amount actually recorded, under existing SKU/category locks, then uses
the original barcode, quantity/outcome, retention, upload and review paths. Exact
request replay cannot apply it twice. Unused proposals consume no physical stock.

The client accepts monotonic budget additions for an unchanged saved outcome as
well as untouched reserved rows, preserving dirty quantities and base revisions.
The dialog shows the downloaded batches with an initially empty quantity and does
not direct users to choose Not found merely because exclusive allocation is zero.

Final export ignores other branches' unhandled reserved allocations, including
offline plans, without modifying those branches. Confirmed/submitted quantities,
retained differences and final export holds remain commitments. The existing latest
verified ledger, deficit-only replacement, approvals, transaction locks, source
provenance, idempotency and whole-file shortage rollback remain in force. Real
insufficient stock can still block an export; overlapping plans never authorize a
fabricated batch or duplicate stock consumption in final files.

No per-scan RPC, new polling, cron, Submit/import work or public endpoint is added.
The table has RLS with no client grants. Three new helpers are private and revoked.
Installed migration `20261215070409`, SHA256
`195a2fb39644af3234662db5a5dd06c6579aa063045aed5533abe6d6653d1e08`.
Activation changed five existing function bodies and created an empty private
table. It preserved 454 other function definitions, all 264 existing policies,
existing owners/grants/security modes and 23 business-table fingerprints. Exact
post-commit migration/function readback passed. No real preparation, stock, scan
or export rows were written by activation. Do not reapply the installed migration.

Evidence: `outputs/shared_preparation_capacity_20261215/`. Disposable SQL tests
cover two offline devices, zero exclusive stock, positive/partial/zero/expired
report batches, repeated downloads, wrong barcode rollback, original-order ceilings,
exact upload replay, positive unreadable Qty, actual-stock export shortage rollback,
fresh report batch replacement, original-device Not found upload and zero-issue
reopen. Client tests cover offline restart, dirty revision retention, shared batch
display and monotonic budget refresh. A read-only production candidate query for
Jimi Medicine used 84.916 ms execution (165 positive products), excluding network,
claim/download writes and rendering; this is not an end-to-end SLA.

No real branch test preparation, verification, review approval or export is
performed. User subsequently requested scoped master publication. No Release/APK, version
bump or deployment wait.

Final validation: all 137 mobile suite checks passed, plus the final three focused
shared-plan checks (including a new saved-zero refresh case); 46 Store checks
passed with one existing skip. Scoped analysis was clean. The final disposable
SQL run, including zero-issue reopen and exact replay, passed and removed its
fixture schemas. Five-product section download round trip was 348.42 ms in that
fixture, not a production latency promise. Client source is copied into the shared
workspace; existing unrelated source/index remains untouched.
