# Submit trigger lookup repair — 11 December 2026

The deployed atomic Submit RPC set an empty `search_path`. Three unchanged legacy
invoker functions relied on unqualified public table names. The quantity trigger
therefore raised `42P01: relation "daily_order" does not exist` when the new RPC
inserted a saved edit. Max validation and product movement had the same dependency;
fixing the quantity trigger alone would merely expose the next failure.

The original synthetic trigger used a fully qualified fixture table and hid this
production dependency. The initial rollout's successful synthetic checks were not
sufficient evidence that the unchanged legacy trigger chain would work with the
new RPC's execution context.

## Active repair

Installed `20261211173749_submit_legacy_trigger_search_path.sql`. It changes only
the fixed `search_path` of these existing invoker functions to
`pg_catalog, public, pg_temp`:

- `public.sync_order_edit_to_daily_order()`
- `public.check_max_limit()`
- `public.sync_product_movement_for_branch(date,text)`

The trusted public schema is explicitly ahead of temporary objects. Anonymous and
authenticated roles have no CREATE privilege on public. The atomic definer RPCs
keep their empty search paths, explicit table references and branch authorization.
Function bodies, owners, grants and all existing triggers remain unchanged. The
repair does not change business formulas, Max slot limits, quantities, Submit
status, movement, preparation, scanning, stock reservations or queue policies.

Activation ran in a guarded repeatable-read transaction. Exactly three function
configurations changed; 4,055 other function definitions stayed identical. All
existing trigger definitions/enabled states and the three functions' bodies and
other properties were compared unchanged. Transaction counters showed zero writes
to existing business tables. Historical row fingerprints matched for 85,363 edits,
85,788 drafts and 4,219 submissions. Only the migration history row was recorded.

No real Submit/Reset RPC was invoked, no old order was replayed or repaired, and no
test branch/order/draft was created in production business tables. The already
published UI needs no source change for this server repair. Its frozen failed
request can be retried with the original UUID and reviewed payload; if the saved
review has changed, the existing explicit stale-review rejection requires review
again rather than omitting edits.

## Verification and review

`test/order_draft_submission_db_test.py` now clones ten live function bodies into
uniquely named disposable schemas. It retains their unqualified references and
maps only explicit schema references/configuration to fixtures. Real movement,
Max limit, completion, monitor, cache invalidation and reservation-signal functions
are exercised, with empty clones of their dependency tables. All default sequences
are private to fixtures. Isolation assertions reject any remaining reference to a
production business schema. Fixture schemas are removed on completion.

All 18 SQL scenario groups passed, including:

- Reproduce each of the three independent legacy lookup failures before repair.
- Apply all saved zero/increase/Max edits; verify movement excludes zero, monitor
  receives the final order, and the existing queue receives one signal.
- Reject temporary-table shadowing; keep private RPC privileges and anon denial.
- Enforce the actual Max slot limit with complete rollback of edits, movement,
  status, monitor and queue; retain drafts for retry.
- Preserve original historical fixtures, immutable exact receipt replay, stale
  review checks, legacy omission fencing and account/branch authorization.
- Exercise existing-completion refresh, Max replacement audit, competing saves,
  two Submit requests and rollover replay.
- Review and apply 4,001 saved edits under the existing authenticated 8-second
  timeout with the actual trigger chain.

All 14 client/model tests passed. A new regression covers receiving the exact
`42P01` response, preserving the pending request, and recovering the same UUID and
payload after server repair before fetching the submitted review. No runtime
client behavior was changed. Existing widget/browser source remains unchanged.

After activation, three branches independently completed real submissions. A
read-only comparison of their immutable receipt IDs, retained finalized drafts,
`order_edits` quantities/reasons and actual `daily_order` quantities matched all
35 saved edits, including six zeros. These were normal branch actions; the agent
did not send, replay or create any production submission. Evidence is in
`active_readonly_verification.json`.

The review also inspected the daily-order cache trigger and mobile completion,
monitor and queue helper paths. Those already use fixed paths/explicit references.
Tibah continues to use its dedicated workflow and is rejected by this branch RPC.
No additional runtime defect was found in the exercised path; this is scoped
verification, not a guarantee that every unrelated workflow is defect-free.

Local evidence: `outputs/order_submit_error_20261211/` contains read-only cause and
catalog audits, the actual-trigger test log, client test log and guarded activation
receipt. The repaired migration, regression fixture/runner and client test are
published from an isolated checkout based on master `196b1c6f16830647984db4bf4de060c3c5fc6350`.
