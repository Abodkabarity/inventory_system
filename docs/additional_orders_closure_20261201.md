# Additional orders Store closure — 1 December 2026

## Reopened on 4 December 2026

The user requested restoring the usual message after the holiday ended.
Restored all 64 branch limits from the verified original backup: 62 branches
at 15, one at 10 and one at 20. All 64 match their saved values; no zero limits
remain. The restoration changed only branch limits that were still zero.

Removed the temporary Store Closed dialog and all holiday dates from the app.
The original Additional Order Limit Reached dialog is restored. Kept the
server/client zero-limit safeguards, using `Maximum additional requests allowed: 0`
instead of holiday copy. Existing requests, drafts and toolbar colors are unchanged.
Installed `20261204081824_additional_orders_restore_limit_notice`.

Live rollback verification permits a request at the restored positive limit,
rejects zero with the usual message and retains no test requests. The private
guard is still execute-revoked with an empty search path; advisors report no
finding for it. Publication is isolated in `reopen-additional-20261204`.
All three HTTP tests and scoped Dart analysis passed.

The sections below record the original closure and its verification.

The user requested `additional_order_limit = 0` for every branch and an English
notice for the Wednesday/Thursday Store closure, reopening Friday, 4 December 2026.

## Applied to production

- Inventory System project: `rzvxjkbraufqbfhvftcy`.
- All 64 existing branches now have an additional-order limit of zero.
- Original limits were saved before updating:
  `local_development/additional_orders/20261201_limits_before_closure.json`.
  This local recovery file must stay out of publication artifacts.
  It contains 62 limits of 15, one of 10 and one of 20.
  SHA-256: `B5EE43D49F6799840B244B1567F650F1D885E379B9A4A9DCE7427A3F1A920440`.
- A private, execute-revoked trigger function blocks new Additional inserts when
  the authoritative branch limit is zero. Both existing RPC signatures and
  clients with previously saved drafts are covered. Existing requests remain
  available for Inventory/Store processing; drafts are not deleted.
- Installed migrations: `20261201160641_additional_orders_zero_limit_closure`
  and copy-only follow-up `20261201161130_additional_orders_closure_notice_copy`.
- No automatic reopening has been scheduled. The date in the notice is copy,
  not a timer. Reopening requires restoring the branch limits, using the saved
  values after checking for newer intentional setting changes.

## Application change

The zero-limit dialog now uses title **Store Closed** and this notice:

> The Store is closed on Wednesday and Thursday.
> Additional orders will reopen on Friday, 4 December 2026.

The dialog is limited to 460 px, with a bold purple Store Closed heading,
Wednesday/Thursday shown without dates and the Friday reopening date in a
separate green panel with larger bold type.

Zero also blocks opening an existing draft. Sending rechecks the current branch
setting before any RPC or draft deletion and presents the same readable notice.
Positive limits retain the existing limit-reached dialog and submission flow.
The user requested publication of these changes on 1 December 2026. Publication
is prepared from the clean `additional-closure-publish-20261201` worktree, based
on current master, with only this closure and the requested toolbar colors.

Add Mismatch and Add Max use white text/icons. Send Additional uses a black
icon, including when disabled. No unrelated Branch screen changes are included.

## Verification

- Three mocked HTTP tests pass: numeric zero and string zero block draft sends
  without writes; a positive limit sends normally.
- Two dialog tests pass at desktop/mobile widths (1,000/390 px), covering the
  visible days, Friday-only date, layout and dismissal. Both rendered previews
  were visually inspected.
- Focused Dart analysis for the configuration, remote datasource and test passes.
  The existing action file reports its existing lints outside the new dialog.
- Clean publication worktree: all five tests and scoped analysis passed; the
  JavaScript web Release build succeeded. The existing Wasm dry-run warnings
  are unrelated to this JavaScript deployment.
- Live rollback test rejects both RPC signatures at zero with `PT403` and the
  exact English notice. A temporarily positive limit permits a request.
  The transaction was rolled back: no probe requests remain and all 64 limits
  remain zero.
- The guard is not executable by authenticated clients and has an empty search
  path. Security advisor results contain no finding for the new guard.
