# Saved verification counts and repeat scanning — 2026-12-15

User requested replacing the saved-count Delete button with Edit, then approved
an Already scanned dialog on repeated scans on mobile and web, followed by a
scoped Git master push.

Web saved rows now expose a blue Edit action with an edit icon. Edit and clicking
the row open the same total quantity and barcode, focusing the quantity field.
The old delete dialog and its action are removed; the shared recovery API remains.

A repeated barcode (including another registered barcode for the same product)
opens a shared white Already scanned dialog. It shows the verifier's saved count,
product name/code and a prefilled Total quantity. Update replaces the old total;
Cancel leaves saved counts untouched. A first scan still starts with a blank count.
Neither original-order limits nor prepared quantities appear in this dialog.

Updates persist before closing. The existing record path still validates the
original ceiling, prepared reference, claim, work cycle, offline ownership and
pending receipts. A rejected count or Review again retains input for correction.
Duplicate Update/Enter while saving is guarded, and the dialog scrolls on small
screens. Repeated scans and edits use cached metadata, with no per-scan RPC.
No backend API/schema or real preparation/scan/stock/approval/export writes.

Final validation: all 155 mobile tests; all 51 Store picking tests (one existing
skip); focused mobile and Store/shared analysis; JavaScript web Release build.
Tests cover repeated camera/typed scans, Cancel, replacement rather than addition,
offline durability/restart, count ceilings, prepared mismatch, focus, duplicate
save answers, small enlarged-text dialogs, missing scans and performance guards.
Only the intentionally changed Edit text/footer golden was updated for this task;
other pending golden changes belong to the already-tested Employee ID updates.
No physical camera/device test or new APK was made for this follow-up. The earlier
1.0.12+13 APK predates these duplicate-scan and Edit changes.

Publication includes the pending related Employee ID, preparation filters,
barcode mismatch dialog, whole BOX, Store shared correction and selectable web
data source/verification changes. Installed migration files are versioned history
only; never rerun their activation just because they are now committed. Artifacts,
outputs, unrelated platform-generated files, Recall/Online features and workflows
are excluded. Existing publication hooks and the original development index remain.
No deployment wait after a successful master remote readback.
