# Architecture Design — Silver Wholesale Manufacturing Management System

> **Status:** Phase 1–8 Implemented (Offline-First & Hardened; Real Live Supabase Cloud RLS Testing & Commercial Signing/CA Validation Pending)
> **Source of Truth:** [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md)
> **Platforms:** Windows desktop & Android (single Flutter/Dart codebase)
> **Cost Constraint:** Free / open-source tooling and free service tiers only

---

## 0. Implementation Progress Note (Phase 2)
- **Implemented:** Customer Management (list/search/filter/sort, add/edit with duplicate mobile/GSTIN warnings, detail screen with live `ledger_entries` tab and honest planned tabs, append-only opening balance reversal), Product & Category Management (CRUD, normalized SKU/category uniqueness, `TouchX100` & `WeightMg` precision, category filter, safe deactivation), and Editable Business Settings (profile + local logo file copy via `file_picker`, invoice preferences preserving device-prefixed numbering, silver markup preview, separate fine-silver defaults + reference check, making-charge & wastage defaults).
- **Navigation note:** A **Products** destination was added alongside the original 14 navigation modules so silver products and categories are directly accessible; **Suppliers** remains deferred from main navigation (`OQ-TECH-04`).
- **Phase 3 Implemented:** Luxury ivory/navy/champagne-gold design system, Silver Rate Management (manual entry, immutable history, stale indicator, separate fine-silver valuation, `SilverRateProvider` interface with `ManualOnlyRateProvider` default — no scraping/fake APIs), and Wholesale Order Management (`draft`/`confirmed`/`cancelled` lifecycle, multi-product pricing, transactional order numbering + `RLK-ORD-...` rate locks, critical snapshot immutability triggers). See [COLLEGE_PROJECT_EXPLANATION.md](COLLEGE_PROJECT_EXPLANATION.md).
- **Phase 4 Implemented:** Manufacturing Management (confirmed-order or stock batches via `DocumentType.batch`, `ManufacturingCalculator` gross/fine reconciliation keeping unexplained differences visible, classify loss/adjustment dialog, cancel with reason, atomic `completeBatch`, completed-batch immutability trigger), Inventory Management (append-only `stock_movements` across `raw_silver`/`wip`/`finished_goods`/`recoverable_scrap`, balances derived from `SUM` of movements, owner-only negative-stock override with audit reason, scrap reuse), and Packing Management (internal partial/full allocations `PK-<batchNumber>-<seq>` with status updates; never modifies physical stock; no courier/LR/delivery features).
- **Phase 5 Implemented:** Billing & Invoicing (`invoices`, `invoice_items`, draft → finalized sequential numbering via `document_sequences`, frozen `document_snapshot_json`, GST `CGST+SGST`/`IGST` & Non-GST invoices), PDF generation/preview/Windows print/Android native share (`pdf` + `printing` packages, reading strictly from frozen snapshot), Payments & Append-Only Allocations (`payments`, `payment_allocations` never posting extra ledger rows), Customer Dues dashboard (`Clear`/`Due`/`Overdue`/`Advance` derived from `ledger_entries` + invoice-level ageing), live Invoices & Payments tabs on `CustomerDetailScreen`, and financial-only Credit Notes (`credit_notes` never altering `stock_movements`).
- **Phase 6 Implemented:** Sales Returns & Inspection (`sales_returns`, `sales_return_items`, stock moves ONLY on confirmed `restock`/`scrap`, separate from financial credit notes), Customer Fine Silver Metal Accounts (`fine_silver_deposits`, append-only `fine_silver_movements`, explicit `customer_owned` vs `outright_purchase` ownership, declared vs tested touch, `FINE-03 = ₹135,975.00`, rate locks, live **Customer Detail → Fine Silver** tab), **direct Manufacturing Batch UI picker** for customer-owned fine silver lots (Migration `v7`, consuming via `fine_silver_movements` only — never mixing into business `stock_movements`), 10 SQLite Reports with CSV & PDF export, and Safe Local Backup/Restore (`VACUUM INTO`, header/integrity/foreign-key/schema checks, safety backup before restore).
- **Phase 7 Implemented (Local & SQL Artifacts):** `SupabaseConfig` (`--dart-define`, blocks `service_role`), `SecureSupabaseStorage` (`flutter_secure_storage`), `CloudAuthController` (Local-Only fallback, login/register/reset/logout without erasing local data), Migration `v8` (`sync_outbox` error_kind/schema_version/base_row_version + `sync_cursors`), `SyncEngine` (dependency-ordered push, idempotency keys, exponential backoff retry, tie-breaker pull cursor, conflict review UI blocking immutable overwrites), and Supabase SQL migrations + RLS script (`supabase/migrations/`, `supabase/tests/rls_isolation_test.sql`). See [PHASE_7_SYNC_DESIGN.md](PHASE_7_SYNC_DESIGN.md) & [RLS_SECURITY_TESTING.md](RLS_SECURITY_TESTING.md).
- **Phase 8 Implemented:** Live SQLite-derived `DashboardScreen` (period presets, stale-rate banner, sync count, recent orders/invoices/payments, strictly separating rupee dues from customer-owned fine silver), live `CustomerDetailScreen → Orders` tab, `StatementPdfService` (Customer Statement PDF + Fine-Silver Deposit Receipt PDF using Helvetica-safe `Rs.`), upgraded `BackupService` (`crypto` SHA-256 sidecar manifests, daily app-startup auto-backup retaining last `7` auto backups while preserving manual & safety backups, tamper rejection, safe `AppDatabase.reopen()` + provider invalidation with recovery fallback), reports & composite index audit, and Phase 8 docs ([BACKUP_AND_RECOVERY.md](BACKUP_AND_RECOVERY.md), [RELEASE_AND_PACKAGING.md](RELEASE_AND_PACKAGING.md), [UAT_CHECKLIST.md](UAT_CHECKLIST.md)).
- **Pending User Action:** Real live Supabase project creation + running two-user RLS & cloud sync verification tests (`OQ-P7-01`), CA GST verification (`OQ-P5-03`), and private Android release keystore configuration before commercial distribution. Cloud sync is NOT a guaranteed backup service.

