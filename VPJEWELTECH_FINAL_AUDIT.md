# VPJEWELTECH Final Security and Sync Audit

- **Date:** 2026-12-23
- **Supabase Project:** `VPJEWELTECH` (`bfgfhlqucjtrafifycfb`, `ap-southeast-1`, Postgres 17)
- **Audit Mode:** Strictly read-only — no existing source files, migrations, permissions, or database rows were modified.
- **Migration Reviewed:** `supabase/migrations/0003_sync_rpc_tenant_guard.sql` (live and matching local file).

---

## Executive Verdict: **FAIL (Not Yet Production-Ready)**

The critical direct cross-tenant write vulnerabilities in `public.apply_sync_mutation(...)` (mismatched `payload.business_id`, `ON CONFLICT (id)` primary-key hijack, and cross-tenant `businesses` overwrite) are **fixed and verified**.

However, **two High-severity issues** and several Medium/Low issues remain unresolved, and end-to-end Flutter sync with two real authenticated accounts has not been tested yet:

| Area | Status | Summary |
|---|---|---|
| RPC `id` / `business_id` tenant guard (`0003`) | **PASS** | Blocks mismatched `business_id`, PK hijack, `business_id` reassignment, and cross-tenant `idempotency_key` disclosure |
| Table `SELECT` & `anon` access | **PASS** | All 31 synced tables grant `SELECT` to `authenticated` only; `processed_idempotency_keys` private; `anon` blocked except `sync_health_probe` |
| Foreign-key tenant isolation (Task 1) | **FAIL (HIGH)** | **45 single-column FKs** reference `(id)` only, **0** composite `(business_id, id)` constraints exist, and **9** `*_id` columns have no FK at all |
| Draft immutable-snapshot updates (Task 5) | **FAIL (HIGH)** | Updating a `draft` `invoice` / `rate_lock` / `fine_silver_deposit` silently skips the write and returns `{"status": "synced"}` |
| `business_settings` role check (Task 2) | **FAIL (MEDIUM)** | Employees can update `business_settings` via RPC despite `BusinessRole.canManageSettings` and RLS `bs_update_mgr` restricting it to `owner`/`manager` |
| Direct table grants (Task 3) | **WARN (MEDIUM)** | Unused `INSERT` grant remains on `customers`; `REFERENCES, TRIGGER, TRUNCATE` remain on `anon`/`authenticated` for all 32 tables |
| Flutter sync compatibility (Task 4) | **WARN (MEDIUM)** | Operations/keys/error handling match contract, but `in_flight` crash recovery is missing and `pullChanges` `.gt()` cursor at `limit(500)` can skip timestamp ties |
| Live 2-account Flutter Auth sync | **NOT TESTED** | Must pass end-to-end with two real signed-in Supabase Auth users before production data |

---

## Summary of Issues by Severity

| ID | Severity | Area | Summary |
|---|---|---|---|
| **H-01** | **HIGH** | Task 1 (Schema / RPC) | 45 single-column cross-table/self-ref FKs and 9 unconstrained `*_id` columns allow a Business A payload to reference Business B UUIDs |
| **H-02** | **HIGH** | Task 5 (`0003` RPC) | Updating a non-final (`draft` / `available` / `partially_used` / `cancelled`) immutable-snapshot row silently drops the update and returns `status: "synced"` |
| **M-01** | **MEDIUM** | Task 2 (RBAC) | `apply_sync_mutation` allows `employee` members to update `business_settings`, conflicting with `BusinessRole.canManageSettings` and RLS policy `bs_update_mgr` |
| **M-02** | **MEDIUM** | Task 3 (Grants) | `authenticated` still has an unused direct `INSERT` grant on `public.customers` |
| **M-03** | **MEDIUM** | Task 3 (Grants) | Baseline `REFERENCES, TRIGGER, TRUNCATE` grants exist for `anon` and `authenticated` on all 32 `public` tables (`TRUNCATE` bypasses RLS if accessed directly via SQL) |
| **M-04** | **MEDIUM** | Task 5 (`0003` RPC) | Mutable-table `operation = 'insert'` skips the version-conflict check when the row already exists in the same business, allowing a stale insert to overwrite a newer version |
| **M-05** | **MEDIUM** | Task 4 (Flutter Sync) | Outbox rows marked `'in_flight'` before `pushMutation()` are never recovered on crash/restart because `syncBusiness()` only queries `status IN ('pending', 'failed')` |
| **L-01** | **LOW** | Task 5 (`0003` RPC) | Idempotency check is read-then-insert without an advisory lock / `ON CONFLICT`, so concurrent identical retries trigger a `23505` rollback instead of `duplicate_ignored` |
| **L-02** | **LOW** | Task 4 (Flutter Sync) | `pullChanges()` uses `.gt('server_updated_at', sinceIso).limit(500)` without a tie-breaker/loop, which can skip rows sharing the exact boundary timestamp |
| **L-03** | **LOW** | Task 1 (Schema) | Global `UNIQUE (idempotency_key)` on `processed_idempotency_keys` and 8 domain tables allows cross-tenant key-squatting DoS on predictable keys |
| **L-04** | **LOW** | Task 2 (Flutter UI) | `BusinessRole.canManageSettings`, `canOverrideStock`, and `canManageMembers` are defined but never enforced in Flutter UI/repositories |
| **L-05** | **LOW** | RLS Hygiene | All 86 policies in `public` use `roles = {public}` instead of `TO authenticated` (mitigated today by table grants denying `anon`) |

