# VPJEWELTECH — Final Security & Sync Fix Implementation Report

- **Date:** 2026-12-23
- **Status:** **STAGED FOR REVIEW — `0004_sync_integrity_hardening.sql` NOT YET APPLIED TO LIVE SUPABASE**
- **Restrictions Honored:**
  - `0001_initial_schema.sql` and `0003_sync_rpc_tenant_guard.sql` were **not** modified.
  - `0004_sync_integrity_hardening.sql` was **not** executed against live **VPJEWELTECH** (`bfgfhlqucjtrafifycfb`).
  - Only a read-only row-count query was run on live Supabase (confirmed **0 rows** in all 32 `public` tables — zero orphaned or cross-business references exist today).
  - No production data or pending outbox mutations were deleted, reset, or silently discarded.

---

## Overall Readiness Status: **FAIL (Pending Review, Live Application & 2-Account Test)**

| Component | Implementation Status | Verification Status |
|---|---|---|
| **H-02:** Immutable snapshot update handling | Implemented in `0004` | **NOT YET RUN** (awaiting review & apply of `0004`) |
| **H-01:** Composite `(business_id, id)` FKs + `rate_rules.scope_id` check | Implemented in `0004` | **NOT YET RUN** (awaiting review & apply of `0004`) |
| **M-01 / Part C:** `business_settings` owner/manager RBAC (RPC + UI) | Implemented in `0004` + Flutter | **Flutter UI: PASS** (2 widget tests); **SQL RPC: NOT YET RUN** |
| **M-02 / M-03:** Revoke `customers` `INSERT` & `REFERENCES/TRIGGER/TRUNCATE` | Implemented in `0004` | **NOT YET RUN** (awaiting review & apply of `0004`) |
| **M-04:** Mutable stale `'insert'` conflict guard | Implemented in `0004` | **NOT YET RUN** (awaiting review & apply of `0004`) |
| **L-01:** Concurrency-safe idempotency (`pg_advisory_xact_lock`) | Implemented in `0004` | **NOT YET RUN** (requires two parallel DB sessions after apply) |
| **M-05:** Stuck `'in_flight'` outbox crash recovery | Implemented in Flutter | **PASS** (automated SQLite + `SyncEngine` test) |
| **L-02:** Deterministic keyset pull pagination (>500 tied timestamps) | Implemented in Flutter | **PASS** (1,205-row identical-timestamp test + resume tie test) |
| Live 2-account authenticated Flutter sync | Ready to test after `0004` | **NOT YET RUN** |

---