---

## 1. High-Level Business Workflow

```mermaid
flowchart LR
    C["Customer (Wholesale Buyer)"] --> O["Customer Order"]
    O --> M["Manufacturing / Karkhana"]
    O --> S["Stock Allocation"]
    M --> I["Inventory Movements (Raw / WIP / Finished / Scrap)"]
    S --> I
    I --> P["Packing / Ready Status"]
    P --> B["Billing (Immutable Snapshot + PDF)"]
    B --> PAY["Payments & Customer Ledger"]
    B --> R["Returns & Replacements (Inspection -> Outcome)"]
    R --> I
    R --> CN["Credit Note / Ledger Adjustment"]
    FS["Fine Silver Deposits & Lots (Separate Metal Account)"] -.->|"Explicit Settlement Only"| PAY
    SR["Silver Rates & Rate Locks"] -.-> O
    SR -.-> B
    SR -.-> FS
```

**Explicit Out-of-Scope Boundaries:**
- No retail jewellery-shop POS or generic ERP modules.
- No delivery tracking, transporter management, LR tracking, route planning, GPS, or courier integrations.
- No WhatsApp Business API or claims of automated WhatsApp delivery (native share sheet PDF sharing only).
- No web scraping for silver rates; manual entry works offline with a pluggable provider interface.
- No paid APIs or paid subscriptions during MVP development.

---

## 2. Application Architecture (Feature-First + Repository Pattern)

