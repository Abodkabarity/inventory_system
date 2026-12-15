# Mobile preparation issue filters — 2026-12-15

Requested scope: mobile Order Preparation product list in both Medicine and General.

A dropdown immediately beside Search offers All (default), Barcode unreadable and Not found. It uses existing outcome colors (blue, purple, red), shows category totals in its menu, and combines text search with the selected status. Positive unreadable quantities remain included. Saved confirmed and uploaded/reconciled outcomes work from cached state offline; released flags do not become issues. Other categories stay excluded. The no-match view can clear both controls with Show all products.

Only visible rows change. Full section completion, Upload and finish confirmation retain their original whole-section calculations. There are no network calls, polling, database or repository changes.

Validation: all 147 mobile tests passed; focused analysis clean. New checks cover Medicine/General, saved/uploaded status filtering, search intersections and preservation, source-state identity/no repository calls, plus a 320x640 viewport at 1.6 text scale. Existing scan, offline, ownership, quantity, upload/finish and recovery tests passed. Updated completion-screen golden was visually inspected.

Changed: mobile_order_picking/lib/presentation/pages/pick_list_page.dart, test/preparation_product_filter_test.dart and test/goldens/pick_completion_statuses.png. Original workspace was baseline-checked before copying these scoped files. No Release/APK, Git push, web publication, server changes or business writes.
