# Store review of missing products and unreadable barcodes

Store data entry now sees **Not found by preparer** and **Barcode unreadable by
preparer** explicitly in scan review. Missing products appear first with a red
surface and instructions to check availability. If found, Review Qty opens the
existing guarded Store correction dialog. Unreadable barcodes follow, then numeric
differences and matching items. The default filter includes all these issues,
including a prepared zero and independently counted zero. Summary counts, review
instructions and the approval acknowledgement name both preparation outcomes.
Normal scanner screens do not receive these preparation results.

The original behavior only compared quantities, so a missing product with no scan
could be automatically matched as zero/zero. Migration
`20261214061203_verification_preparation_issues_review.sql` fixes this at finish
and in export/monitor/review reads. Preexisting automatic matches with flagged
snapshots are presented as pending without changing their stored history. An
explicit Store approval with the existing note, revision, snapshot hash and request
receipt unlocks export. A later preparation correction invalidates that approval.
Zero rows remain excluded from the unchanged Transfer Excel template.

The private implementation behind the scanner permission wrapper is patched; the
public wrapper, ownership/generation fences, same-person rejection, original count
limits, early-finish gate, scoped reads and exception cleanup stay unchanged. No
new table, polling, per-scan RPC, cron, stock allocation, reservation release or
business-row rewrite was introduced. A revoked private immutable helper checks
the two JSON flags during existing finish/review/monitor/export calls.

Activation on 14 December 2026 changed four existing functions and added that
helper. Atomic assertions confirmed 446 other function definitions, all existing
function grants/owners/configurations, all 264 policies and 19 protected business
table fingerprints unchanged. Migration history, the exact private implementation
patch and both flag checks passed independent post-commit readback. The target
project is `rzvxjkbraufqbfhvftcy`, verified against client configuration and the
existing direct connection. Its MCP SQL/advisor access was denied, so activation
used the existing direct PG connection. No target advisor success is claimed.

Validation:

- All 64 Store/profile tests passed. Final eight review checks passed after the
  final display adjustment; scoped analysis found no issues. Updated generic and
  new preparation-issue visual goldens were inspected.
- Generated-schema SQL scenarios demonstrated the pre-fix zero/zero bypass, then
  checked existing and new matches remain locked until approval; exact finish and
  approval receipts replay unchanged; positive export rows only; corrections
  invalidate approval; legitimate corrections clearing flags restore automatic
  matching; count ceilings, private helper ACL and allocations remain intact.
- Scanner permission SQL/API/RLS/Realtime and parallel completion tests passed
  with the new migration installed in their disposable fixture. No real user or
  order was changed. Both generated fixtures were cleaned up.
- A 4,000-item synthetic flag check used 0.682 ms planning and 0.016 ms execution
  on the server. This measures only flag detection, with constant-input folding,
  and excludes network and the full finish transaction. Existing 4,000-product
  client/no-per-scan-RPC and monitor navigation tests passed.

Evidence: `outputs/verification_issues_review_20261214/`. During post-commit
validation an accidental repeated readback loop was stopped after its committed
receipt was saved; the readback was then completed in a bounded standalone read.
The activation script was corrected and must not be rerun over an installed
migration. No partial business write or duplicate installation occurred.

Backend protection is active. Web presentation changes remain local source;
no Git push, web publication, APK/Release build or physical camera test was done.