```text
lib/
  main.dart
  app/
    app.dart                  # MaterialApp.router, theme, locale, global listeners
    router/                   # GoRouter routes, responsive shell, active-business guard
    theme/                    # Material 3 light/dark themes, spacing, typography
  core/
    database/                 # SQLite initialization (FFI on Windows, native on Android), migrations, tx helper
    sync/                     # Outbox processor, retry/backoff, connectivity probe, conflict manager
    security/                 # Active business/user context, role permission checks, audit logger
    services/                 # PDF generator, native share, Windows print, backup/restore, clock/UUID
    utils/                    # Fixed-precision decimal/int math (money, weight, touch, pct), validators, formatters
    widgets/                  # Responsive scaffold, data table/card list, status chips, sync & stale-rate banners
  features/
    auth/                     # Local dev/demo session + Phase 7 Supabase Auth
    business_setup/           # Multi-business switcher & first-run business setup wizard
    dashboard/                # Derived KPIs, date-range filter, stale rate & sync summary
    customers/                # Wholesale customer CRUD, search, detail tabs, deactivation
    suppliers/                # Supplier master data (scoped minimal support; see OPEN_QUESTIONS.md)
    products/                 # Categories, SKU, weight/qty/touch, negotiated pricing rules
    orders/                   # Orders, status transitions, partial fulfilment/billing links
    manufacturing/            # Karkhana batches, inputs/outputs, scrap/loss reconciliation
    inventory/                # Append-only stock movements, lot/material balances, override audit
    packing/                  # Simple readiness & packet/box count (no logistics)
    billing/                  # GST/non-GST invoices, immutable snapshots, numbering, PDF/print/share
    returns/                  # Invoice-linked returns, inspection, outcomes, replacement link, credit notes
    fine_silver/              # Deposit lots, touch conversion, rate locks, lot allocations, metal ledger & PDF
    silver_rates/             # Manual rate entry, provider interface, stale badge, markup rules, locks
    payments/                 # Receipts, multi-invoice allocation, unallocated advances
    ledger/                   # Customer Dues / Outstanding page, ageing, append-only ledger, statements
    reports/                  # Derived reports & PDF/CSV export
    settings/                 # Business profile, defaults (markup, rounding, GST, terms), backup/restore, sync config
  shared/
    models/                   # Shared value objects (Money, Weight, Touch, Percentage, SyncStatus, Result)
    repositories/             # Abstract repository interfaces shared across layers
```

### Layering Inside Each Feature

```text
features/<feature>/
  presentation/   # Screens, widgets, form controllers (NO SQL, NO Supabase imports)
  application/    # Riverpod Notifiers/Providers, use cases, validation orchestration
  domain/         # Entities, pure business calculation rules (unit-testable without DB/UI)
  data/           # Repository implementations, SQLite DAOs, DTO mappers
```

**Architecture Invariants:**
1. Widgets never run SQL queries or call Supabase directly.
2. Core business calculations (markup, fine weight, deduction, manufacturing reconciliation, GST/invoice totals, ledger balance) live in pure Dart `domain/` or `core/utils/` classes using integer/fixed-precision math.
3. Related multi-table writes execute inside a single SQLite transaction (`BEGIN ... COMMIT / ROLLBACK`), writing both the domain record, append-only ledger/stock movement(s), audit log, and `sync_outbox` entry atomically.
4. Every repository method requires an explicit `businessId` (taken from active business context) and filters all queries by `business_id`.
5. No floating-point (`double`/`REAL`) storage or arithmetic for money, weights, purity/touch, or percentages.

---

## 3. Offline-First Data Flow & Synchronization Design

```mermaid
flowchart TB
    UI["Flutter UI (Windows / Android)"]
    APP["Riverpod Application Layer & Domain Logic"]
    REPO["Repository Interfaces"]
    SQL["Local SQLite Database (Source of Truth on Device)"]
    OUT["sync_outbox Table (Pending Queue)"]
    CONF["sync_conflicts Table (Manual Review)"]
    SYNC["Sync Service (Backoff, Idempotency, Health Probe)"]
    SUPA["Supabase PostgreSQL + RLS (Optional Cloud)"]

    UI --> APP --> REPO
    REPO -->|"Atomic Transaction"| SQL
    REPO -->|"Same Transaction"| OUT
    OUT --> SYNC
    SYNC -->|"Push w/ idempotency_key"| SUPA
    SUPA -->|"Confirmed ACK"| SYNC
    SYNC -->|"Mark synced / update last_synced_at"| SQL
    SUPA -->|"Conflict / Version Mismatch"| CONF
    SUPA -->|"Pull delta by updated_at / cursor"| SYNC
    SYNC -->|"Safe upsert or queue conflict"| SQL
    CONF --> UI
```

