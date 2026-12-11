# Saved order edits and atomic submission — 11 December 2026

**Production follow-up:** the initial synthetic SQL fixture missed the legacy
trigger's unqualified table lookup under the new empty RPC search path. The
resulting `42P01` Submit error is repaired by
`20261211173749_submit_legacy_trigger_search_path.sql`. See
[the repair and expanded actual-trigger verification](order_submit_trigger_repair_20261211.md).
The later 18-group SQL suite supersedes the simplified 13-group trigger evidence
below; 14 client tests now include retry after the exact production error.

The GRAND / KEPPRA investigation found a saved 1 → 0 draft that was absent from
`order_edits` when the branch submitted. Review and Submit both used
`state.finalEdits`, so a missing local entry could be absent from both the review
and the submitted payload. Reset/Clear previously removed local entries without
removing their persisted drafts. A successful Submit also left applied drafts
labelled `draft`; that label alone was not evidence of a failed submission.

## Status and user constraint

**Backend activated on 11 December 2026; coordinated web publication authorized.**
Migration `20261211134413_order_draft_atomic_submission` is installed. Activation
ran under repeatable read with fail-closed assertions: historical draft/edit/
submission fingerprints were identical, every preexisting function definition
was unchanged, and transaction write counters showed zero writes to existing
business tables. It performed no historical repair, replay or backfill.

The original GRAND record and all real orders were left unchanged. No real test
draft, order, submission, Max, picking row, allocation, transfer or report was
created. Live validation called only the read RPC as `authenticated` inside a
read-only transaction: saved and returned draft counts matched and the review
token was present. Submit/Reset write scenarios used disposable fictional data.

## Review, reset and submission

- Review now reads one complete server snapshot of the branch/date's saved
  `draft` rows, including their names, zero quantities and Apply Max selections.
  It does not take the in-memory edit map as the submission authority.
- The response has a completeness count and a review token covering draft IDs,
  quantities, reasons, timestamps, applied/source quantities and generation and
  submission metadata. Invalid, duplicate or truncated responses fail closed.
- Reset/Clear persists the deletion against the reviewed token before removing
  the card. A failed reset retains the card, displays the error, and disables
  confirmation until a successful retry or fresh review. Clear All also finds
  saved server changes absent from the local map.
- Submit sends the exact reviewed token. The new RPC validates the active branch
  identity/current work cycle, checks completed generation and source products,
  and applies **all** saved edits, optional Max updates, the original Submit
  triggers, the immutable receipt and draft finalization in one transaction.
  Any failure rolls everything back. A changed review is rejected instead of
  silently accepting, merging or omitting a different set of edits.
- Existing `sync_order_edit_to_daily_order` and Submit/movement/picking/queue
  functions are not replaced. Two added guards fence concurrent draft writes and
  reject a legacy direct Submit that omits saved changes. Scope contention fails
  explicitly rather than waiting while holding a conflicting draft tuple lock.
- Applied drafts are retained as `submitted` evidence. Reads of active drafts
  filter by `status='draft'`. There is no migration-time UPDATE or DELETE of
  historical business rows; guards leave earlier cycles alone.

## Uncertain responses and display state

Before sending, the client durably saves its UUID and exact payload under an
account/branch/cycle key. Recovery precedes another review/reset. Transport,
malformed-response and authorization failures retain the original request;
definitive validation/review conflicts clear only the rejected pending intent.
The server replays only the identical actor/payload receipt before checking cycle
expiry, without executing another submission. A new UUID cannot resubmit an
already submitted scope. Double-clicks share an in-flight guard.

After confirmed success, the UI reloads actual order rows. A failed display read
does not label the committed submission as failed; it keeps the confirmed edits
visible and requests a refresh. Late results cannot update a different branch or
date's workspace.

## Security and bounded work

The receipt table is private, has RLS enabled and has no client table privileges.
Public RPCs have explicit authenticated-only grants and enforce active
branch/account ownership. Privileged helpers have a fixed empty search path and
are not executable by client roles. All source relations are schema-qualified.
The transaction performs no external calls, new polling, cron work, synchronous
batch reservation, stock release or Transfer reconciliation.

