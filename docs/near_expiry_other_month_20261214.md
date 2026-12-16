# Near Expiry Others month selection — local 14 December 2026

The user explicitly requested an Others option for exceptional expiry dates.
This extends the earlier eight-month rule: the usual eight months starting two
months ahead and project-saved dates remain the normal menu choices. Others… is
the final menu item and opens a white month/year picker, with a year selector
and previous/next-year controls. It never exposes a day calendar. Supported
special dates use 1900–9999, matching the existing server validation limits.

Web scanning and branch entry editing support the exception. A selected special
month is displayed as MM/YYYY, included once, and saved through the original
guarded write path as a real date, never the menu action sentinel. Cancel keeps
the previous date and resets the FormField's internal action value. The web
page's final UI validation accepts the selected supported special month instead
of rejecting it for being outside the normal window. Standard generation,
project-scoped saved choices and Excel parser rules are unchanged.

APG Scanner has the same picker in new-entry and multi-unit editing date fields.
Both repositories contain identical picker source. The selected date stays in
the field even when outside the standard options. Disabled/locked fields cannot
open the picker. Quantity/unit handling, duplicate confirmation and original
upload payloads are unchanged. No API contract, schema or backend change.

Verification uses fake projects/accounts only: save outside the usual window,
cancel, month normalization, year selection at 320×568 with enlarged text,
quantity preservation, disabled fields, and mobile persistence/upload with BOX
and STRIP. Existing branch/Inventory/Excel/reopen/duplicate regression and
golden comparisons remain covered. Logs: build/near_expiry_other_month_*.log;
the corresponding APG Scanner build directory has its mobile test logs.
Scoped analysis passed for the changed web and mobile files. The final combined
result is 123 passing web checks (two existing skips) and 25 passing mobile
checks. The sole old expectation requiring only eight menu items was updated
to explicitly require the same eight dates followed by Others and its 12-test
units suite passed again; no production code changed after the full regression.

This follow-up is local source only. No Git publication, new APK or real branch
data write was performed. The earlier published 826e9cf does not include Others.

## Authorized publication — 16 December 2026

The user now authorized publishing this option and separately requested an APG
Scanner Release. The clean web checkout based on master 561b77f passed all 123
checks (two existing skips), including golden comparisons, and scoped analysis.
Only the seven scoped Near Expiry files plus this project instruction entry are
included in the web commit. Existing unrelated releases and deployment workflow
are retained byte-for-byte. APG Scanner is packaged separately; its 92 ordinary
automated checks passed, and Near Expiry source analysis is clean. No real
branch write or database change is needed.

The exact scoped web Release build also completed successfully before the push.