### Outbox & Reliability Rules

| Concern | Design Decision |
| --- | --- |
| Primary Keys | Client-generated UUIDs (`uuid` v4, or v7 if time-ordered sorting is desired — no autoincrement PKs on business tables). |
| Atomic Local Commit | Domain write + append-only movement/ledger + `audit_logs` + `sync_outbox` row are inserted in one SQLite transaction. |
| Idempotency | Every outbox row carries a unique `idempotency_key` (UUID). Supabase upserts / RPCs deduplicate by `idempotency_key` so retries never duplicate bills, payments, or stock movements. |
| Retry & Backoff | Failed items increment `attempt_count`, record `last_error`, and schedule `next_retry_at = now + min(2^attempt * 5s, 30m)` with jitter. |
| Sync Status | Records carry `sync_status`: `pending`, `syncing`, `synced`, `failed`, `conflict`. Never set to `synced` until the server returns an explicit success acknowledgement. |
| Connectivity Detection | `connectivity_plus` is only a hint to trigger a sync attempt early. Actual availability is verified by a lightweight request/timeout against Supabase. If unreachable or project is paused, the app stays fully usable offline. |
| Manual Sync & Visibility | UI displays sync badge (`Offline`, `Pending (N)`, `Syncing`, `Synced`, `Failed`, `Conflicts (N)`), `last_successful_sync_at`, and a manual **Sync now** button. |
| Pull & Delta Sync | Cursor-based pull per `business_id` using server-assigned `server_updated_at` (never trusting device clock alone). |
| Conflict Policy | **Never blindly last-write-wins for money, stock, or fine silver.** Append-only tables (`stock_movements`, `payments`, `ledger_entries`, `fine_silver_movements`, `rate_locks`) merge cleanly by unique UUID without overwriting. Mutable master/draft records (`customers`, `products`, `orders` in draft) detect version mismatches (`row_version` / `updated_at`) and write a `sync_conflicts` record for human review. Issued invoices and rate locks are immutable — corrections require reversal/credit note records. |
| Multi-Device Invoice Numbering | **Confirmed (`OQ-TECH-01` / `OQ-BIZ-11`):** Device-prefixed series via `document_sequences` as the **sole source of truth** (e.g., `INV-2627-W1-0001` on Windows, `INV-2627-A1-0001` on Android). Each device has a stable UUID (`registered_devices.device_id`) and a unique non-null `device_code` per business. Sequence increments execute inside an immediate SQLite transaction. Independently offline devices **must** be assigned distinct `device_code` values to guarantee zero collisions after sync. |

### Cloud vs Backup Distinction
- Supabase **synchronization is not a backup** (free tier projects may pause after inactivity and have limited backup retention).
- Local manual + configurable automatic SQLite backup/export with integrity verification (checksum + SQLite `PRAGMA integrity_check`) and pre-restore safety backup are required in Phase 8.

---

## 4. Security & Multi-Business Isolation Design