---

## Task 1 — Foreign-Key Tenant Isolation (Finding: **H-01**, **L-03**)

### Confirmed Findings (Live Schema `pg_constraint`)
- **Zero** `UNIQUE (business_id, id)` constraints exist on any table in `public`.
- Every tenant table enforces `business_id REFERENCES public.businesses(id)`, which only checks that `child.business_id` is a valid business.
- **45 single-column non-`business_id` foreign keys** across 20 of the 28 sync tables reference only `(id)`. Because `apply_sync_mutation()` validates only the child row's `business_id` and `id` (`0003_sync_rpc_tenant_guard.sql:140-188`), **a Business A member can submit a Business A row referencing a Business B UUID** in any of these columns (Postgres FK checks pass because the target UUID exists):

| Child Table | Foreign-Key Column(s) → Referenced Table (`(id)` only) |
|---|---|
| `credit_notes` | `customer_id → customers`, `invoice_id → invoices`, `return_id → returns` |
| `fine_silver_allocations` | `deposit_id → fine_silver_deposits`, `order_id → orders` |
| `fine_silver_deposits` | `customer_id → customers`, `rate_lock_id → rate_locks` |
| `fine_silver_movements` | `customer_id → customers`, `deposit_id → fine_silver_deposits`, `reversal_of_id → fine_silver_movements` |
| `invoice_items` | `invoice_id → invoices`, `order_item_id → order_items`, `product_id → products` |
| `invoices` | `customer_id → customers`, `order_id → orders` |
| `ledger_entries` | `customer_id → customers`, `reversal_of_id → ledger_entries` |
| `order_items` | `order_id → orders`, `product_id → products` |
| `orders` | `customer_id → customers` |
| `packing_records` | `order_id → orders`, `order_item_id → order_items` |
| `payment_allocations` | `invoice_id → invoices`, `payment_id → payments` |
| `payments` | `customer_id → customers`, `reversal_of_id → payments` |
| `production_batches` | `order_id → orders` |
| `production_inputs` | `batch_id → production_batches`, `product_id → products` |
| `production_outputs` | `batch_id → production_batches`, `order_item_id → order_items`, `product_id → products` |
| `products` | `category_id → product_categories` |
| `rate_locks` | `customer_id → customers` |
| `return_items` | `invoice_item_id → invoice_items`, `product_id → products`, `return_id → returns` |
| `returns` | `customer_id → customers`, `invoice_id → invoices`, `order_id → orders`, `replacement_order_id → orders` |
| `stock_movements` | `customer_id → customers`, `order_id → orders`, `product_id → products`, `reversal_of_id → stock_movements` |

- **9 unconstrained `*_id` columns** across the 28 sync tables have **no FK at all**:
  - `audit_logs.actor_profile_id` (`uuid`), `audit_logs.entity_id` (`text`)
  - `fine_silver_allocations.invoice_id` (`uuid`), `fine_silver_allocations.linked_payment_id` (`uuid`)
  - `fine_silver_movements.source_id` (`text`)
  - `ledger_entries.source_id` (`text`)
  - `orders.rate_lock_id` (`uuid`)
  - `rate_rules.scope_id` (`text`)
  - `stock_movements.source_id` (`text`)
