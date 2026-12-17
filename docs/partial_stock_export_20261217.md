# Export without the displayed stock shortages

The stock-shortage dialog offers Export without these products. It requests
another server-validated export with the displayed item codes excluded. Further
shortages require another explicit click. Close writes no file. Missing or all
excluded products return a clear error rather than an empty transfer.

The existing ERP template, six headers, typed quantities, dates, exact raw batch
names, folder selection and order date remain. A Partial filename suffix and
success message identify an incomplete file. Exclusions change this file only.
Preparation, scan counts, expected quantities, approval and excluded allocations
are retained. The existing Finish branch action is not executed automatically.

The new Store export RPC clones the installed authoritative planner and filters
its rows only after complete-section authentication, source and review gates.
Expiry, whole BOX, current stock, reclaim, rollback and repeat-export accounting
continue through the same implementation. Normal full export is unchanged.
The new public RPC denies anonymous use and its filter helper is private.

Rollback-only PostgreSQL scenarios cover normal shortage failure, single/multiple
exclusions, whole Qty, unchanged physical history, idempotent replay, unknown/all/
null exclusions, newly discovered shortages and review/role rejection. Widget
tests cover cancel, explicit successive exclusions, narrow-screen actions, exact
batch text and the existing folder/workbook save path.

Migration 20261217123500_export_without_shortage_products.sql depends on the
already installed finished-branch and exact ERP batch-text repairs. Their source
migrations are included in the same scoped publication for reproducibility.
No APK or production business export is performed by these checks.
Evidence is under outputs/partial_stock_export_20261217/.
