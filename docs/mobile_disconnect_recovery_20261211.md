# Disconnected preparation recovery and Release 1.0.10+11

User reported Ayla / General could not reopen after the explicitly requested
Store disconnection. Server entry claims were already clear; the mobile cache
kept the old blocked workspace under the same account/branch/date/category key.
It repeatedly restored that denied session and displayed a technical Bad state.

The mobile repository now saves disconnected work into an immutable, account-
scoped local archive keyed by original claim ID. Preserve every line, budget,
dirty Qty, pending upload/open/leave payload and original request ID. Verify the
archive before marking the source archived and detaching its active pointer. A
failed/inconsistent archive blocks starting over; never discard evidence to
recover. Idempotent retry cannot overwrite an existing archive or clear a later
claim's active pointer. A new explicit selection acquires online under the existing
server guards and downloads its own fresh authoritative result, without copying
old unsynchronized Qty into it or automatically replaying an archived upload.

Legacy blocked startup, explicit resume refusal, heartbeat/download denial and
sync ownership refusal use the same archive path. Mere transport errors retain
the original offline-resume behavior. Late old sync/reopen replies cannot overwrite
an archived workspace. Current account, work-cycle and claim protections remain.
No backend migration or server ownership relaxation is required.

BLoC clears old quantities/lease, returns to section selection and shows a friendly
temporary message. Open dialogs are fenced/closed. Unexpected StateError display
also strips the Bad state prefix. Saved work for review is available from the
archive icon in preparation branch/section headers; previous rows are read-only
and cannot be uploaded into a new session. The archive is on the original device,
not automatically uploaded or visible remotely in Store Dashboard.

For Store, the existing preparation disconnect action is in Preparation monitor,
inside the branch's affected section after its pinned device connection has
expired. Its small link was made a clearer Disconnect device button locally;
physical-handoff confirmation, note, original generation and server expiry guard
remain. Scanner handoff remains in scan review. The button source change is not
published by this APK-only task.

Read-only Supabase check during this task found no current preparation/scanning
claim for Ayla. No server claim/stock/count write was needed or performed.

Requested APK: `exports/mobile_order_picking_1.0.10+11_20261211.apk`.

- Size 70,627,391 bytes; SHA256
  `82396681ecf9cd311c0ab2da0e1d746801aa156ae2069372f8acbc2ec74a8f74`.
- Package com.alainpharmacy.mobile_order_picking; code 11; signature matches 1.0.9+10.
- Actual APK package/version, ZIP, permissions, all three ABIs, three ML Kit
  public constructors, five launcher icon pixel checks and recovery AOT messages
  passed. Production/config source hashes are recorded with the build receipt.
- All 118 mobile tests, final focused recovery checks (6 tests) and analysis
  passed. Results are recorded in outputs/mobile_disconnect_recovery_20261211/.
- Tests cover frozen request preservation, separate fresh claim/counts, legacy
  blocked startup, no offline new claim, failed archive verification, idempotency/
  late old archive, friendly BLoC transition and read-only review UI. Existing
  offline transport/upload tests also passed. Store button/monitor checks passed.

This is not a physical handset/camera test. Install as an update without clearing
application data. No Git push, web publication or app-store upload was performed.