- *(Read-only audit note: no INSERT probe was executed against the live DB for Task 1. Cross-tenant FK acceptance is proven structurally from `pg_constraint` showing single-column `(id)` FKs and the absence of any `(business_id, id)` unique constraints or RPC FK checks.)*

### Recommended SQL Fix (Future Migration `0004_composite_tenant_fks.sql`)
1. Add `UNIQUE (business_id, id)` to every referenced parent table:
   `customers`, `product_categories`, `products`, `orders`, `order_items`, `production_batches`, `invoices`, `invoice_items`, `payments`, `returns`, `rate_locks`, `fine_silver_deposits`, `fine_silver_movements`, `ledger_entries`, `stock_movements`.
2. Replace each of the 45 single-column FKs above with a composite FK `(business_id, <col>) REFERENCES public.<parent>(business_id, id)` (Postgres `MATCH SIMPLE` safely permits `NULL` for optional columns):
   ```sql
   -- Example pattern (repeat for all 15 parent tables and 45 FKs)
   ALTER TABLE public.customers
     ADD CONSTRAINT uq_customers_business_id_id UNIQUE (business_id, id);

   ALTER TABLE public.orders
     DROP CONSTRAINT orders_customer_id_fkey,
     ADD CONSTRAINT orders_business_customer_fkey
       FOREIGN KEY (business_id, customer_id)
       REFERENCES public.customers(business_id, id);
   ```
3. Add composite FKs for the 3 typed UUID columns currently unconstrained:
   - `fine_silver_allocations(business_id, invoice_id) → invoices(business_id, id)`
   - `fine_silver_allocations(business_id, linked_payment_id) → payments(business_id, id)`
   - `orders(business_id, rate_lock_id) → rate_locks(business_id, id)`
4. Validate `rate_rules.scope_id` inside `apply_sync_mutation` when `scope_type` is `'category'`, `'product'`, `'customer'`, or `'customer_product'`. (Polymorphic `source_id`/`entity_id` text columns do not expose target rows via RLS, though validating when resolvable is optional hardening.)
5. **Global `idempotency_key` uniqueness (L-03):** Low risk with UUID keys; optionally scope uniqueness to `(business_id, idempotency_key)` on the 8 domain tables if predictable client keys are ever introduced.

---

## Task 2 — Business Settings Permissions (Findings: **M-01**, **L-04**)

### Confirmed Findings
- **Intended roles:** `lib/shared/models/user_role.dart:12` defines:
  ```dart
  bool get canManageSettings => this == owner || this == manager;
  bool get canOverrideStock => this == owner || this == manager;
  bool get canManageMembers => this == owner;
  ```
- **RLS policy matches intent:** `public.business_settings` policy `bs_update_mgr` restricts direct `UPDATE` to `has_business_role(business_id, ARRAY['owner', 'manager'])`.
- **RPC mismatch (`0003_sync_rpc_tenant_guard.sql:124-138`):** For `business_settings`, `apply_sync_mutation()` checks only `is_business_member(p_business_id)` (line 75), so an active **`employee`** can modify `business_settings` via the RPC.
- **Flutter UI & repository:** `lib/features/settings/presentation/settings_screen.dart:200-264` and `lib/features/business_setup/data/sqlite_business_repository.dart:279-336` do not check `BusinessRole.canManageSettings` (in fact, `canManageSettings`, `canOverrideStock`, and `canManageMembers` have zero callers outside `user_role.dart` today because the local app runs in single-owner mode).

### Recommended Smallest Safe Change
In `public.apply_sync_mutation`, inside the `ELSIF p_entity_type = 'business_settings'` branch (`0003_sync_rpc_tenant_guard.sql:124-138`), add:
```sql
IF NOT public.has_business_role(p_business_id, ARRAY['owner', 'manager']) THEN
  RAISE EXCEPTION 'Owner or manager role required to modify business settings for %', p_business_id;
END IF;
```
- **Compatibility impact:** None for `owner` or `manager` accounts (both `bootstrap_business` and cloud owners hold `'owner'`). Employees attempting to change GST, prefixes, rounding, or negative-stock overrides via sync will be rejected.

