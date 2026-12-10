# Preparation section exit and cached ownership

The user reported Khalifa City 1-AD Medicine and General still marked In progress
after leaving. Both were durable offline pins for Cv, with expired live leases.
Entering from the same device was an intended resume; another device must remain
excluded even when it uses the same account. No existing real pin was cleared by
this repair.

## Result

An intentional online exit now freezes an exit UUID and keep flag on disk. The
server checks the exact account, device, claim and preparer under the category
lock. If no local handling, dirty quantities or uncertain upload exists, and the
server independently has no handling evidence, device ownership ends immediately.
All batch reservations and preparation lines stay unchanged. Actual work retains
its durable pin, with its live lease expired immediately and a Reserved offline
badge. The original device can resume; another device requires Store handoff.

Cached online resume proves the original claim through the new resume action.
It cannot silently create a fresh claim and reuse an earlier downloaded budget.
PT409/authorization denials fence the preserved local draft. Transport failures
permit offline continuation of existing work. Store disconnection cannot be
detected by a device while it has no network; its later writes remain fenced.

Exit receipts match the original actor and entire frozen payload before replay.
A late receipt cannot release a newer claim. Empty uncertain exits cannot accept
new local counts until recovered. A keep-work exit may continue offline because
its frozen payload cannot release its pin. Exit intent creation refuses to race
with an in-flight local quantity save.

## Verification

- Disposable PostgreSQL schemas: empty exit, same-account other-device exclusion,
  old receipt replay after reassignment, old-claim resume denial, original-device
  resume, reserved-offline directory state, unchanged allocation rows, server
  handling override and anonymous denial passed.
- All 78 mobile Flutter tests passed, including offline work/restarts, identity
  gate, frozen upload and exit recovery, camera routes and navigation races.
  Focused analysis of 12 affected files reported no issues. The reserved-offline
  390 px screenshot was inspected with no overflow.
- Installed migration `20261210151500` atomically with migration history.
  Exact pre/post hashes matched for 9,842 preparation lines, 6,769 allocations,
  16 existing claims and all selected stock, worker, queue, publication, upload,
  export and Store correction functions. No business test writes were made.
- Authenticated read-only live directory returned 30 branches; five round trips
  measured 188–297 ms, median 204 ms. Both real Khalifa sections were returned as
  reserved_offline. This measures database/network reads, not physical device FPS.

Evidence: `outputs/verification_full_flow_20261210/section_exit_activation.json`,
`section_exit_live_read.json`, `mobile_final_tests.log`. No APK Release, Git push
or website publication was performed; the UI changes require the local debug app
to reload.
