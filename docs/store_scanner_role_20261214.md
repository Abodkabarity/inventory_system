# Store scanner permission

Set the dedicated account's `public.app_users.role` to `store_scanner` and keep
`is_active=true`. It does not need a branch assignment. No existing account was
reassigned by this implementation.

Web RoleGate routes this role straight to a separate Verification workspace.
StoreShell, Dashboard, Transfer Report, Product Movement, Branch Order, Stock
Check, Preparation monitor and the local Recall wrapper are never constructed.
There is an explicit Sign out control, with confirmation and saved-count guidance.
Verification retains identity-first entry, name history, barcode-only scanning,
current branch metadata/71 prefixes, exclusive claims, count ceilings and the
preparation-complete finish gate. Normal Store routing remains unchanged.

Mobile accepts the role and opens the existing Verification identity flow directly,
without the work-mode/preparation choices or preparation directory queries. It
skips restoring an old preparation workspace for a cached scanner-only account.
The cached role is account-scoped, populated only from an authenticated server
profile. It controls presentation/offline entry, not server authorization. Existing
preparation accounts retain their startup/offline/recovery behavior. Signing out
clears the controller reference so another account cannot reuse a disposed scanner.

## Server boundary

Installed `20261214044159_store_scanner_role_access.sql` on 14 December.
Every API request checks the authoritative database role. Scanner-only accounts
may use just four public RPCs: `get_my_app_profile`, `mobile_verify_directory`,
`mobile_verify`, and `store_scanner_branch_metadata`. Direct tables, other RPCs,
alternate API schemas, preparation, review, approval, export, stock reports and
role-changing writes are denied. The own-profile RPC returns only the caller's
five existing profile fields. It does not accept an arbitrary user ID.

The existing verification state machine is retained behind revoked private
implementations. A transaction-local scope permits their existing internal reads,
then restores the previous scope on success and failure. It never grants a scanner
direct access to the preparation/correction/export RPCs. Names, independent-person
checks, ownership, generations, immutable requests, blind catalog and quantities,
offline persistence and stock allocations remain unchanged.

The API boundary uses the documented PostgREST pre-request hook and refuses to
replace any unrelated existing hook. It adds one indexed own-role predicate and
no polling or per-scan requests. The hook is scoped to PostgREST; Realtime is
protected separately. Restrictive policies deny scanner access to other published
tables and to non-verification private channels. Only current-cycle category,
reservation readiness and verification metadata can be received. Scanner Presence
writes remain denied.

Thirteen published tables previously lacking RLS were enabled with a legacy
permissive policy, preserving their prior grant-based behavior for every other
role. Existing RLS policies stay intact; no other role receives new metadata access.
No existing grants, triggers, worker, Submit, report or export implementation was
broadened. The activation compared all 220 preexisting policies, 440 other function
definitions and 19 business-table fingerprints unchanged. No account, order,
preparation, scan, reservation or historical business rows were modified.

## Validation and rollout

- All 126 mobile tests passed, including scanner-only startup/login, skipping old
  preparation caches, rejecting preparation navigation, and identity-first UI.
- All 60 profile/Store tests passed, including existing Store/branch/zone roles,
  a branchless scanner account, absence of other menus and sign-out confirmation.
- Disposable SQL fixtures tested the API path/method allowlist, role-escalation
  denial, scoped reads after success/failure, exclusive scan claims and hidden
  quantities, Realtime isolation, preservation of old Store/branch visibility,
  independent preparation/scanning completion, Store-only export and inactive
  scanner rejection. No real account or order was used by the fixture.
- Scoped mobile and web analysis passed. Post-commit reads verified an existing
  Store profile and normal API guard behavior. Real HTTPS reads returned 200 for
  the existing branches API and the new profile RPC using the configured trusted
  automation credentials; these were read-only, not a real scanner sign-in test.

MCP database/advisor access was unavailable for this account. Installation used
the existing guarded direct database connection with atomic migration history,
rollback definitions and before/after assertions. No advisor success is claimed.
Evidence: `outputs/store_scanner_role_20261214/`.

Backend is active. Web/mobile client changes are local source changes: no Git
push, website publication, APK/Release build or app-store publication was requested
or performed for this role. Publish/update those clients before assigning this role
to users of an older client that does not recognize scanner-only entry.
