# Mobile quantity feedback and zero entry

The user reported that Update Qty kept the dialog open without a clear result,
and that entering zero was rejected. This repairs the requested mobile Release.

Successful initial saves and amendments now close the quantity dialog. The picker
sees a green, bold white success SnackBar for five seconds stating the saved Qty
and that Upload is still required. Closing a form without saving shows no success.
An unchanged saved total is reported as unchanged and does not create new work.

Zero routes through the existing Not found action, including for a previously
uploaded product and for a zero-budget reservation. It becomes a red handled row
at the end of the list and a pending update when applicable. The existing server
retains its branch budget and excludes zero from Excel; no backend change or real
branch test write was required for this repair.

The actual downloaded FEFO batch plan is previewed locally while entering Qty,
before Save closes the dialog. This adds no per-keystroke/scanner RPC. The field
still rejects blank, negative, non-finite and over-budget input. Keyboard focus
ends when saving so feedback is visible.

Errors and Check saved status are now pinned above the dialog footer instead of
being hidden below its scrollable body. A failed save keeps the old result and
the dialog, with no green success. Recovery closes only if the authoritative Qty
and outcome match the attempted save. If the old Qty is still present, the form
explains that the new amount was not saved and enables an explicit retry.

All 85 mobile tests passed, covering actual route closure and SnackBar styling/
expiry, zero before/after upload, offline restart and exact upload replay, later
rescan, failed saves and safe recovery. Focused analysis of eight files passed.
The batch-preview phone image was visually checked. No physical-device camera
test was performed. Release checks and final APK metadata are recorded in
`outputs/mobile_qty_feedback_20261210/` and the final project instructions.

Delivered the repaired requested APK as
`exports/mobile_order_picking_1.0.6+7_20261210.apk` (70,692,783 bytes), SHA256
`fdca03988b7c360240d2948f705a59a4686a89479026d984def668d73c4d0812`.
The build took 73 seconds. The final APK passed ML Kit registrar-constructor,
version, permission, ZIP, three-ABI, custom icon pixel and signing identity checks.
AOT text confirms the new zero/success/recovery paths and absence of the old
keep-the-dialog-open success message. The delivered copy hash matches the build.
No Git push or web/app-store publication was performed.
