# Mobile current work cycle — 2026-12-11

## Report and cause

Opening the mobile app in a new order cycle restored the last downloaded
preparation workspace and its old date, bypassing the current branch directory.
The repository checked local completion/closure but did not compare its lease
date with the operational closing-day date. The bloc immediately rendered that
saved workspace. A diagnostic reproduced the problem online and offline, with
zero reads of the new cycle's directory.

The user's policy is now current-cycle-only mobile work: a previous cycle must
not be offered for continuation. This supersedes the earlier mobile date picker
and previous-cycle resume behavior. The UAE work cycle is 9 PM through 9 PM;
midnight does not start another cycle.

## Implementation

- Repository startup detaches an expired active preparation pointer before any
  resume, reopening or frozen-upload recovery. Old evidence stays private on the
  device and cannot be selected, edited or uploaded through the mobile flow.
  Startup does not release allocations or modify server order history.
- Preparation acquisition, quantity updates, upload and lease renewal check the
  current cycle. Guards run again after relevant asynchronous preparation/reopen
  operations. A late completed upload only clears its own active pointer, never a
  newly downloaded workspace's pointer.
- The bloc opens the current branch directory, normalizes branch-date requests,
  and switches on foreground resume or one timer at the 9 PM boundary. It clears
  the previous section immediately, fencing dialogs and late responses before
  awaiting I/O. Same-cycle offline resume preserves counts and original ownership.
- Mobile branch selection no longer exposes the historical date picker.
- Mobile opts into a current-cycle policy in the shared blind verification
  controller. Prior-cycle counts and immutable pending requests are archived
  privately before being removed from active scanning. They are never silently
  replayed into the new cycle. Date changes update the metadata subscription;
  server history and Store's existing behavior remain unchanged by default.
- Existing tests with historical fixture dates now inject an explicit fixture
  work date rather than relying on the machine's current calendar date. Two
  branch-screen goldens were updated and visually inspected after removing the
  old-date controls.

## Verification

`mobile_order_picking/test/work_cycle_rollover_test.dart` covers nine cases:
previous-cycle startup online/offline, frozen old requests without replay,
same-cycle offline resume, old Qty/upload rejection, foreground transition,
explicit old date normalization, exact 9 PM versus midnight, late directory and
upload responses, and mobile verification expiry without network writes.

- Full mobile suite: **94 passed**.
- Store picking monitor/shared verification suite: **34 passed**.
- Focused analysis of all changed Dart sources and test fixtures passed. The
  additional workspace-date guard and cycle cases are checked separately in
  `analysis_guard_final.log` and `cycle_tests_final.log`.
- Logs: `outputs/mobile_startup_cycle_20261211/mobile_tests_final.log` and
  `store_tests.log`; analysis is recorded separately in `analysis_final.log`.

No real order/test branch writes, backend migration, Release APK, Git push or
web/store publication were performed. The installed APK requires a future
explicitly requested build to receive these source changes. This was an
automated application test, not a physical Android/camera test.
