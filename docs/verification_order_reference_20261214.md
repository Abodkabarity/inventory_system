# Store scan review order reference — 2026-12-14

Store scan review now displays Order Qty, Prepared Qty and Scanned Qty alongside each visible product, including missing and unreadable preparation results. Order Qty reads the existing authoritative `expected_qty` from the Store review response; it is never inferred from preparation/counts or replaced with zero when absent. Missing values say Not available. Zero and fractional quantities remain valid display values.

The existing scan/preparation difference, approval criteria, corrected prepared quantities used for Excel, immutable pending requests and recovery remain unchanged. No automatic winner is assigned from matching the order. Scanner pages, validation-only ceilings and blind data handling are unchanged. No additional request, polling, migration or server write is introduced.

The quantity labels wrap on narrow screens. The review header also uses the required authoritative branch display registry with live metadata refresh, while RPC scope remains the raw branch name.

Validation: all 45 picking monitor/Store verification tests passed, including order/prepared/scanned 4/2/1, zero/zero preparation issues with nonzero orders, missing/zero/fractional order references, one read/no writes, narrow layout, metadata refresh, stale review recovery, exact retry, correction and section export gates. Scoped Flutter analysis and diff whitespace checks passed. Both updated review goldens were visually inspected.

Changes saved in the publication checkout and original workspace. Local source only: no Git commit/push, web publication or APK/Release build. Evidence: outputs/verification_order_qty_test.log, verification_order_qty_regression.log and verification_order_qty_analysis.log.
