# Verification compares with preparation â€” 2026-12-15

User explicitly changed the scanner comparison reference to actual uploaded
preparation, replacing the original-order warning. Order 2 / prepared 1 / counted 1
must save without warning on mobile and web. For either lower or higher totals
relative to preparation, the existing modal now offers Review again only and
never saves through a confirmation callback. Keep product, barcode, quantity and
focus. The modal displays the scanner's own total, never the correct preparation
or order quantity. The original order ceiling remains a separate hard bound.

Before full preparation upload there is no final reference. Early scanning and
offline local counts remain possible under the order ceiling; do not compare
against original demand or treat unavailable preparation as zero. After full
upload, claim/heartbeat/owned limits metadata supplies validation-only
prepared_counts and a preparation_version fingerprint. Directory events carry
only that fingerprint and readiness. Changes coalesce into one owned metadata
refresh, never a claim/catalog reload or request per scan. Existing saved counts
are preserved, including provisional counts entered before the final reference.
Final comparison/Store review still catches old/offline differences, and export
remains locked until the existing approval gates pass. No historical backfill.

Reference refresh is serialized with count saves, deletes, restart and frozen
synchronization. Ownership/cycle changes fence stale responses; PT409/42501 fences
editing. Pending operation payloads/UUIDs are not changed by a metadata refresh.
Legacy saved sessions upgrade only through their own current claim. Prepared
quantities are validation metadata, not scanner UI hints. Store Order Qty reference,
Not found/unreadable review, positive unreadable exemption, missing-scan finish
gate, independent people and retained/export stock logic remain unchanged.

Migration 20261215075802 adds two revoked private STABLE helpers and extends three
private existing function bodies. No public signatures, tables, grants, policies,
cron or polling change. Installed with SHA256
`319bda2f5b40b9d6df05d5fcec05503fcfc5b01b2e4f5c75f5221556612d88c3`.
Exact post-commit readback passed, preserving 459 other function definitions, all
264 existing policies, existing owners/grants/security modes and 24 business-table
fingerprints (including shared plans). No real preparation/stock/scan/export rows
were written by activation. Evidence is in
outputs/verification_prepared_comparison_20261215/; do not reapply the migration.

Validation passed: full mobile suite 140 checks before the final additional race
case, full Store suite 46 checks with one existing skip, then 10 affected mobile
checks including metadata refresh/delete serialization. Scoped analysis is clean.
The 4,000-product Store scenario still saves five local counts with zero per-scan
requests. Disposable SQL tests passed the exact order-2/prepared-1/scanned-1 match
and export, early null reference, version change on correction, owner fencing,
unchanged order ceiling, exact replay, old-difference review lock and private ACL.
Fixtures were removed; no real preparation/scan/approval/export test was made.

User subsequently requested scoped master publication, including the associated
shared preparation fixes. Installed clients need the updated build for the new
warning behavior. No APK/Release build or deployment wait. Backend metadata remains
compatible with old clients.
