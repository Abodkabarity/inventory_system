# Remembered Transfer Excel export folder

Store operators choose a parent folder on the first Transfer Excel export, or
with Choose export folder in the Preparation monitor toolbar. The browser stores
only the native directory handle in IndexedDB for this site/browser profile.
Later exports reuse it; Change export folder replaces it only after a successful
choice and storage commit. Browser cancellation preserves the previous choice.
There is no hardcoded Windows user, Desktop, OneDrive path, or server file store.

Exports create/reuse this hierarchy beneath the chosen parent:

```text
Daily Orders/
  17-12-2026/
    SAMA/
      SAMA Medicine 17-12-2026.xlsx
      SAMA General 17-12-2026.xlsx
```

The user additionally requested day-month-year dates. Both the order-date folder
and Transfer filename use dd-MM-yyyy. The captured controller order date remains
ISO for the existing export RPC; historical exports use their selected order date.
Medicine, General and Both share the same path from branch cards and workspace.
The authoritative branch display label, including the existing 71 prefix, is used
locally while the RPC keeps its exact original branch identity.

## Permission, cancellation and recovery

- The picker or remembered-handle permission request runs from the export click,
  before any export RPC. Cancel/denial makes no business export request or file.
- Browser permission may need renewal after reopening/revocation. An inaccessible
  or deleted destination produces an English error and can be changed explicitly.
- A captured destination is held through export/save, including date-change and
  error exits. Folder changes and other Transfer exports are disabled while busy.
- Folders are made only when a positive authorized workbook is ready to save.
  Stock/review/approval/finish guards and existing ERP workbook encoding remain.
- Repeated names receive (2), (3), etc. Existing workbooks are never intentionally
  overwritten. Origin Web Locks serialize name selection/writing between tabs
  where available. Paths sanitize Windows forbidden characters/reserved names.
- A write failure aborts the writer; the newly created empty attempt is removed
  when possible. It never removes a previous nonempty file. A browser write failure
  after a successful RPC does not undo its already generated server export plan;
  the existing idempotent export can be retried by the user after fixing access.
- Unsupported browsers offer an explicit normal Excel download or Cancel. Native
  apps retain their existing save dialog. Time/issues reports retain normal saves.

## Verification

75 Store tests passed (one existing skip), including eight new destination/service
and widget tests. The final date-format change was rechecked in those eight tests.
Coverage includes permission before RPC, cancelled/denied/no-RPC paths, stale date,
server shortage/no-file, unchanged XLSX container and filename date, remembered
choice/change/cancel, serialization, and 390/1280px layout. Updated folder-toolbar
golden was reviewed. Scoped analysis passes.

`node tools/test_picking_export_folders.cjs` passes ten filesystem/storage failure
groups: first-click picker timing, hierarchy reuse, other branches/dates, restored
handle, change/cancel, denied access, concurrent operations, synchronous clone
failure, aborted write cleanup, path sanitization and unsupported browsers.

An isolated headless Chrome profile verifies native IndexedDB structured cloning
and restoration of a FileSystemDirectoryHandle, actual directory/file writes,
exact XLSX bytes, duplicate versioning and the compiled Dart JS-interop bridge
including Uint8List bytes. It uses a sandboxed OPFS directory returned by a test
picker stub; no OS folder picker or production business data was exercised.
The tiny probe is compiled with dart compile js -O0, not an app Release build.
Evidence: outputs/export_folders_20261217/.

No backend migration, business-data write, mobile version bump or APK/Release.
User authorized scoped Git master publication, with no deployment wait.