---

## Task 3 — Direct Table Permissions (Findings: **M-02**, **M-03**, **L-05**)

### Confirmed Live Table Grants (`information_schema.role_table_grants`)
- **30 synced tables** (excl. `customers`, `processed_idempotency_keys`):
  - `authenticated`: `REFERENCES, SELECT, TRIGGER, TRUNCATE` (no `INSERT`, `UPDATE`, `DELETE`)
  - `anon`: `REFERENCES, TRIGGER, TRUNCATE` (no `SELECT`, `INSERT`, `UPDATE`, `DELETE`)
- **`public.customers`:**
  - `authenticated`: **`INSERT`**, `REFERENCES, SELECT, TRIGGER, TRUNCATE`
  - `anon`: `REFERENCES, TRIGGER, TRUNCATE`
- **`public.processed_idempotency_keys`:**
  - `authenticated`: `REFERENCES, TRIGGER, TRUNCATE` (no `SELECT/INSERT/UPDATE/DELETE`)
  - `anon`: `REFERENCES, TRIGGER, TRUNCATE`

### Impact Analysis for `customers` `INSERT` Grant (M-02)
- Inspected all Supabase calls across `lib/`:
  - `lib/core/sync/supabase_sync_transport.dart:46`: `.rpc('sync_health_probe')`
  - `lib/core/sync/supabase_sync_transport.dart:60-69`: `.rpc('apply_sync_mutation', ...)` (all writes)
  - `lib/core/sync/supabase_sync_transport.dart:111`: `.from(entityType).select().eq(businessCol, businessId)` (all reads)
  - `lib/features/auth/presentation/auth_screen.dart:114-124`: `.rpc('bootstrap_business', ...)`
- **Zero** direct `.insert()`, `.update()`, `.upsert()`, or `.delete()` calls exist anywhere in Flutter.
- Revoking `INSERT` on `public.customers` from `authenticated` has **zero impact** on Flutter.

### Recommended SQL Cleanup (Future Migration)
```sql
REVOKE INSERT ON TABLE public.customers FROM authenticated;
REVOKE REFERENCES, TRIGGER, TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
```
- **Note on `TRUNCATE` (M-03):** `TRUNCATE` is not exposed by PostgREST HTTP API, so it is not remotely exploitable via the publishable key today, but Postgres RLS does **not** apply to `TRUNCATE`. Revoking `REFERENCES, TRIGGER, TRUNCATE` removes unnecessary privilege surface for any direct Postgres connection.
- **Note on policy roles (L-05):** Switching all 86 policies from `roles = {public}` to `TO authenticated` is clean defense-in-depth, though `anon` is already blocked at table-privilege level.

---

## Task 4 — Flutter Sync Compatibility (Findings: **M-05**, **L-02**)

Inspected `supabase_sync_transport.dart`, `sync_engine.dart`, `sync_transport.dart`, `local_mutation_recorder.dart`, `migration_v1.dart`, `business.dart`, `business_settings.dart`, and every `enqueueOutbox()` call site across all 10 SQLite repositories.

