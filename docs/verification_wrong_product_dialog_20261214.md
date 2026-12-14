# Wrong product dialog — 2026-12-14

The user replaced the scanner's transient out-of-section warning with a blocking, simple English dialog: Wrong product / This product is not in this branch's order. Please check the product. White surface, red error icon and blue/white OK action. Used by mobile Verification Scanning and Store Verification Scanning only; preparation's product-specific scan mismatch is unchanged.

While the dialog is open, duplicate detections and attempts to match another product are ignored. No count is recorded or request added. Mobile keeps the camera mounted and does not introduce stop/restart cycles for wrong scans; after closing, existing handoff/claim fencing is rechecked. Desktop returns focus to barcode entry. The existing scoped catalog and authoritative server validation remain unchanged.

Affected mobile and desktop camera/input tests pass, including dialog styling, ignored detections, no count/network writes, acknowledgement then a valid scan and focus recovery. Full final suite/build logs are under outputs/mobile_release_1_0_11_20261214/. No physical handset/camera test and no business-data mutation.

This final change is included in the explicitly requested 1.0.11+12 APK and scoped Git master publication. The first local APK candidate built before this follow-up must not be delivered; only the rebuilt and verified final artifact is used.
