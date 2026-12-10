# APG Stock Ledger By Batch

`automation/stk_ledger_batch.py` downloads the POS report at
`https://poszas.proactiveerp.com/Pages/StockLadgerReport.aspx` and validates it
before writing to `public.stk_ledger_batch`.

The company is **Al Ain Pharmacy Group (APG)** only. Branch `68` is **STORE**,
as in the supplied request. From and To both default to today's date in Dubai.
By Batch is enabled; Include Zero retains the supplied unchecked setting.
Every exported row is retained, including separate batches, repeated rows,
negative quantities, zero quantities and identifiers with leading zeros.

## Source columns

| Report header | Database column |
| --- | --- |
| Branch | branch_name |
| Item Code | item_code |
| Bar Code | bar_code |
| Bar Code2 | bar_code2 |
| Item Name | item_name |
| Batch No | batch_no |
| Expiry Date | expiry_date |
| Category | category |
| Sub Category | sub_category |
| Qty | qty |
| Reserved | reserved |
| Pending | pending |
| Actual Qty | actual_qty |

Identifiers are text, Expiry Date is a date, and the four quantities are exact
PostgreSQL numeric values. Additional columns record the report date, company,
branch ID, source row number, source file SHA-256, import time and generated ID.

## Run

Use the existing ERP login configuration in `main.py`. The importer uses only
its APG POS login and suppresses its email notifications. It does not invoke
existing stock import routines.

From the project root:

```powershell
python automation/stk_ledger_batch.py --publish
```

Without `--publish`, it only downloads and validates the XLSX. The workbook,
source receipt and result are saved under `outputs/stk_ledger_batch/`. A date
override is available as `--date YYYY-MM-DD`.

For an existing standalone automation folder, copy `stk_ledger_batch.py` beside
its existing `main.py` and use the shared batch setting explicitly:

```powershell
python stk_ledger_batch.py --batch-size 4000 --publish
```

The identical convenience copy is `automation dashboard/stk_ledger_batch.py`.
Inside this repository, the default comes from `DataBatchConfig.batchSize`.
The script requires the existing ERP dependencies plus `beautifulsoup4`,
`openpyxl`, and `psycopg[binary]`. Publication requires server-side environment
settings `SUPABASE_URL` and `SUPABASE_KEY` from the work PC's existing `main.py`,
matching the active UPP/Missing Items API workflow. Optional `SUPABASE_URL` and
`SUPABASE_SERVICE_ROLE_KEY` environment overrides are supported. No DB host/user/
password environment is required by normal `--publish`. Existing direct-Postgres
helpers remain for administrative scripts only, with their original project guard.

To re-use a downloaded workbook, its matching `.source.json` receipt is required:

```powershell
python automation/stk_ledger_batch.py --date 2026-11-26 --reuse-download outputs/stk_ledger_batch/apg_store_2026-11-26.xlsx --publish
```

## Storage and verification

The schema migration is `20261126113625_stk_ledger_batch_apg.sql`. RLS is enabled
and there are no anon/authenticated grants. Only trusted server operations have
access. Existing stock tables, their policies, calculations and jobs are unchanged.

Each run checks the report's retained scope, all 13 headers, grid/export row
counts, receipt and file hash. It stages the data with client-side COPY in shared
row batches, then verifies counts and all quantity totals. One transaction
replaces only that report date's APG/STORE snapshot. An advisory lock serializes
concurrent runs for the same date. Both-direction row comparisons verify every
stored cell before commit; an identical repeat leaves existing rows untouched.
An incomplete, empty or invalid report fails before replacement, and any
transaction failure rolls back. Different report dates remain available.

The original report importer did not install a recurring download job. The approved
9 December follow-up adds a separate private background reservation worker after
verified publication. The updated uploader queues only metadata, atomically with
the report, and never allocates stock in its upload transaction. Use the updated
script in any external automation folder. See
[background reservations](mobile_picking_background_reservations.md) for installed
migrations, retry behavior and verification.

## Work-PC scheduler — 9 December 2026

