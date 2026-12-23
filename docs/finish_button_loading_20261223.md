# Finish branch: clearer control and immediate menu

The entry button uses a dark blue-grey active surface, white stronger type, a larger 36px target and a down chevron for the section menu. Unavailable buttons have a quiet light surface and lock icon; completed branches retain their Finished appearance. The arrow turns while the dialog is open. Four affected monitor golden images were visually checked and updated.

The menu now opens from the small finish_sections summary already returned with the Preparation monitor. It makes no additional state/product/batch request on opening and shows no blocking spinner on the normal path. This summary contains existing export groups, product counts, readiness and Finished state. Absent Fridge remains absent. A detailed reload remains available after a rejected or stale confirmation, and older monitor clients retain the previous state-read fallback.

## Server checks and compatibility

Installed migration 20261223080809_finish_dialog_snapshot_fast preserves the detailed snapshot output hashes while merging its duplicate order/catalog reads into one branch query. It adds one private revoked immutable summary-guard helper and changes only four existing helpers/RPCs: export_finish_snapshot, monitor_before_section_finishes, store_pick_monitor_export_scopes and store_pick_finish_sections. Other 501 definitions are preserved.

The existing monitor query supplies group membership and a small guard covering order-source changes, current line/partition data and readiness/review revisions. It aggregates order guards once for the selected date, with no new polling or per-scan RPC. Confirm sends this guard under the existing RPC signature. Under canonical storage/category locks the server validates the current guard, runs the original verified-export integrity checks and confirms only the selected ready groups. Changed quantities, partition membership, orders, reviews or approval hashes are rejected. Null/missing guards cannot skip the original detailed-signature check. Old detailed-signature requests remain compatible.

No branch is finished by the upgrade. The change does not write preparation, scanner, reservation, ledger or export-plan rows. Existing retirement-after-newer-ledger and replay behavior remain intact.

## Verification

- 100 Store tests passed, one pre-existing skipped test; three further repository transport tests passed. Coverage proves zero extra state reads on normal opening, correct single-RPC summary-guard serialization, old detailed requests and mixed-revision rejection. All existing readiness, partial/all Finish, repeat export, selection/cancel/error and responsive layout checks pass.
- Disposable real-RPC tests passed both old/new confirmation modes, identical detailed source signatures, stale order/review/approval/partition rejection, null guard rejection, partial/all confirmation, older/newer ledgers, exact repeated and mixed combined exports, legacy finish behavior and access denials. All test schemas were rolled back.
- Hosted rehearsal and activation preserve ten business-table fingerprints, stock results and a 100-line legacy retirement sample. The activation modified no real branch/session work. Function ACL/search-path/private-RLS checks passed.
- Detailed fallback reads improved to roughly 0.22–0.99 seconds across warm/cold paired tests; the normal menu does not wait for them. Overall monitor timing remains dependent on database load. No stock-read slowdown was observed in these checks.
- Focused analysis is clean. Web Release build passed in 93.3 seconds. No Android runtime change/APK, Git push or website deployment was requested for this follow-up.

Evidence: outputs/finish_button_loading_20261223/. The source and test files were synchronized to the original IDE checkout with baseline and index guards. Worktree: C:/Users/abdulrahim/.codex/worktrees/fridge-transfer-export.
