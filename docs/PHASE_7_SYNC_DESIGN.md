# Phase 7 — Supabase Authentication, Multi-Business Cloud Sync & Conflict Resolution Design

> **Status:** Design & Local Implementation Complete • **Real Cloud Testing:** Pending User Supabase Project Setup
> **Core Rule:** SQLite remains the immediate offline-first source of truth. Cloud sync is optional and never blocks local work.

---

## 1. Existing Local Architecture Audit (V1–V7)

| Area | Current State | Identified Gap Addressed in Phase 7 |
| --- | --- | --- |
| Primary Keys | Client-generated UUID v4 across all business-owned tables | Ready for offline sync without ID collisions |
| Tenant Key | `business_id NOT NULL` + `UNIQUE (business_id, id)` + composite FKs | Ready for PostgreSQL RLS & tenant isolation |
| Append-Only Tables | `audit_logs`, `ledger_entries`, `stock_movements`, `payment_allocations`, `fine_silver_movements`, `order_status_history` | Triggers already allow `sync_status` & `server_updated_at` updates without touching business columns |
| Frozen Snapshots | Confirmed `orders`, completed `production_batches`, finalized `invoices`, `credit_notes`, `fine_silver_deposits` | Never silently overwritten by sync; conflicts go to `sync_conflicts` |
| `sync_outbox` (`V1`) | Has `id`, `business_id`, `entity_type`, `entity_id`, `operation`, `payload_json`, `idempotency_key`, `status`, `attempt_count`, `next_retry_at`, `last_error` | Extended in `MigrationV8` with `schema_version`, `error_kind` (`temporary`/`permanent`/`conflict`), and `base_row_version` |
| Pull Cursor | Not present in `V1`–`V7` | Added `sync_cursors` table in `MigrationV8` with `(last_server_updated_at, last_entity_id)` tie-breaker |
| Viewer Role | `BusinessRole` has `platform_admin`, `owner`, `manager`, `employee` | Documented & added `viewer` (read-only) in PostgreSQL schema and Flutter role mapping (`employee` = Staff) |
| Session Storage | No auth yet | Added `flutter_secure_storage`-backed Supabase session storage adapter (never ordinary `app_settings`) |

---

## 2. Offline-First Sync Architecture

```text
Flutter UI (Windows / Android)
  ↓
Riverpod Providers
  ↓
Repository Layer (local SQLite write + sync_outbox row in ONE transaction)
  ↓
Local SQLite Database (immediate source of truth; works 100% offline)
  ↓
SyncEngine (serialized mutex; never runs two sync passes simultaneously)
  ├─ Push Phase: Upload pending/retryable outbox batches -> RPC `apply_sync_operation`
  └─ Pull Phase: Fetch cursor-ordered changes per entity -> apply locally WITHOUT re-enqueuing outbox
  ↓
Supabase PostgreSQL + RLS (optional cloud backend; NOT a guaranteed backup)
```

---

## 3. Authentication & Multi-Business Membership Flow

- **Configuration:** `--dart-define=SUPABASE_URL=...` and `--dart-define=SUPABASE_ANON_KEY=...`. If omitted, the app runs seamlessly in **Local-Only Mode**.
- **Forbidden:** Never include a `service_role` key, database password, or hardcoded credentials in Flutter code or committed `.env` files.
- **Session Persistence:** Stored in OS secure storage via `flutter_secure_storage` (Windows Credential Manager / Android Keystore).
- **Safe Logout / Account Switching:** Logging out clears the cloud session token ONLY. It **never deletes local business records**.
- **Multi-Business Membership (`business_members`):**
  - `owner`: Full business management, settings, membership/invitations, negative-stock override, invoice cancellation, backup restore.
  - `manager`: Operational management (customers, products, orders, rates, manufacturing, billing, payments, returns). Cannot promote self/others to owner or delete business.
  - `employee` (**Staff**): Create drafts, customers, orders, stock entries within policy; cannot override negative stock, cancel finalized invoices, or manage business settings/members.
  - `viewer`: Strictly **read-only** (`SELECT` only under RLS; all writes denied on the server).

---

## 4. Upload (Outbox), Idempotency & Retry Strategy

- **Dependency Ordering:** Push events ordered by table priority:
  1. `businesses`, `business_settings`, `business_members`, `registered_devices`, `document_sequences`
  2. `customers`, `product_categories`, `products`, `silver_rates`, `rate_locks`
  3. `orders`, `order_items`, `order_status_history`
  4. `stock_items`, `production_batches`, `production_inputs`, `production_outputs`, `packing_records`
  5. `invoices`, `invoice_items`, `payments`, `payment_allocations`, `credit_notes`, `credit_note_items`
  6. `sales_returns`, `sales_return_items`, `fine_silver_deposits`, `fine_silver_movements`
  7. `ledger_entries`, `stock_movements`, `audit_logs`
- **Idempotency:** Every outbox event carries a unique `idempotency_key` (UUID). Server RPC `apply_sync_operation` records every processed key in `processed_sync_operations` with a `UNIQUE` constraint — duplicate uploads return `ACK (duplicate)` without duplicating rows.
- **Error Classification & Backoff:**
  - **Temporary** (offline, timeout, 5xx, 429 rate-limit): `next_retry_at = now + min(2^attempt * 5s, 30m)`. Max 8 automatic retries before marking `failed` (manual retry remains available).
  - **Permanent** (401/403 unauthorized, validation error, invalid membership, schema mismatch): immediately marked `failed` with clear message — never retried infinitely.
  - **Conflict** (version mismatch on mutable entity, attempt to mutate immutable record): stored in `sync_conflicts` (`status = 'open'`) for human review.

---

## 5. Cloud-to-Local Incremental Download (Cursor Strategy)

- Uses composite cursor `(last_server_updated_at, last_entity_id)` per `(business_id, entity_type)` so rows sharing the exact same server timestamp are **never skipped or duplicated**.
- Downloaded rows apply inside a SQLite transaction **without writing to `sync_outbox`** (prevents infinite echo loops).
- Derived balances (`outstanding`, `available stock`, `remaining fine silver`) are **never synced**; they are recomputed locally from append-only ledger/movement tables.

---

## 6. Conflict Resolution Policy by Entity Type

| Entity Group | Sync Policy | Allowed Review Actions |
| --- | --- | --- |
| Mutable master data (`customers`, `products`, `product_categories`, `business_settings`) | Compare `row_version` / `updated_at` | Keep Local (explicit push with bumped version), Accept Cloud, or Leave Unresolved |
| Append-only ledgers (`ledger_entries`, `stock_movements`, `fine_silver_movements`, `payment_allocations`, `audit_logs`, `order_status_history`) | Merge cleanly by unique UUID (never overwrite) | If mismatched duplicate UUID detected → manual review only (never delete!) |
| Immutable financial snapshots (`invoices`, `credit_notes`, `payments`, `rate_locks`, `fine_silver_deposits`, completed `production_batches`) | Never silently overwrite | **Never offer destructive overwrite**; resolve only via reversal/replacement/credit note |

---

## 7. Cloud Sync Is NOT a Backup
- Free-tier Supabase projects may pause after inactivity and have strict storage/retention limits.
- Always keep verified local SQLite backups (**Settings → Local Backup & Restore**, Phase 6).
