# Prepared unreadable quantities and verification finish — 2026-12-15

Preparation Barcode unreadable now opens the quantity editor. It saves the actual
prepared amount with the existing unreadable outcome, including offline upload,
edits, lost-response recovery and retained batch capacity. First entry is blank;
an existing positive amount can be edited. It does not invent a matching barcode.
Store corrections can retain the unreadable note alongside a positive quantity.

Verification can still start before preparation uploads. Once the full section is
uploaded, finishing checks authoritative prepared products against saved count
rows. Ordinary positive prepared products without a scan block completion and
appear in a scrollable white dialog by name/code only. Positive unreadable and
Not found/zero products are excluded. A deliberately saved zero count is a checked
product and still follows the existing difference review. No prepared quantities
or preparation outcomes are added to scanner downloads. Rejected finish requests
remain editable; uncertain transport still retains its exact original receipt.

The existing lower-than-order warning now offers Review again only. Confirm was
removed as requested. Review again/back writes nothing and preserves product,
barcode, quantity and focus. The original order comparison, cumulative ceiling,
generic overcount rejection and final Done confirmation are unchanged.

Unreadable outcomes continue to require explicit Store issue review even when
counts match. Export stays locked until the existing approval gates pass; approved
positive prepared quantities are exported and zero quantities remain excluded.
There is no additional per-scan RPC, polling, cron or public API.

## Server activation

Installed `20261215054538_unreadable_prepared_qty_and_scan_finish_guard.sql`.
SHA256: `5451e5a655ca7c866d157e78f73a1a200ae1586aafcae922827eaf68b73053e7`.
Seven existing functions changed; one revoked private invoker helper was added.
Activation and exact post-commit readback verified 451 other functions, 264
policies, existing grants/owners/security modes and 23 business fingerprints
unchanged. No production order, preparation, scan, stock or export rows were
written by activation. The migration is already installed; do not reapply it.

## Validation

- Full mobile suite: 134 passed before the final additional small-screen check.
- Full Store picking suite: 46 passed, one existing skip.
- Final affected mobile dialogs: six passed, including 320x568 and 1.6x text.
- Final affected Store dialogs/editor recovery: two passed; goldens inspected.
- Scoped mobile and Store analysis: no issues.
- Disposable SQL tests passed positive unreadable allocations/upload/replay,
  rescan/edit, retained stock, missing-scan finish refusal, early finish refusal,
  unreadable/zero exemptions, explicit-zero checked counts, ceilings, private
  access, issue review and export gates. Unrelated branch fixture stayed identical.
  Fixture schemas were removed; no real branch was used for test writes.

Local evidence is under `outputs/unreadable_qty_finish_20261215/`, including
activation receipt, rollback definitions, test logs and SQL result. No physical
camera test or latency guarantee is claimed. User authorized scoped master push,
without waiting for deployment. No Release build, APK or version bump was made.
