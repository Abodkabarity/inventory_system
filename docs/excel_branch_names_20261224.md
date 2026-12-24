# Original branch names in Excel reports

User scope: remove the added group 71 badge from branch names in Excel reports throughout the system, except Store Dashboard. Keep the badge in on-screen names. Publication was subsequently authorized separately, without waiting for deployment.

- Dedicated Excel-only name/value helpers use original branch identities. Known display labels are resolved only when the full label is not itself an authoritative raw branch name. Genuine names, item codes and numeric 71 values remain intact.
- Applied to Inventory, Overview/MRN/near-expiry, Zone, availability, allocation, additional/order analysis, stock/KPI, branch settings, Max Adjustment, mismatch, TMA and Online workbook paths. Includes inline reports and native/browser-worker exports.
- Screen labels, searching, PDF/printing, CSV outputs, source identities and business quantities retain their existing behavior.
- Store Dashboard issue/batch/time reports, transfer filenames, dedicated Branch Order/Product Movement/Transfer exporters and mobile Store files were restored byte-for-byte to their pre-task contents after the explicit exclusion. No Store source file remains in this task's change scope.
- Shared Stock Check exports preserve the previous branch labels for the existing Store source mode and STORE inbox. Non-Store callers use original names. KPI analysis remains Inventory-only through its existing access/UI gate.

Coverage inventory and guarded baselines are under outputs/excel_branch_names_20261224. The audit enumerated 85 workbook-related production files plus shared row helpers. Checks cover actual native/browser XLSX contents and typed quantities, Overview/Online export rows, display/CSV preservation, restored Store reports and shared pages. Static analysis has no errors or warnings; 22 existing informational dart:html notices remain. No backend, APK or deployment configuration changes are included. The scoped publication uses a clean current-master checkout. An unpublished local availability-export feature remains excluded; its local name-format fix stays held with that feature.