1. **No Secrets in Client:** Never embed a Supabase `service_role` key in Flutter code or assets. Only the public project URL and `anon` key are configured (via `--dart-define` or local untracked config, documented in `.env.example` later).
2. **Local Partitioning & Composite Tenant Keys:** Every business-owned table includes `business_id NOT NULL` and `UNIQUE (business_id, id)`. Relationships between business-owned tables use composite foreign keys `FOREIGN KEY (business_id, <fk_id>) REFERENCES <parent>(business_id, id)` so cross-business links are impossible at the database layer as well as in repositories. Active business selection is stored in `app_settings` and enforced in `ActiveBusinessContext` and every repository query. Switching businesses invalidates cached Riverpod providers so data cannot leak across views.
3. **Authentication Modes:**
   - **Offline / Local Dev Mode (Phases 1–6):** Local owner profile & business stored in SQLite (no internet required). Clearly labelled as local mode in Settings. Plain SQLite is approved for college/MVP; encryption will be revisited before commercial deployment.
   - **Cloud Mode (Phase 7):** Initial cloud linking maps **one local owner profile to one Supabase Auth identity** (`auth.users.id` → `profiles.auth_user_id`), retaining local UUIDs.
4. **Role Foundation:** `roles` enum: `platform_admin` (reserved), `owner`, `manager`, `employee`. Permission helpers gate sensitive operations (negative stock override = **owner only**, issued invoice cancellation, rate override, manufacturing reconciliation edit, backup restore).
5. **Cloud Row Level Security (Phase 7):** All business-owned PostgreSQL tables — plus explicit policies for `businesses`, `profiles`, and `business_members` — enable `ALTER TABLE ... ENABLE ROW LEVEL SECURITY;`. Cross-business reads, inserts, updates, and deletes are denied at the database layer.
6. **Audit Trail:** `audit_logs` is append-only (protected by SQLite UPDATE/DELETE triggers allowing only sync metadata changes on `sync_status` and `server_updated_at`). Records user, business, entity type/ID, action, before/after JSON snapshots (where applicable), reason, device ID, and timestamp.

---

## 5. Numeric Precision & Rounding Policy

> **Rule 12:** Never store money, weights, purity/touch, or percentages as floating-point (`REAL` / `double`).

| Quantity | Storage Type (SQLite / Postgres) | Scale | Example | Max Safe Range (64-bit int) |
| --- | --- | --- | --- | --- |
| Money (INR) | `INTEGER` / `BIGINT` (`*_paise`) | `10^2` (1 ₹ = 100 paise) | ₹1,50,000.00 → `15000000` | ±₹92 trillion |
| Rate per kg | `INTEGER` / `BIGINT` (`*_paise_per_kg`) | `10^2` (1 ₹/kg = 100) | ₹1,53,000/kg → `15300000` | ±₹92 trillion/kg |
| Rate per gram | `INTEGER` / `BIGINT` (`*_micro_inr_per_g`) | `10^6` (1 ₹/g = 1,000,000) | ₹153.00/g → `153000000` | Exact `/ 1000` from `*_paise_per_kg` × `10` |
| Weight | `INTEGER` / `BIGINT` (`*_mg`) | `10^3` (1 g = 1,000 mg; 1 kg = 1,000,000 mg) | 5 kg → `5000000`; 925 g → `925000`; 499.5 g → `499500` | ±9.2 billion kg |
| Touch / Purity (per 1000) | `INTEGER` (`*_touch_x100`) | `10^2` per touch unit (`0..100000`) | 925 → `92500`; 999.5 → `99950` | Exact `0.00` to `1000.00` |
| Percentage (markup, deduction, GST) | `INTEGER` (`*_pct_x10000`) | `10^4` per 1% (`1% = 10000`) | 2% → `20000`; 1.5% → `15000`; 0.125% → `1250` | ±920,000% |
| Item quantity (pieces) | `INTEGER` | `1` (whole units) | 100 pcs → `100` | Standard 64-bit int |

**Intermediate Math:** All multiplications/divisions use Dart `BigInt` before scaling and rounding to prevent integer overflow (e.g., `fine_weight_mg = roundDiv(gross_weight_mg * touch_x100, 100000)`).

**Rounding Policy (confirmed default; configurable per business in `business_settings`):**
- `half_up` rounding to paise (`₹0.01`) is the **confirmed default** (`half_even`, `floor`, `ceil` also supported).
- Nearest-rupee invoice total rounding is **disabled by default** (`invoice_total_rounding = 'none'`).

