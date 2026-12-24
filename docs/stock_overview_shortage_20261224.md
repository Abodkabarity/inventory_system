# Stock Overview: UPP Shortage QTY and HAAD Code

Inventory Stock Management Overview now includes the product-level **UPP Shortage QTY** column and an upper metric card. The card sits between Total Qty (45D) and Stock Cover, uses the existing metric styling, and shows the as-of date without the old UPP Tibah Refill caption. Wide dialogs show seven cards in one row; smaller widths wrap responsively.

The **HAAD Code** column appears after Supplier and before Ingredient. It uses the existing catalog `haad_code` as selectable text, preserving leading zeros and punctuation. Both new fields are included in the Overview Excel export; native column sorting and filtering remain available.

## Data and update timing

- UPP shortage reuses the existing prepared refill calculation: `max(Total Sales Qty - Total MRN Qty, 0)`. It is product-level and has no branch dimension.
- Each Overview load starts stock and refill requests together. The existing refill API reuses a same-day generation built less than 60 seconds ago, otherwise it prepares a new one. This is a reuse window, not a background polling interval.
- The existing 4,000-row refill paging pins one generation for the whole register. Rows join by exact item code. The column, dialog and export use the same loaded shortage value, with the source's four-decimal display precision.
- Overview stock and UPP shortage have independent source snapshots; their calculation times are not atomic. An open screen does not automatically reload when source data changes. Completing the existing Overview Rebuild flow reloads both sources.
- Missing or invalid values stay unavailable rather than becoming zero. A refill failure leaves stock usable with a retry notice; retry replaces the pinned shortage map.
- Read-only View, Category and Zone workspaces do not request the Inventory-only refill API. Other shared-dialog callers retain their existing layout through the default-false option.

No backend migration, new polling, per-product request, source formula, business quantity, Android release or deployment configuration change is included.

## Validation

Nine focused checks cover exact product identity, zero/null handling, numeric sorting/filtering, exports, page-to-dialog value retention, retry, role isolation, 390px/1440px dialogs, large text and same-row desktop placement. Existing stock, cache, text-column and refill suites, scoped analysis and a release web build are checked again from a clean current-master publication checkout.

An existing expiry-dialog height assertion previously failed identically on the original and updated shared dialog (66px versus less than 60px); no expectations were relaxed. That unrelated expiry-specific test is outside the publication test set. Private baselines, reviewed diffs and validation/publication receipts are saved under `outputs/stock_overview_shortage_20261224/` and `outputs/stock_overview_haad_code_20261224/`.
