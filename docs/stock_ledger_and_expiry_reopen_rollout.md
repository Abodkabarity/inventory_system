# STK Ledger and Near Expiry reopening — 8 December 2026

The user approved publication of the reviewed web updates. The release is based
on `b25e759b54e04ee679e52556c7d5cd6eb000283e` (current origin/master) in the clean
`stock-ledger-expiry-reopen-20261208` worktree. It excludes APG Scanner/mobile
builds, Store preparation/offline, Recall, Online Overview follow-ups and all
other dirty workspace changes. Deployment configuration and dependencies stay
unchanged.

## STK Ledger import

Actual Qty already saved by the scanner no longer triggers an existing-ledger
warning when System Qty is empty. Import changes System Qty only. Existing System
Qty, including zero, and submitted rows stay protected by Fill empty only;
explicit Overwrite existing retains its second confirmation. The blue Edit
exception and handling of rows absent from the file remain unchanged. The dialog
explains System versus Actual in simple English; both red buttons use white text.

## Inventory reopening

Near Expiry > Branch status shows Reopen month for confirmed current-month
branches. The confirmation names the branch/month and requires a reason. All
source projects, unit rows and quantities remain saved. The branch refreshes,
finishes Near Check and confirms again; until then it leaves the confirmed report.

Backend migration `20261208095515_inventory_near_expiry_reopen_month.sql` was
already installed and live-checked before publication. It is included as schema
history; the website workflow does not apply migrations. Active Inventory-only
authority, expected revision/confirmation time, the original shared month lock,
audit records and immutable actor operation receipts fence the action. An old
receipt cannot reopen a subsequent confirmation. Original source/deletion guards
and the public RPC wrapper are unchanged, and private helpers remain inaccessible.

Inventory pending writes use a separate durable account/branch namespace.
Check last save verifies or retries only the frozen UUID/payload. Passive report
loads never recover writes. After explicit changes the report is invalidated;
uncertain requests block export. Account changes prevent cross-account recovery.

## Validation

The scoped Flutter regression passed 48 tests for Inventory loading/layout/reopening
and branch save recovery. Four real-browser STK Ledger import tests also passed
using mocked HTTP/files,
including Actual-only, System zero, submitted rows, cancellation and overwrite.
Feature analysis reports no issues. The production JavaScript build passed on the
clean release tree. The browser tests use an isolated Flutter tools copy to work around
the SDK's Windows CanvasKit path handler; the SDK and published app are unchanged.
Isolated PostgreSQL suites verify reopening, original workspace/scanner behavior,
project removal/Undo, authorization and exact receipt replay. Live guarded loads
and rejected actions confirmed backend readiness without reopening any real branch
or changing any task quantities. No APK or physical-device test is part of this
web publication.