The final user instruction supersedes the proposed standalone 06:30 appointment:
UPP stays at **06:00 Asia/Dubai**, and Stock Ledger By Batch starts immediately
after that UPP attempt finishes, including nonzero exits and watchdog exceptions.
`automation/scheduler.py` uses a `finally`-guarded sequential chain on the existing
UPP clock thread. There is no independent 06:30 timer. Other appointments retain
their existing functions and schedules.

UPP's own return code/exception is preserved. Stock failures retry only the stock
report, five minutes apart, with at most four attempts per UAE day in one scheduler
run. UPP retries do not repeat a successful same-day stock publication. The stock
child uses today's UAE date, explicit 4,000-row batches, UTF-8 output, `--publish`,
and the existing 10-minute idle / 30-minute total watchdogs. Allocation remains a
separate server job after verified publication.

A Windows file lock prevents concurrent scheduled stock publishers, and the
atomic `outputs/stk_ledger_batch/schedule_state.json` success receipt survives
restarts. Keep that file when updating the work PC. A failed/uncertain child exit
does not write success; the existing atomic/idempotent report publication and
durable stock allocator remain authoritative on retry.

Copy the three Python files from
`exports/stk_ledger_batch_after_upp_20261209.zip` beside the work PC's existing
`main.py` and `email_notifier.py`, then restart its single scheduler. The included
unchanged `upp_sales_dvn_mrn.py` satisfies the current scheduler's UPP clock import.
Existing other job scripts/configuration remain necessary. `INSTALL.txt` lists
dependencies and the required DB environment, including non-secret host/user
settings and the existing `SUPABASE_DB_PASSWORD`. No credentials were newly
hardcoded. The older `automation dashboard/scheduler.py` is not the delivered
canonical scheduler and was not overwritten with unrelated changes.

Fourteen new offline tests cover success/failure/timeout chaining, result
isolation, immediate first attempt, bounded retries, current UAE report date,
success receipts, corruption recovery, cross-thread locking and shutdown.
Existing daily-report (12), UPP daily (12), hourly MRN (14) and uploader (11)
suites passed. No ERP/database/email calls were made by those tests; no new live
report, backend migration, APK, Git push or web publication was performed.

## Work-PC API connection and email repair — 10 December 2026

The work PC successfully downloaded the source but failed on missing
`SUPABASE_DB_HOST`. Inspection of the **active** bundled UPP daily runner showed
it uses API RPCs and `main.py` settings, unlike its embedded legacy PG helpers.
The repaired stock runner now follows that active API path. UPP and scheduler
contents/schedules were not changed by this repair.

Installed `20261210043949_stk_ledger_batch_api_publication.sql`: service-role-only
`publish_stk_ledger_batch` RPC with snapshot/status/publish actions, private immutable
operation receipts and optimistic source revision fencing. It stages typed rows
in 4,000-row pages in one transaction, validates exact counts/numeric totals/source
cells, replaces only the selected APG/STORE report date, then publishes the existing
reservation marker atomically. It never runs stock allocation or changes Submit.
Anon/authenticated execution and direct receipt-table access are denied.

The client freezes the full validated payload/UUID and source revision in
`pending_publication.json` before sending. A lost reply resolves that receipt or
replays only the identical original operation before another source download. A
stale report conflicts rather than overwriting a newer publication. Keep pending
files for verification; confirmed receipt replay never republishes an old source.
The previous direct `publish()` remains solely for existing diagnostic scripts;
normal CLI/scheduler publication calls `publish_api()` and never connects via PG.

Publish success/failure emails use the same existing `main.py` SMTP account and
TLS method as UPP. They include report date, scope, phase, row count/totals on
success and sanitized errors on failure. Database reply loss is unconfirmed, not
falsely called rollback. Login mail stays suppressed. No mail is sent by download-only.
An SMTP-only failure never changes a confirmed upload into a failed child process.
Exact pending messages/SMTP acceptance receipts are persisted; `--retry-emails`
retries messages only, without ERP or database writes.