## Backups Created Before Editing
Saved under `C:\Users\Vrushank\.gemini\antigravity\brain\e7e9f607-54fc-4c28-9b43-cba3a89cec8c\scratch\backups\`:
- `sync_engine.dart`
- `supabase_sync_transport.dart`
- `sync_transport.dart`
- `sync_providers.dart`
- `settings_screen.dart`

---

## Deliverables Created / Modified

### 1. New SQL Migration (Prepared — NOT Applied)
- **[supabase/migrations/0004_sync_integrity_hardening.sql](file:///d:/PVJwellTech-master/supabase/migrations/0004_sync_integrity_hardening.sql)**
  - **Pre-flight check (Section 1):** Checks all 48 FK relationships for orphaned or cross-business references and aborts cleanly with an exception without deleting or reassigning data.
  - **Composite `UNIQUE (business_id, id)` (Section 2):** Added on all 15 parent tables (`customers`, `product_categories`, `products`, `orders`, `order_items`, `production_batches`, `invoices`, `invoice_items`, `payments`, `returns`, `rate_locks`, `fine_silver_deposits`, `fine_silver_movements`, `ledger_entries`, `stock_movements`).
  - **Composite FKs (Section 3):** Replaces all **45** existing single-column FKs and adds **3** new composite FKs for previously unconstrained typed UUID columns (`fine_silver_allocations.invoice_id`, `fine_silver_allocations.linked_payment_id`, `orders.rate_lock_id`) — **48 composite FKs total**. Postgres default `MATCH SIMPLE` preserves `NULL` support for optional columns.
  - **RPC hardening (Section 4 — `public.apply_sync_mutation`):**
    - Preserves exact signature, parameter names, entity allowlist, and JSON response contract.
    - **H-01 (`rate_rules.scope_id`):** Validates `'category'`, `'product'`, `'customer'`, and `'customer_product'` (`customerId:productId`) belong to `p_business_id`.
    - **M-01 (`business_settings`):** Enforces `public.has_business_role(p_business_id, ARRAY['owner', 'manager'])`.
    - **L-01 (Concurrency-safe idempotency):** Calls `pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_idempotency_key, 0))` before checking `processed_idempotency_keys`, keeping cross-tenant collisions rejected without leaking `response_json`.
    - **H-02 (Immutable snapshots):** Non-final statuses (`draft` invoices, `available` / `partially_used` rate locks, `partially_used` fine silver deposits) execute a real version-checked `UPDATE` (excluding PK, `business_id`, `server_updated_at`). Final statuses (`issued`, `confirmed`, `active`, `fully_used`, `cancelled`) and status-less tables (`invoice_items`, `fine_silver_allocations`) explicitly return `conflict / immutable_snapshot_cannot_be_overwritten`. Existing rows with `operation = 'insert'` return `{"status": "synced", "note": "already_exists_immutable"}`. Never returns `synced` for a no-op `update`.
    - **M-04 (Stale mutable `'insert'`):** Blocks `operation = 'insert'` when `v_server_row IS NOT NULL AND v_server_ver > v_local_ver` while keeping same-version `v1` bootstrap upserts idempotent.
  - **Privilege cleanup (Section 5):**
    - `REVOKE INSERT ON TABLE public.customers FROM authenticated;` (**M-02**)
    - `REVOKE REFERENCES, TRIGGER, TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;` (**M-03**)
    - Re-asserts `REVOKE EXECUTE ... FROM PUBLIC, anon` and `GRANT EXECUTE ... TO authenticated` on `public.apply_sync_mutation`.

### 2. SQL Verification Script (Prepared — NOT Executed)
- **[supabase/tests/verify_0004_hardening.sql](file:///d:/PVJwellTech-master/supabase/tests/verify_0004_hardening.sql)**
  - Runs inside `BEGIN; ... ROLLBACK;` with 4 synthetic users (`Owner A`, `Owner B`, `Manager A`, `Employee A`).
  - Covers H-01 cross-business FKs (`orders.customer_id`, `orders.rate_lock_id`, `fine_silver_allocations.invoice_id`, `rate_rules.scope_id`), H-02 draft invoice update + issued protection + rate lock cancellation, M-04 stale insert conflict, M-02 direct `customers` `INSERT` revoked, M-01 manager allowed / employee rejected on `business_settings`, and M-03 `TRUNCATE` revoked.

### 3. Flutter Source Files Updated
- **[lib/core/sync/sync_engine.dart](file:///d:/PVJwellTech-master/lib/core/sync/sync_engine.dart)**
  - Added `recoverStuckInFlightMutations(String businessId)` (lines 279-297) resetting `'in_flight'` rows to `'pending'` without discarding payloads or altering `idempotency_key`.
  - Called at the start of `syncBusiness()` right after probe success (lines 139-142).
- **[lib/core/sync/supabase_sync_transport.dart](file:///d:/PVJwellTech-master/lib/core/sync/supabase_sync_transport.dart)**
  - Added `SyncPageFetcher` typedef, configurable `pageSize = 500`, and `SupabaseSyncTransport.withPageFetcher(...)` constructor for unit testing (lines 7-45).
  - Replaced single `.gt(...).limit(500)` pull with deterministic keyset pagination loop ordered by `(server_updated_at ASC, <pkCol> ASC)` (lines 135-235). Uses `.gte` on initial resume from persisted cursor + `seenIds` deduplication so timestamp ties are never skipped. `SyncTransport.pullChanges(...)` signature is unchanged.
- **[lib/core/sync/sync_providers.dart](file:///d:/PVJwellTech-master/lib/core/sync/sync_providers.dart)**
  - Added `activeBusinessRoleProvider` (lines 53-81): returns `BusinessRole.owner` in local-only mode / pre-bootstrap, reads cloud `business_members.role` when signed in, and fails closed to `BusinessRole.employee` on lookup error.
- **[lib/features/settings/presentation/settings_screen.dart](file:///d:/PVJwellTech-master/lib/features/settings/presentation/settings_screen.dart)**
  - Guards `_save()` against non-`owner`/`manager` roles (lines 201-212), displays a read-only banner (lines 328-344), and disables the **Save Settings** button when `!role.canManageSettings` (line 1024).

### 4. New Automated Flutter Tests
- **[test/features/phase7_sync_hardening_test.dart](file:///d:/PVJwellTech-master/test/features/phase7_sync_hardening_test.dart)**
  - **M-05 test:** Simulates two rows stuck in `'in_flight'` after a crash (one already committed on server, one uncommitted). Confirms both recover in FIFO order, return `duplicateCount = 1` and `pushedCount = 1`, zero failures, zero duplicates, and all outbox/customer rows end as `'synced'`.
  - **L-02 test:** Pulls **1,205 records** all sharing the exact same `server_updated_at` timestamp (`pageSize = 500`, 3 pages). Confirms all 1,205 unique records are returned with zero skips, zero duplicates, and SQLite boolean normalization applied. Also verifies resuming from the shared boundary timestamp returns all 1,205 unique records.
  - **Part C widget tests:** Confirms `Employee` sees the read-only banner with **Save Settings** disabled, and `Manager` has **Save Settings** enabled.

---

## Automated Verification Results (Actually Run)

1. **`flutter analyze --no-pub`** across all 5 modified/new Dart files:
   - Result: **PASS** — `No issues found! (ran in 7.0s)`
2. **`flutter test --no-pub test/features/phase7_sync_test.dart test/features/phase7_widget_test.dart test/features/phase7_sync_hardening_test.dart`**:
   - Result: **PASS** — `14 / 14 All tests passed!`
   - Covers: `SupabaseConfig` safety, legacy `business_members` skip, v6→v7 migration, `OFF-02`–`OFF-07`, `SEC-05`, parent-before-child FIFO + backfill, `AppShell` badges, `SettingsScreen` local mode, `AuthScreen` local mode, `SyncConflictsScreen`, **M-05** crash recovery, **L-02** 1,205-row identical-timestamp keyset pagination, and **Part C** employee/manager settings UI.

### Tests **NOT** Yet Run (Because `0004` Must Not Be Applied Yet)
- `supabase/tests/verify_0004_hardening.sql` (H-01, H-02, M-01, M-02, M-03, M-04).
- Two-session parallel concurrency test for `L-01` `pg_advisory_xact_lock`.
- Full 28-entity insert/update suite **against `0004`**.
- Live two-account authenticated Flutter sync test.

---

## Remaining Risks & Next Steps
1. **Review & apply `0004_sync_integrity_hardening.sql`** in a maintenance window (with DB backup), then run `supabase/tests/verify_0004_hardening.sql` and a 28-entity insert/update check.
2. **Test true concurrent idempotency (`L-01`)** using two parallel `psql` sessions calling `apply_sync_mutation` with the same `idempotency_key` (confirming one returns `synced` and the second waits on the advisory lock and returns `duplicate_ignored`).
3. **Unconstrained polymorphic text columns:** `audit_logs.entity_id`, `fine_silver_movements.source_id`, `ledger_entries.source_id`, and `stock_movements.source_id` remain polymorphic `text` pointers, and `audit_logs.actor_profile_id` stays unconstrained so historical local-only offline UUIDs remain syncable.
4. **Global `UNIQUE (idempotency_key)`** on 8 domain tables and `processed_idempotency_keys` (low risk with UUIDv4 keys; consider `(business_id, idempotency_key)` if predictable client keys are ever introduced).
5. **Two-account live Flutter verification:** Run `flutter run --dart-define-from-file=.env` with two separate Auth accounts/businesses before putting real customer or financial data in the cloud.