**Verification against specification examples:**
- `RATE-01`: `15000000 * (1000000 + 20000) / 1000000 = 15300000` (₹153,000.00/kg) ✅
- `RATE-04`: `15300000 * 10 = 153000000` micro-INR/g = ₹153.000000/g (exact) ✅
- `FINE-01`: `1000000 * 92500 / 100000 = 925000` mg = `925.000 g` ✅
- `FINE-02`: `500000 * 99900 / 100000 = 499500` mg = `499.500 g` ✅
- `FINE-03` (**Confirmed `OQ-SPEC-01`**): `925 g × ₹150/g = ₹138,750.00`; applying a 2% deduction yields `₹138,750.00 × (1 - 2/100) = ₹135,975.00` ✅

### Payment-Ledger Accounting Rule (No Double Subtraction)
- Posting a payment creates **one** `ledger_entries` credit (`entry_type = 'payment_credit'`, `credit_paise = payments.amount_paise`).
- `payment_allocations` only distribute that payment across specific invoices for invoice-level balance due, ageing, and overdue tracking. **Allocations never create extra ledger entries** and are **never subtracted a second time** from the customer balance.
- Customer overall balance: `outstanding = opening_balance + invoice_debits + debit_notes - payments - credit_notes - net_adjustments` (no standalone `debit_notes` table in MVP; debit notes use `ledger_entries.entry_type = 'debit_note'`).
- Unallocated customer advance = `SUM(posted payments) - SUM(payment_allocations)`.

### Manufacturing Reconciliation Basis
- Each `production_batches` record stores an explicit `reconciliation_basis` (`'gross_weight'` or `'fine_weight'`), keeping gross and fine weight totals visible and never auto-posting unexplained differences.

---

## 6. Entity Relationship Diagram (Core Model)

```mermaid
erDiagram
    businesses ||--o{ business_members : has
    profiles ||--o{ business_members : joins
    businesses ||--|| business_settings : configures
    businesses ||--o{ document_sequences : tracks

    businesses ||--o{ customers : owns
    businesses ||--o{ suppliers : owns
    businesses ||--o{ product_categories : owns
    businesses ||--o{ products : owns
    product_categories ||--o{ products : groups

    customers ||--o{ orders : places
    orders ||--o{ order_items : contains
    products ||--o{ order_items : references

    orders ||--o{ production_batches : fulfills
    production_batches ||--o{ production_inputs : consumes
    production_batches ||--o{ production_outputs : produces
    products ||--o{ production_outputs : creates

    businesses ||--o{ stock_movements : records
    orders ||--o{ packing_records : packs

    customers ||--o{ invoices : billed_to
    orders ||--o{ invoices : billed_from
    invoices ||--o{ invoice_items : contains

    customers ||--o{ payments : pays
    payments ||--o{ payment_allocations : allocates
    invoices ||--o{ payment_allocations : settles
    customers ||--o{ ledger_entries : has

    invoices ||--o{ returns : returned_against
    returns ||--o{ return_items : contains
    returns ||--o{ credit_notes : issues
    invoices ||--o{ credit_notes : adjusts

    businesses ||--o{ silver_rates : records
    businesses ||--o{ rate_rules : configures
    customers ||--o{ rate_locks : locks
    customers ||--o{ fine_silver_deposits : deposits
    rate_locks ||--o{ fine_silver_deposits : fixes_rate
    fine_silver_deposits ||--o{ fine_silver_allocations : consumes
    orders ||--o{ fine_silver_allocations : uses
    customers ||--o{ fine_silver_movements : tracks

    businesses ||--o{ sync_outbox : queues
    businesses ||--o{ sync_conflicts : flags
    businesses ||--o{ audit_logs : audits
```

---

## 7. Responsive UI & Platform Differences

