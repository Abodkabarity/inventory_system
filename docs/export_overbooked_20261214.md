# Overbooked export release repair

The reported Bateen 02 item `16-01-01920`, batch `2746`, had actual stock 10,
receiver Qty 1 and other automatic reservations 16 + 2. The release loop read
display-clamped availability zero, releasing only one unit per donor even though
the real balance was -8. It therefore failed to free the required recipient unit.

Installed `20261214081040_export_priority_overbooked_release.sql` on 14 December.
A revoked private clone of the existing stock query removes only its zero clamp;
the reclaim helper reads that signed balance. Existing availability/display APIs
remain unchanged. Required release becomes `1 - (-8) = 9`. All donor eligibility,
claim/offline/physical protection, locks, audit, refill and full-file rollback rules
are preserved. No client change, new parameter or extra per-product SQL query.

The isolated exact-number regression first reproduced the failure, then left the
16-unit donor with 7, the 2-unit donor with 2 and exported receiver Qty 1. Repeated
export was idempotent; a later product failure rolled back the nine-unit release.
Private ACL checks passed. Export round trip was 206.5 ms for this five-product
fixture, not a production latency promise. The earlier larger export benchmark
is documented separately; no new mobile or web code was changed by this repair.

Atomic activation changed one helper and added one private query. It preserved
456 other function definitions, all 264 policies, existing grants/owners/security
modes and 23 business-table fingerprints. Exact migration/function readback passed.
No real export or manual branch reservation change was made by the agent. A
subsequent read showed Qty 1 available for the live product.

Evidence is under `outputs/export_overbooked_20261214/`. The user canceled the
requested Git push after confirming this is a server fix. These source files remain
local/uncommitted; no new Git commit/push, Release/APK or report refresh was made.
