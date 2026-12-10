# Project instructions

## Picking and verification publication — authorized 2026-12-10

- User explicitly requested uploading the completed picking/scanning changes to
  Git master. This release includes mobile_order_picking 1.0.6+7 source/assets,
  shared picking_verification, Store Preparation monitor and Verification Scanning,
  their original ERP template, tests, installed migration history and feature docs.
- Preserve scan-first preparation, blank first Qty, editable rescanned totals,
  zero as Not found, green five-second save feedback, durable offline budgets and
  account/device/claim fencing. Reductions/scan issues retain the same branch's
  batches; exact frozen opening/upload/approval receipts must survive lost replies.
- Blind verification currently starts after the section is fully uploaded. The
  proposed independent/pre-upload parallel scanner was discussed only and is NOT
  implemented by this publication. Keep required quantities hidden, independent
  verifier names, exclusive verification claims, comparison/Store review and server
  export gates. Mobile Transfer Excel is removed; Store exports preserve the exact
  ERP template, positive Qty only and approved verification for every section.
- Work cycles remain server-derived 9 PM to 9 PM UAE with closing-day order keys.
  Background reservations, report publication and existing pin/Transfer guards
  are already installed. Publishing their migration files must not rerun them or
  change real orders/allocations, Submit hooks, worker schedules or report imports.
- Built from clean origin/master 410bb018f5749f872d93fd4d4b3b34d8d72372ce.
  Preserve all remote protected feature files byte-for-byte. Unrelated local work,
  Recall, Online Overview previews, workflow changes, automation scheduler, secrets,
  demos, raw reports, APKs and outputs are excluded. No force push or hook bypass.
- Validation: 85 mobile tests; 33 Store tests plus the optional isolated export
  fixture check; focused analysis and Flutter JavaScript Release build. Synthetic
  test outputs are not committed. No new APK is required by this Git-only request.


## STK Ledger and Near Expiry reopening — approved web release 2026-12-08

- User requested publishing both reviewed updates. Use the clean
  `stock-ledger-expiry-reopen-20261208` worktree; exclude unrelated local work
  and all mobile/APK changes. Existing deployment configuration stays unchanged.
- STK Ledger imports protect existing System Qty (including zero) and submitted
  items; mobile Actual Qty alone does not trigger an overwrite warning. Preserve
  Actual values, the blue Edit exception and both overwrite confirmations.
- Near Expiry **Branch status > Reopen month** is active Inventory-only and
  current UAE month only. Installed migration `20261208095515` preserves source
  projects/quantities/tombstones and original guards. Retain expected revision
  and confirmation timestamp, shared month lock, audit reason and immutable
  operation receipts. An old retry must not unlock a later confirmation.
- Persist Inventory reopen intents in their separate account/branch namespace;
  recover only the original request. Report loads never recover writes. Reopened
  results leave the confirmed report until branch reconfirmation. No real branch
  was reopened during verification. Details:
  `docs/stock_ledger_and_expiry_reopen_rollout.md`.

## Ordinary zone Overview — scoped release (2026-11-24)

- Ordinary zone managers receive Overview only, using the same design with the
  Needs Distribution card hidden. Main retains its global four-page workspace.
- Scope all stock, demand, yearly/monthly/daily sales, details, images and exports
  to current effective authorized branches plus STORE stock. Derive permissions
  server-side from active accounts, authoritative assignments and live handovers.
  Never accept a client scope or fall back to global Overview data.
- Preserve original stock/sales tables, existing RLS, global/Main functions and
  existing jobs. Only the isolated zone_overview_private cache is writable by its
  maintenance. Its backend, read-only gallery and independent job are installed.
- The user requested View month details hidden for every role. Keep its shared
  action disabled; month selection, chart values and exports remain available.
- Architecture and verification: docs/zone_scoped_overview.md.

## Bulk loading

- Use 5,000 rows as the default batch size for bulk data loading in new or
  modified features. Keep server RPC limits aligned with the client request.
- Stock Management's Overview, MRN Overview and Near Expiry must use
  `StockManagementLoadConfig.batchSize` from
  `lib/core/config/stock_management_load_config.dart` rather than separate sizes.
- Metadata-only requests, explicit small-page requests, writes and export-worker
  processing chunks are separate from bulk loading and retain suitable limits.
- Preserve completeness, duplicate and snapshot checks when changing batch sizes.

## Branch 71 names

For every new or modified feature in this repository, display branches whose
authoritative `branches.branch_group` is `71` with `71 ` before their name.
This is a persistent project requirement across conversations.

- Use `StoreBranchIdentityRegistry.displayName(rawBranchName)` from
  `lib/core/utils/store_branch_identity_registry.dart` for all branch labels:
  cards, tables, selectors, dialogs, tooltips, report titles, printouts, PDF,
  Excel, CSV, and other exported branch cells.
- For generic exported rows, use the registry's `exportValue` helper for branch
  fields. Decorate names before sending display rows to an export worker.
- Use `branches.branch_group` through the shared registry to identify the group;
  do not guess membership from a branch name or prefix every branch.
- Add the prefix once. Preserve the branch's name and leave other groups' labels
  as they are.
- Keep raw names for database writes, filters, identifiers, matching imports,
  grouping, and KPI calculations. Formatting is applied at presentation/export
  boundaries, so counts and product matching keep their original identities.
- Ensure labels refresh when registry metadata loads after the screen opens.
  Branch search should accept the displayed name, including `71`.
- When publishing a feature to master, include or verify its registry helper
  dependency. Do not strip this required formatting to make a build pass.
- Verify representative group 71 and other-group branches in affected UI and
  exports, including asynchronous worker exports when used.