| Concern | Windows Desktop | Android Mobile |
| --- | --- | --- |
| Navigation shell | Collapsible left sidebar (`NavigationRail` / persistent sidebar) | Bottom navigation bar (primary) + drawer / menu sheet for all 14 modules |
| Lists / Tables | Dense sortable/searchable data tables with keyboard navigation | Touch-friendly cards / responsive list items |
| SQLite driver | `sqflite_common_ffi` + bundled `sqlite3_flutter_libs` | `sqflite` (or unified `sqflite_common_ffi` / `drift` — see Section 8) |
| PDF printing | Direct print dialog via `printing` package + Save PDF | Native share sheet + Print preview / Save PDF |
| PDF sharing | Save/Export dialog + OS share where supported | Native Android share sheet (`share_plus`) — user selects WhatsApp or other app |
| Local backup location | User-selectable folder + default under `%APPDATA%/...` (app support dir) | App documents dir + export via SAF / file picker / share |

---

## 8. Proposed Package & Dependency List

> Exact versions will be checked and pinned from pub.dev during Phase 1 (current environment check is offline/sandboxed). All candidates below are open-source and free to use commercially.

| Category | Candidate Package | Licence | Windows | Android | Purpose / Justification |
| --- | --- | --- | :---: | :---: | --- |
| State Management | `flutter_riverpod` | MIT | ✅ | ✅ | Required by spec; compile-safe DI, testable providers, state invalidation on business switch |
| Routing | `go_router` | BSD-3-Clause | ✅ | ✅ | Required/suggested by spec; declarative routes, shell navigation, guards |
| Local SQLite | `sqflite` + `sqflite_common_ffi` + `sqlite3_flutter_libs` *(Confirmed `OQ-DB-01`)* | BSD-3 / MIT | ✅ | ✅ | Explicit SQL migrations and transparent queries per Rule 20 (plain SQLite for MVP; encryption revisited before commercial release). `path` & `path_provider` for DB/backup paths. |
| UUID | `uuid` | MIT | ✅ | ✅ | Client-generated stable UUIDs & idempotency keys |
| Connectivity | `connectivity_plus` | BSD-3-Clause | ✅ | ✅ | Trigger sync checks on network change (always paired with real backend probe) |
| Formatting / Dates | `intl` | BSD-3-Clause | ✅ | ✅ | INR formatting, dates, localization helpers |
| PDF Generation | `pdf` | Apache-2.0 | ✅ | ✅ | Pure Dart PDF generation for invoices, fine-silver receipts, customer statements, reports |
| Print / Preview | `printing` | Apache-2.0 | ✅ | ✅ | PDF preview and Windows/Android print dialog |
| Native Share | `share_plus` | BSD-3-Clause | ✅ | ✅ | Native share sheet for PDF invoices/statements (no WhatsApp Business API) |
| File Picker | `file_picker` | MIT | ✅ | ✅ | Local backup export/restore & optional logo/product image selection |
| CSV Export | `csv` | MIT | ✅ | ✅ | Report CSV export (Phase 8) |
| Charts | `fl_chart` | MIT | ✅ | ✅ | Lightweight dashboard/report charts (only added when implementing Dashboard/Reports) |
| Crypto / Checksum | `crypto` | BSD-3-Clause | ✅ | ✅ | SHA-256 backup integrity checksum |
| Cloud Backend (Phase 7) | `supabase_flutter` | MIT | ✅ | ✅ | Optional Supabase Auth + PostgREST/RPC sync (deferred until Phase 7) |
| Testing | `flutter_test`, `mocktail` | BSD-3 / MIT | ✅ | ✅ | Unit, DB migration, calculation, widget, and isolation tests |

---

## 9. Phase 1 Implementation Plan (After Approval)