Replacement: `exports/stk_ledger_batch_db_email_fix_20261210/stk_ledger_batch.py`
or its sibling ZIP, copied to `D:\automation\stk_ledger_batch.py`. Both repository
uploader copies and the older full delivery package were refreshed; the older
package's scheduler and UPP hashes were preserved. Only this Python file needs
replacement on a configured work PC. `INSTALL.txt` covers a manual current-date
run when today's four scheduler attempts are already exhausted.

Verification: 40 stock-related unit checks plus 14 scheduler-chain checks passed;
all HTTP/SMTP in those tests was mocked. Isolated PostgreSQL tests published 4,505
fixture rows in 3.614 s, preserving repeated/blank/leading-zero identifiers and
checking receipt replay, stale-revision fencing, rollback and service-only grants.
A real read-only HTTPS API snapshot succeeded with **all DB environment variables
removed**. The existing 11,243-row sample serializes to 3.58 MiB; no new report was
downloaded/published and no test email was sent. Activation preserved the real
ledger, allocations, private picking functions and worker settings. Receipt:
`local_development/mobile_picking/ledger_api_activation_20261210.json`.
No Release, Git push or website publication.

## User-authorized live run and received email — 10 December 2026

The user explicitly requested today's actual upload, verification of reservations
and email arrival. Ran the repaired API uploader at 09:06 UAE and published
11,088 APG/STORE source rows. Exact read-back matched all 18 retained columns,
including 500 leading-zero batch labels and 1,432 blank batches. The current file
hash is `abeb0b64fc65cc9a18bae5374eaaab188450f7d9f126a2c1370830e4981b09d6`.

API receipt `7c3e9137-cc04-42a2-9a7f-a5c078dc64a9` confirmed publication. Download,
validation, publication and email together took 30.109 s. Existing generation 2
work was present at baseline; generation 3 retained its allocations and completed
all 28 submitted branches / 56 sections in 635.491 s after publication.

All 3,859 authoritative order lines were covered with matching expected Qty:
3,368 full allocations, 38 partial and 453 zero. Reserved Qty 12,596 of required
13,314; shortage 718 remains explicit. No missing lines, source-Qty mismatches,
duplicate batch rows, allocation mismatches or new batch-budget violations.
Directory readiness returned 56 ready sections. Physical confirmations/uploads
stayed zero and prior physical-work fingerprint was unchanged; reservation ready
does not mean full stock, physical preparation or upload completion.

The SUCCESS message was accepted by SMTP and independently located in the
configured recipient's **INBOX** using read-only IMAP / BODY.PEEK. Subject and
entire plain-text body matched this run, with INTERNALDATE 09:07:12 UAE. Inbox
verification did not mark messages read or send another email.

Evidence: `outputs/stk_ledger_batch/measured_20261210_090640/measurement.json`,
`source_readback.json`, `audit.json`, `directory_readiness.json`,
`email_verification.json` and `tomorrow_schedule_check.json`.
The delivered scheduler still has UPP at 06:00 UAE followed by the stock report
in its finally chain. The remote work PC's running process/file placement cannot
be established from this source checkout; tomorrow's automation requires the
updated work-PC files and its scheduler left running, online. No Release/push/
website publication or real branch scan/upload was performed.

## Initial verification — 26 November 2026

The first export contained 12,288 rows. A complete end-to-end rerun obtained
the updated live report with **12,298 rows** for APG / STORE and atomically
replaced the same-date snapshot. The latest four source and database totals agreed:

| Qty | Reserved | Pending | Actual Qty |
| ---: | ---: | ---: | ---: |
| 250562.25428572 | 0 | -38533 | 212029.25428572 |

575 rows retained batch identifiers beginning with zero. Ten automated tests
cover scope, dates, columns, identifiers, dates, repeated batches, quantities,
completeness, source receipts and exact APG login selection.

An independent read-only database read-back matched all **159,874 source cells**
(12,298 rows times 13 columns), source ordinals and file hashes. Republishing
the same verified workbook returned `already_identical` with 12,298 rows.
