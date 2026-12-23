# Immediate scanner quantity warning against uploaded preparation

The scanner now checks a product against its uploaded preparation quantity as soon as Save/Update is pressed, including while other products in that section are still being prepared. A lower or higher total within the order ceiling opens the existing white Please check the quantity dialog with Review again only. Its message explicitly says less than the prepared quantity for a lower total and more than the prepared quantity for a higher total. No count is saved; product, barcode and input remain. It does not disclose the prepared/order quantity. The cumulative ceiling and replacement/repeat-scan rules remain.

The comparison reference is the uploaded product, not whole-section completion. An unuploaded product is absent from the reference map; absence is not treated as zero. Blind early counting of such a product remains available within the order ceiling because its preparation quantity is not yet known to the server. Whole-section Scanning is done, Store review and export behavior are unchanged.

## Diagnosis and fix

Previous client comparison was inside a preparationComplete condition, so it skipped uploaded items during partial section work. The server likewise returned no prepared reference until the full section was complete. Migration 20261223084516_verification_uploaded_item_reference changes only the existing private verification_prepared_comparison helper: while incomplete it returns submitted/reconciled items; when complete its output is identical to the previous reference. Existing ownership gates, ACL/owner/config, serializer, count limits, preparation version and readiness helpers are unchanged. Do not reapply the installed migration.

The shared mobile/web controller refreshes references on preparation-version changes even for partial sections and compares when the selected product has a reference. It adds no per-scan RPC or new polling. Owned heartbeat/limits, claim and existing live events continue to carry the reference map.

Additional reproduced client defects were corrected: delayed directory/heartbeat/limits replies could overwrite newer readiness/reference state, and resuming the same claim persisted completed metadata without updating its in-memory early-counting flag. Local metadata epochs fence these races; restored claims and definitive early-finish refusals also advance the fence. No saved count/claim is reset by this fix.

The reported 3-vs-100 example was found in server history, with scanning begun before full preparation upload and one final server finish containing 3. Local entry timestamps are not stored server-side, so the record cannot establish whether that particular entry happened before or after upload. No historical work or review was changed. Private diagnosis is retained only under outputs.

## Verification

- Three initial race regressions failed against the original controller, reproducing false readiness after newer completion; all pass after the fix.
- All 186 mobile tests and 104 Store web tests passed (one pre-existing web skip). Six new controller cases cover stale replies, same-claim resume, fresh reopening, server refusal and partial uploaded references. The web widget explicitly tests 3 against uploaded 100 while the section is incomplete, immediate warning, no Confirm, retained fields and no extra RPC.
- Disposable database test passed empty early references, one uploaded item before full completion, missing unuploaded items, owned limits/heartbeat protection, completed reference/matched comparison compatibility; generated fixture schemas were removed.
- Hosted rehearsal and activation changed exactly one function, preserved the other 505 definitions, its owner/ACL/config and ten protected business-table fingerprints. Completed references/readiness stayed identical; partial references contained only uploaded lines. No real preparation, scan, stock, approval, reservation or export record was changed.
- Focused Dart analysis passed. No APK/release build was made for this fix. Installed mobile builds require a subsequent higher-version APK to receive the client changes.

Development evidence is retained locally under outputs/scanner_short_count_check_20261223/. Publication is scoped to this scanner fix; unrelated Preparation monitor, Fridge and branch-finish work remains separate.