**Exact Tasks for Phase 1 — Flutter Foundation and Local Database:**
1. Initialize Flutter project structure (preserving `docs/` and original plan file) targeting **Windows** and **Android**.
2. Add Phase 1 dependencies only (`flutter_riverpod`, `go_router`, `sqflite`, `sqflite_common_ffi`, `sqlite3_flutter_libs`, `path`, `path_provider`, `uuid`, `intl`).
3. Create feature-first folder skeleton (`lib/app`, `lib/core`, `lib/features`, `lib/shared`) — unimplemented future screens clearly labelled as planned/disabled (no fake buttons).
4. Implement responsive app shell (sidebar for Windows desktop width, drawer/bottom nav for Android compact width) + navigation destinations for all 14 modules.
5. Implement Material 3 theme + reusable widgets (empty/loading/error states, sync status chip, stale-rate warning banner, responsive data table/card layout helpers, form fields).
6. Implement fixed-precision utility value objects (`MoneyPaise`, `WeightMg`, `TouchX100`, `PercentageX10000`, `RatePerKgPaise`) and unit tests.
7. Implement SQLite database bootstrap (desktop FFI vs mobile native), `PRAGMA foreign_keys = ON`, `schema_migrations` table, and Migration v1 for core foundation tables (`businesses`, `profiles`, `business_members`, `business_settings`, `registered_devices`, `document_sequences`, `app_settings`, `sync_outbox`, `sync_conflicts`, `audit_logs` with append-only triggers).
8. Implement active business context, local owner setup flow (create/select business offline), and repository interfaces.
9. Run `dart format`, `flutter analyze`, unit tests, DB/migration tests, and verify Windows & Android builds (reporting any unavailable SDK/toolchain honestly).

---

## 10. Risks & Mitigation Strategy

| Risk | Severity | Mitigation |
| --- | --- | --- |
| Floating-point rounding drift in money/weights | High | Strict integer scaling + `BigInt` intermediate arithmetic + unit tests covering edge cases. |
| Offline multi-device invoice number collisions | High | Device-scoped prefix or server-reserved block strategy via `document_sequences`; resolve `OQ-TECH-01` before Phase 5. |
| Silent data loss / conflict overwrite during sync | High | Atomic local transactions, append-only financial/stock/metal logs, idempotency keys, explicit `sync_conflicts` review UI. |
| Cross-business data leak | High | Mandatory `business_id` column + repository scoping locally + Supabase RLS policies & isolation tests (`SEC-01`..`SEC-05`). |
| Supabase free-tier pausing or backup limits | Medium | App remains 100% functional offline; clear UI status; local backup/restore in Phase 8; documented limitation. |
| Unconfirmed silver/GST business rules | Medium | Configurable settings + transparent calculation breakdowns + explicit items tracked in `OPEN_QUESTIONS.md`. |
| Windows PDF printing / share sheet UX differences | Medium | `printing` for preview/print + `file_picker` save-as fallback alongside `share_plus` on Windows. |
| Large local dataset performance on Android | Low–Med | Targeted SQLite indexes on `(business_id, ...)` foreign keys and dates; paginated queries. |

---

## 11. Testing Strategy

- **Unit Tests:** Fixed-precision math (`Money`, `Weight`, `Touch`, `Rate`, `Percentage`), markup/fine-weight/deduction formulas, manufacturing reconciliation, ledger balance & ageing, rounding modes.
- **Database & Migration Tests:** In-memory / temp-file SQLite FFI tests for Migration v1+, FK constraints, CHECK constraints, append-only triggers, rollback on failed transaction, and business isolation (`SEC-01`..`SEC-05`).
- **Widget Tests:** Responsive shell layout (Windows wide vs Android narrow), form validation, stale-rate banner, sync status badge, planned/disabled screen labels.
- **Offline & Sync Tests (Phase 7):** Mocked/fake backend transport for retry/backoff, idempotency deduplication (`OFF-06`), unreachable backend continuity (`OFF-05`), conflict detection (`OFF-07`), and RLS isolation tests against a local/test Supabase instance when configured.
- **End-to-End Acceptance Scenarios:** Full wholesale flow covering Section 9 test cases (`PLAT`, `OFF`, `SEC`, `RATE`, `FINE`, `ORD`, `MFG`, `STOCK`, `BILL`, `LED`, `RET`, `BK`).
