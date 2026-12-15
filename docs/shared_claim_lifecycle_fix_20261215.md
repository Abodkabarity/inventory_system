# Shared plan claim lifecycle repair â€” 2026-12-15

The new shared plan table incorrectly referenced the rotating
category_claims.claim_id with a foreign key. Normal exit, completed-section reentry
and Store handoff rotate that token, causing 23503. A token is historical fencing
evidence, not an immutable parent key. Do not use ON UPDATE CASCADE: that would
silently transfer an old device's snapshot to the next session.

Migration 20261215073021 removes only shared_preparation_capacity_claim_id_fkey
and documents the column's semantics. Keep the line FK, primary key, quantity
checks, RLS, grants, active-claim payload join and all existing ownership/cycle/
revision/replay guards. Retain every old plan unchanged; an old token must not
join to a new active claim. No functions, quantities, claims or receipts are edited.

The focused disposable test reproduced the exact old 23503 on token rotation,
then passed rotation and parent deletion while preserving the old snapshot. The
active-claim join returned no old plan after rotation. Disposable schema removed.
Activation evidence, hashes and exact readback: outputs/shared_claim_fix_20261215/.
No real branch reset, upload, sign-out, handoff or export is used for verification.
This is a server schema repair. User subsequently requested scoped master
publication with the related preparation changes; no APK/Release or deployment wait.
The permanent regression is shared_preparation_claim_lifecycle_db_test.py.