The protocol requires `supabase/migrations/20261211134413_order_draft_atomic_submission.sql`.
The original filename was generated with the Supabase CLI, then aligned with
the version recorded by the authorized Supabase activation. The compatible
review/Submit UI is published from an isolated checkout of remote master. Existing business
policies, order limits, TMA/Max demand formulas and preparation/verification
workflows were not redesigned by this repair.

Reference checked: [Supabase database functions](https://supabase.com/docs/guides/database/functions)
for function privileges, fixed search paths and transactional exceptions.

## Verification

- **13 client/model tests**: 4,001-row review completeness, zero/Max retention,
  invalid/truncated/duplicate/scope checks, local freeze failure, restart and exact
  receipt replay after a lost response, malformed success, changed-review rejection,
  authorization uncertainty, account isolation and persisted Reset.
- **8 browser tests**: the actual review shows a saved zero missing from the local
  edit map; Reset succeeds or remains visible on failure; Clear All includes
  hidden server drafts; Submit failure, double-click prevention, display reload
  failure and successful authoritative submission.
- **10 existing regression tests**: Additional Order limits and fresh Store
  printing, including complete 4,501-row reads and stale print/read fencing.
- **13 SQL scenario groups**, all in uniquely named disposable schemas using
  fictional branches/products: atomic zero/increase/Max application, full rollback
  on Max failure, original Submit trigger ordering, unchanged historical fixtures,
  private RLS/privileges/anon denial, actor and payload checks, stale review,
  legacy omission rejection, missing/fractional product validation, concurrent
  saves, two competing Submit requests, rollover replay and bulk completeness.
  The latest **4,001-edit submission took 1.79 seconds** under the unchanged
  authenticated **8-second** timeout. This is a synthetic observation, not an
  end-to-end production latency guarantee. Fresh fixture tables were analyzed
  before benchmarking, matching the presence of production planner statistics.
- Scoped Dart analysis: no errors and no findings in the new model, remote
  adapter or test files. The existing larger source files retain baseline
  warnings/informational lint findings. Scoped `git diff --check` passed.

SQL fixtures were removed after each run; tests do not call production business
RPCs or request a live PostgREST schema reload. The installed Windows Flutter
browser runner returned 404 for CanvasKit; the test browser received the installed
SDK's unchanged CanvasKit files, without changing the SDK or application settings.

Evidence: `outputs/order_draft_submission_fix_20261211/` —
`submission_unit_tests.log`, `browser_tests.log`, `browser_runtime.log`,
`flutter_tests.log`, `sql_tests.log`, `sql_test_results.json`, `analysis.txt` and
the pre-edit source copies in `before/`. Tests live in
`test/order_draft_submission_test.dart`,
`test/order_draft_submission_web_test.dart`, and
`test/order_draft_submission_db_test.py`.

## Authorized rollout verification

The publication checkout is based on remote master `6449ffdf2483cbe7068f1e587f73a80206bdf928`.
It excludes unrelated development changes, credentials, generated artifacts,
protected Recall/Online Overview changes and deployment workflow modifications.
The existing GitHub Pages workflow performs the deployed build with its existing
Supabase secrets; the local build is a compilation check only.

The exact publication source passed 13 client/model tests, 8 browser review/Submit
tests, 3 existing Additional Order regression tests, all 13 disposable SQL scenario
groups, focused analysis (no errors) and the JavaScript web Release build. The
4,001-edit synthetic Submit took 2.42 seconds under the existing 8-second timeout.
This checkout does not contain the separate unpublished Store print work, whose
earlier development regression results are recorded above.

Security advisors added only the expected private receipts table with RLS and no
client policies, and three intentional authenticated SECURITY DEFINER RPC notices.
The table/schema/helpers have no client privileges; anonymous RPC execution is
denied, active exact-branch ownership is checked and every new function has a
fixed empty search path. No new mutable-search-path or public-table finding arose.
See [authenticated definer guidance](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable)
and [private RLS table guidance](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy).

Rollout evidence: `outputs/order_submit_rollout_20261211/` (activation SQL/result,
same-transaction integrity guards, read-only authenticated validation, security
advisor delta, isolated publication scope and test/build logs). The site is
[Inventory System](https://abodkabarity.github.io/inventory_system/).
