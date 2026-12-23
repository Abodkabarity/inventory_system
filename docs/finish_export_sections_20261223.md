# Independent export-section finishing

The Preparation monitor keeps Excel export separate from confirmation that the operator uploaded a file to ERP. Finish branch opens a white responsive dialog with General, Medicine and Fridge, omitting absent export groups. Confirm selected accepts one or several ready groups; Finish All Branch accepts every unfinished existing group atomically. Confirmed rows show Finished. A partially confirmed branch shows Partially exported beside the branch name. The original preparation/scanning stages and their product counts are unchanged.

A group becomes available only after its relevant parent preparation section is fully uploaded, independently scanned and reviewed. Fridge may span both original preparation categories. All existing groups must be ready and confirmed before the original Completed & Exported marker is created, applying its existing blue-grey appearance and last-in-list sorting. Older full-branch finish records and clients retain their prior behavior.

## Backend

Installed migration 20261223073311_finish_export_sections adds two private RLS tables, indexed item-level acknowledgements, ten helpers/APIs, and modifies exactly four existing functions: scoped monitor, both scoped export planners and the stock retirement predicate. The other 491 functions are unchanged. Existing legacy monitor, preparation, scanner, import, background worker and updater APIs are unchanged. Do not reapply the installed migration.

The new Store/Inventory-only APIs are store_pick_finish_sections_state and store_pick_finish_sections. Confirmation uses the displayed order date, storage-partition pin, canonical category locks and per-group source signatures. Changed quantities/order sources are rejected; multi-selection is atomic and identical retries preserve the original finish timestamp. Confirmation emits the existing monitor event without altering its counters. It does not generate a file or directly contact ERP: it records the operator's acknowledgement of uploading it.

Only acknowledged, unchanged items stop counting against stock after a verified newer ledger arrives. A manual report must have been downloaded after that group's confirmation; importing an older file later is insufficient. Retained zero outcomes are included in the acknowledgement. Unconfirmed Medicine/General/Fridge items remain protected. Re-downloading a confirmed group's file reuses its saved batches without reserving its already-uploaded stock again. A combined export can mix confirmed and unconfirmed groups safely. Existing whole BOX, exact ERP batch text, template, review and source-integrity checks remain.

Live monitor refresh uses set-based current line summaries for branches with confirmations, preserving the underlying monitor's authoritative source/review readiness. Detailed order/catalog signatures are read on demand when opening/confirming the dialog, not per scan or by additional polling.

## Verification

- 99 Store tests passed, with one pre-existing skipped test. Eight new checks cover independent/multiple/all selection, hidden Fridge, cancel, stale date, failed save/reload, double submission, and 390px at normal/1.4 text scale. The dialog golden was visually reviewed.
- Disposable real-RPC backend tests run normal preparation, upload and independent scanning, then exercise partial General while Medicine works, atomic denial, replay, older/newer ledger times, group-specific stock retirement, unchanged repeated exports, combined confirmed/unconfirmed export, relevant versus unrelated edits, all-finished aggregation and legacy behavior. Private, anonymous, scanner and inactive access are denied. All fixture schemas are rolled back.
- Hosted rollback rehearsal and activation preserve ten protected business-table fingerprints and stock results. A 100-line legacy retirement sample is unchanged. No real branch was finished; new acknowledgement tables remain empty at independent readback.
- Web Release compilation passed (143.8 seconds); no Android APK was built. Focused Dart analysis is clean. No physical-device test is relevant to these Store web-only runtime changes.
- Measured dialog reads were about 0.62–0.66 seconds; ordinary monitor reads varied with database load. A read-only worst-case simulation of all 28 branches / 81 groups / 4,947 products used about 1.06–1.15 seconds. Existing eight-SKU stock results were unchanged and their aggregate read time remained about 1.3–1.5 seconds. These are observations, not latency guarantees.
- Supabase connector advisors required reauthentication; independent SQL checks verified exact role guards, function search paths/ACLs, private RLS/revocations and unchanged unrelated definitions.

The 11 scoped source/test/migration files were synchronized into the original IDE checkout with file-baseline guards and unchanged original Git index. No Git push, website deployment or mobile release was requested for this task. Evidence is in outputs/finish_export_sections_20261223/. Prior Fridge-export changes remain pending in the same isolated worktree.
