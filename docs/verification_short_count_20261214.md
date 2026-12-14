# Verification lower-count confirmation

When saving a scan on mobile or Store Verification Scanning, a total below the
original branch order opens a white warning with the product name, original order
quantity and proposed counted total. For an order of 4 BOX and an entered total
of 3 BOX, the warning shows 4 and 3, independent of the preparer's result.

**Confirm** persists the lower total. **Review again**, or dismissing with Back,
does not save; product, barcode and entered quantity remain for correction, with
quantity focus restored. The blue Confirm button has white text. The content can
scroll on narrow screens with large text. Repeated rapid answers cannot pop an
underlying quantity form.

Repeated scans compare the cumulative total: existing 1 plus entered 2 warns
about total 3 of 4; existing 1 plus entered 3 saves total 4 directly. Editing a
saved total uses its replacement value. Overcounts still show the existing generic
error without the correct quantity, preserving prior input and counts. This is the
only new original-quantity disclosure; the normal scanning UI and all preparation
quantities remain blind.

Both clients supply a confirmation callback to the shared record operation. The
existing save mutex remains held while reviewing. Before saving after Confirm,
the controller rechecks cycle, disposal, claim ownership, fencing, current total
and the original limit. Review cancellation returns false; mobile only closes its
quantity form and announces success after a true durable save. Existing offline
storage and synchronization receipts are unchanged.

Validation uses already-downloaded count limits, so it adds no scan/save RPC or
polling. Existing legacy-limit one-time recovery remains unchanged. No backend
function, migration, account, order, stock, reservation or real scan was changed.
Final comparison, Store approval for differences and export gates remain intact.

Validation on 14 December 2026:

- All 129 mobile tests passed.
- All 61 Store/profile tests passed. After making warning content scrollable,
  both focused web tests passed, including a new 320x568 screen at 1.4 text scale.
- Shared/controller tests cover cumulative counts, replacement, zero, rejection,
  concurrent writes and handoff while confirmation is open. UI tests cover retained
  input/focus, equal totals, successful lower totals, colors and narrow layout.
- Existing 4,000-product fixture and offline tests retain no per-scan RPC work.
- Scoped root/shared and mobile static analysis passed.

Logs: `outputs/verification_short_count_20261214/`. These are synthetic automated
checks; no physical handset/camera test was performed. Source changes only: no
APK/Release build, Git push or web publication in this task.