| Check | Status | Evidence |
|---|---|---|
| 1. Correct `entityId` for every entity | **PASS** | Every repository passes the row's PK (`id`, or `businessId` for `businesses`/`business_settings`). `sync_engine.dart:111-115` and `supabase_sync_transport.dart:108-109` both map `business_settings → business_id` and `businesses → id` for business scoping. |
| 2. `businesses` & `business_settings` IDs | **PASS** | `sqlite_business_repository.dart:183-200, 253-260, 316-323` use `businessId` / `business.id` / `settings.businessId` for both `businessId` and `entityId`. `BusinessSettings.toMap()` (`business_settings.dart:139-168`) uses `business_id` (no `id` column). `Business.toMap()` (`business.dart:83-102`) uses `id` (no `business_id` column). |
| 3. Operations strictly `'insert'` or `'update'` | **PASS** | Search across all `lib/` and `test/` confirms only `'insert'` and `'update'` are ever enqueued. (`migration_v1.dart:167` permits `'rpc'` locally in SQLite CHECK, though nothing enqueues it.) |
| 4. Payloads contain `id` & `business_id` | **PASS** | All 26 standard tables serialize both `id` and `business_id` via `toMap()` / row maps (including inline map at `sqlite_payment_repository.dart:331-340`). `businesses` carries `id`; `business_settings` carries `business_id`. `supabase_sync_transport.dart:138-154` converts `0/1` booleans and JSON text columns cleanly for Postgres. |
| 5. Idempotency keys stable & unique | **PASS** | `sync_outbox.idempotency_key` is `TEXT NOT NULL UNIQUE` (`migration_v1.dart:168`). Defaults to UUIDv4 (`local_mutation_recorder.dart:38`), deterministic `'audit_$auditId'` (`local_mutation_recorder.dart:82`), deterministic `'backfill_${table}_$id'` (`sync_engine.dart:322`), or the entity's own unique `idempotency_key` (invoices, payments, ledger, stock, fine silver, credit notes). |
| 6. RPC errors never silently mark `synced` | **PASS** | `supabase_sync_transport.dart:72-99` returns `SyncPushResult.failed(...)` on exceptions or unknown status. `sync_engine.dart:187-212` marks `sync_status = 'synced'` **only** on `synced` or `duplicateIgnored`; `failed` enters exponential backoff (`_markOutboxFailed`, lines 409-431) and `conflict` creates a `sync_conflicts` row (`_recordPushConflict`, lines 433-474). |
| Legacy `business_members` queue entry | **PASS** | Handled explicitly at `sync_engine.dart:156-169` — never pushed to `apply_sync_mutation`. |

### Flutter Issues Found
1. **M-05 — Stuck `'in_flight'` outbox rows after crash:**
   - `lib/core/sync/sync_engine.dart:171-176` updates a row to `'in_flight'` before calling `pushMutation(item)`.
   - `lib/core/sync/sync_engine.dart:141-147` queries only `status IN ('pending', 'failed')`.
   - If the app terminates mid-request, that row remains `'in_flight'` indefinitely and is never retried.
   - **Recommended fix:** At the start of `syncBusiness()` (since `_isSyncing` serializes syncs), reset stale `'in_flight'` rows for `businessId` back to `'pending'` (or add a timestamp/timeout check). Because every push carries an `idempotency_key`, retrying an already-applied mutation safely returns `duplicate_ignored`.
2. **L-02 — Pull pagination boundary with `.gt('server_updated_at', sinceIso).limit(500)`:**
   - `lib/core/sync/supabase_sync_transport.dart:111-118` fetches at most 500 rows per sync using a strict `>` cursor. If >500 rows exist and rows #500 and #501 share the exact same `server_updated_at`, row #501 can be skipped permanently.
   - **Recommended fix:** Paginate inside `pullChanges()` using `(server_updated_at, <pkCol>)` keyset ordering or `.gte` + deduplication by PK.

---

## Task 5 — `0003_sync_rpc_tenant_guard.sql` Code Review

Compared `supabase/migrations/0003_sync_rpc_tenant_guard.sql` line-by-line against `0001_initial_schema.sql` and Flutter's `SupabaseSyncTransport`.

