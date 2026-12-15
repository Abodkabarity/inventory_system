# Preparation camera mismatch dialog — 2026-12-15

The mobile preparation camera now opens a white Check barcode dialog containing the unchanged message:

> Barcode read, but it does not match this product.

Its blue OK button has white text. The scanner camera remains mounted/running behind the dialog. There is no automatic dismissal; outside taps are ignored. Existing frame suppression prevents repeat popups for a barcode remaining in view. Detections, including matching codes, cannot complete a scan while the modal is open; after OK normal valid scanning continues. Double OK callbacks cannot pop the scanner. Back closes only the dialog, and disposed scanners ignore late camera callbacks.

No reservation, saved Qty or issue outcome is created by a rejected scan. There are no new server calls, camera stop/start calls or changes to manual barcode entry, unreadable/not-found confirmation, valid matching or upload/review rules.

Validation: all 21 focused scan-flow/ownership race tests passed, with clean scoped analysis. Checks cover white dialog/blue-white OK, exact message, no SnackBar, repeated frames, valid-code fencing, no timeout, outside taps, double OK, continuing valid scan, Back/disposal, and 320x568 at 1.8 text scale. Updated mismatch and default camera-button goldens were visually reviewed. Companion compact-mobile filter golden from the previous task is synchronized too.

Source only in both checkouts. No physical hardware-camera test, real business data writes, Git push, web publication or APK/Release build.
