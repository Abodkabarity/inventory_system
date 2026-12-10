# Mobile quantity updates without stock-return prompts

The mobile scan-issue path still displayed a second Return reserved stock first
dialog, although Store corrections had already adopted retained branch quantities.
Uploaded items also remained read-only. The user requested removing the mobile
return prompt, editing a previously scanned total and uploading its changes, then
explicitly requested the corrected Release.

## Behavior

A matching rescan shows the previous positive prepared total. Reductions save
without a physical-return confirmation. Not found and Barcode unreadable keep
their original accidental-tap confirmation, with no additional stock-return step.
The mobile Return & release menu was removed. Changed uploaded rows enable Upload
updates; unchanged scans/totals do not mark new work. Batch-taking instructions
still show the actual Qty chosen, separate from the larger retained budget.

Before upload, edits remain durable local work. After a partial upload, the same
downloaded pin accepts further changes within its budget. After full upload, merely
viewing/scanning stays local; the first actual edit requires internet once to reopen
the original account/device/claim against the target revision. Its opening intent
is persisted before sending and recovered identically after uncertain replies.
Subsequent edits work offline and Upload requires connectivity.

Server synchronization of uploaded changes reuses Store correction validation,
audit, stock and result updates. It preserves the original preparer. A matching
prior scan/Store approval becomes stale; export stays blocked until verification
and any required review are completed again. An active verifier blocks reopening,
and a preparation update pin blocks a new verifier. Settled positive Transfers and
reassigned devices stay fenced. Existing upload receipts remain immutable and
actor/payload scoped.

## Stock retention

Initial short quantities, scan issues and later reductions keep the unused FEFO
batches for the same line/branch in the existing retained-allocation table. A
same-line increase consumes its own active holds first. Stock calculations subtract
both picked allocations and active holds, so another branch cannot take them.

An active offline pin protects its held budget across a new report/work cycle.
That protection is tied to the original claim and pin generation. When the pin has
ended and a verified later-cycle report retires the hold, reopening must not make
that old budget available to the same branch again.

## Verification and activation

All business test writes used disposable PostgreSQL schemas. Checks passed for
five products, partial/full uploads, short/not-found/unreadable outcomes, own-budget
reuse, another branch receiving only the remainder, same-account device fencing,
immutable receipt replay after later updates, matched-scan export followed by
invalidation, active-verifier exclusion, zero retention and no retired-hold revival.

Installed migration `20261210170000` atomically with its history. Pre/post hashes
matched for 9,842 lines, 6,769 allocations, 17 claims and protected queue/worker,
publication, original cycle-ledger, disconnect and export helpers. No existing real
preparation or allocations were edited by activation. Evidence:
`outputs/mobile_retained_updates_20261210/activation.json`.

All 81 mobile tests passed, including the rescan/edit/Upload updates UI and offline
restart plus lost opening/upload replies. Focused analysis reported no issues.
Read-only directory checks returned 30 branches with a 193 ms median network round
trip across five reads. This is not a physical device FPS or camera measurement.

## Delivered APK

`exports/mobile_order_picking_1.0.5+6_20261210.apk` (70,692,787 bytes).

SHA256: `a7c88f65b399ebf4b2e959580a90333d8c039a74011d639f890d9ae5e32cae4f`.

Release build succeeded in 69.2 seconds. Actual APK checks passed for version,
Internet/camera permissions, ZIP integrity, three ABIs, all five custom icon pixel
sets and the three public ML Kit registrar constructors under R8. The certificate
matches 1.0.4+5. AOT binary comparison confirms the new update wording and absence
of Return reserved stock first. The delivered copy has the same SHA256 as the
validated build. No physical-device camera test, Git push or web/store publication.