| Check | Status | Notes |
|---|---|---|
| Dynamic SQL safety | **PASS** | `p_entity_type` is strictly allowlisted against 28 literal table names (`lines 91-96`) before any `EXECUTE format(...)`. All identifiers use `%I`; all values use bound parameters (`$1`, `$2`). |
| Cross-tenant conflict data leakage | **PASS** | Step 7 (`lines 179-188`) verifies existing row ownership **before** Step 8 loads `v_server_row` or returns `server_payload`. Step 6 (`lines 161-176`) verifies `processed_idempotency_keys.business_id = p_business_id` before returning `previous`. |
| Sync contract compatibility | **PASS** | Same function name, parameter names/types, 28 entity names, and JSON response shape (`status`, `entity_type`, `entity_id`, `note`, `reason`, `server_payload`, `idempotency_key`, `previous`). Only intentional tightening: `p_operation IN ('insert','update')`, `businesses` owner-only, `business_id` excluded from `DO UPDATE SET`, `search_path = pg_catalog, public`. |
| **H-02:** Draft immutable-snapshot update bug | **FAIL** | In `lines 207-227` (inherited from `0001_initial_schema.sql:1018-1031`), if an `invoices`, `rate_locks`, `fine_silver_deposits`, or `credit_notes` row already exists with a non-final status (e.g., `draft` invoice, `available` rate lock, `partially_used` deposit) and Flutter sends `operation = 'update'` (e.g., `sqlite_invoice_repository.dart:650-656, 746-752, 964-970`, `sqlite_silver_rate_repository.dart:517-523`), `v_server_row IS NOT NULL` skips the `INSERT` and **returns `{"status": "synced"}` without updating the row!** |
| **M-04:** Mutable `'insert'` bypasses version check | **WARN** | `line 244` checks `IF p_operation = 'update' AND v_server_row IS NOT NULL AND v_server_ver >= v_local_ver`. If a row already exists and a client sends `operation = 'insert'` with an older `version`, it overwrites the newer server row (`ON CONFLICT DO UPDATE`). |
| **L-01:** Idempotency race condition | **WARN** | `lines 161-176` (`SELECT`) and `lines 267-271` (`INSERT`) have no transaction lock (`pg_advisory_xact_lock(hashtext(p_idempotency_key))`) or `ON CONFLICT` handler. Concurrent identical retries cannot duplicate data (PK prevents it), but the losing transaction fails with `23505` instead of returning `duplicate_ignored`. |
| Missing `business_settings` role check | **WARN (M-01)** | Covered under Task 2 above. |
| Missing FK tenant validation | **FAIL (H-01)** | Covered under Task 1 above. |

### Recommended Fix for H-02 & M-04 (Future Migration)
- **H-02 (`immutable_snapshot_tables`):** On `v_server_row IS NOT NULL` when `status` is **not** final (`draft`, `available`, `partially_used`), perform the same version-checked `UPDATE` (excluding `v_pk_col`, `business_id`, `server_updated_at`) instead of silently skipping. Only return `immutable_snapshot_cannot_be_overwritten` when `status` is already final (`issued`, `confirmed`, `active`, `fully_used`, `cancelled`).
- **M-04 (mutable tables):** Change `line 244` condition from `p_operation = 'update' AND v_server_row IS NOT NULL AND v_server_ver >= v_local_ver` to check version conflicts whenever `v_server_row IS NOT NULL AND v_server_ver >= v_local_ver` (except same-version initial `businesses`/`business_settings` bootstrap idempotency where `v_local_ver = 1` and content matches — or keep `bootstrap_business` handling initial creation and let sync send `version = 2` on changes).
- **L-01 (idempotency concurrency):** Add `PERFORM pg_advisory_xact_lock(hashtextextended(p_idempotency_key, 0));` immediately before Step 6's `SELECT` on `processed_idempotency_keys`.

---

## Production Readiness Checklist (to move from FAIL → PASS)

1. **Apply `0004` migration** fixing:
   - **H-01:** Add `UNIQUE (business_id, id)` on all 15 parent tables and replace all 45 single-column FKs + 3 typed unconstrained UUID columns (`fine_silver_allocations.invoice_id`, `fine_silver_allocations.linked_payment_id`, `orders.rate_lock_id`) with composite `(business_id, ...)` FKs.
   - **H-02:** Allow version-checked updates on non-final immutable-snapshot rows (e.g., `draft` invoices, `available` rate locks) instead of silently returning `synced`.
   - **M-01:** Restrict `business_settings` mutations in `apply_sync_mutation` to `owner`/`manager`.
   - **M-02 / M-03:** `REVOKE INSERT ON public.customers FROM authenticated;` and `REVOKE REFERENCES, TRIGGER, TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;`.
   - **M-04 / L-01:** Add advisory lock for idempotency concurrency and review `operation = 'insert'` conflict handling on existing mutable rows.
2. **Flutter sync fixes:**
   - **M-05:** Recover stale `'in_flight'` rows on `syncBusiness()` startup.
   - **L-02:** Add keyset/tie-breaker pagination to `SupabaseSyncTransport.pullChanges()`.
3. **End-to-end verification:**
   - Test `flutter run --dart-define-from-file=.env` with **two real Supabase Auth accounts** belonging to two different businesses (push, pull, draft invoice update, conflict resolution, and cross-tenant FK rejection).
