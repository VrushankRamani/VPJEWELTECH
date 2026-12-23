# Architecture & Technical Design

**Project:** Silver Wholesale Manufacturing Management System (`silvershop_management`)
**Phase:** Phases 0–8 Complete (Local MVP & Hardening baseline verified)
**Target platforms:** Windows desktop and Android
**Status:** Phases 0–8 verified and committed (`v1.0.0-local-baseline`; Windows build and live Supabase SQL pending environment setup)

---

## 1. Repository & Environment Assessment

| Item | Finding |
| --- | --- |
| Project root | `silvershop_management/` |
| Specification source | `Silver_Wholesale_Management_Implementation_Plan (1).md` (copied intact to `docs/IMPLEMENTATION_PLAN.md`) |
| Flutter SDK | `3.44.4` (`stable` channel, `C:\src\flutter_windows_3.44.4-stable\flutter`) |
| Dart SDK | `3.12.2` (`pubspec.yaml` constraint: `^3.12.2`) |
| Enabled platforms | `android`, `ios`, `linux`, `macos`, `web`, `windows` (build targets per spec: **Windows** and **Android**) |
| Existing code | Phase 1 foundation complete (`app/`, `core/`, `shared/`, `features/business_setup/`, `dashboard/`, `settings/`). |
| Dependencies | Phase 1 packages resolved (`flutter_riverpod`, `go_router`, `sqflite`, `sqflite_common_ffi`, `path_provider`, `path`, `uuid`, `intl`, `decimal`, `rational`). |
| Git status | Initialized inside `silvershop_management/` with Phase 1 baseline committed. |
| Android config | `applicationId` is still `com.example.silvershop_management`, Java/Kotlin target 17, `minSdk`/`targetSdk`/`compileSdk` managed by Flutter Gradle plugin. |
| Windows config | Default Win32 runner (`windows/runner/`). |

---

## 2. Layered Feature-First Architecture

The codebase follows a **feature-first architecture** with strict separation of presentation, application logic, and data access (repositories). Widgets never execute SQL or Supabase calls directly.

```text
lib/
  main.dart
  app/
    app.dart                  # Root MaterialApp.router, theme, ProviderScope wiring
    router/                   # GoRouter routes, shell route, auth/business guards
    theme/                    # Material 3 theme, light/dark tokens, responsive layout helpers
  core/
    database/                 # SQLite factory init (FFI on Windows, native on Android), migrations, transaction runner
    sync/                     # Outbox processor, connectivity monitor, retry/backoff, conflict manager
    security/                 # Active business context, role/permission checks, local session helper
    services/                 # PDF generator, print/share service, backup/restore service, clock/UUID wrappers
    utils/                    # Fixed-point Money & Weight value types, formatting, validators
    widgets/                  # Responsive navigation shell, data table/card list, status badges, empty/error states
  features/
    auth/
    business_setup/
    dashboard/
    customers/
    suppliers/
    products/
    orders/
    manufacturing/
    inventory/
    packing/
    billing/
    returns/
    fine_silver/
    silver_rates/
    payments/
    ledger/
    reports/
    settings/
  shared/
    models/                   # Shared value objects & enums (SyncStatus, Role, Money, WeightGrams, Touch)
    repositories/             # Shared abstract repository contracts
```

Each feature internally contains only the layers it needs:

```text
features/<feature_name>/
  presentation/               # Screens, widgets, forms (ConsumerWidget / ConsumerStatefulWidget)
  application/                # Riverpod providers, controllers/notifiers, pure business rules/calculators
  data/                       # Repository implementations, SQLite DAOs, DTOs/mappers
```

### Architectural Flow

```mermaid
flowchart TD
    UI["Flutter UI (Windows Desktop / Android)"] --> APP["Riverpod Controllers & Domain Calculators"]
    APP --> REPO["Repository Interfaces"]
    REPO --> LOCAL["Local SQLite Database (Immediate Source of Truth)"]
    REPO --> OUTBOX["sync_outbox Table (Same SQLite Transaction)"]
    OUTBOX --> SYNC["Sync Service (Connectivity + Manual 'Sync Now')"]
    SYNC --> CLOUD["Supabase PostgreSQL + RLS (Optional Cloud)"]
    CLOUD --> PULL["Incremental Pull & Conflict Detection"]
    PULL --> CONFLICT["sync_conflicts Table (Manual Review)"]
    PULL --> LOCAL
```

---

## 3. Navigation Shell (Responsive Windows & Android)

All 14 primary navigation destinations share the same routes and business logic:

1. Dashboard
2. Customers
3. Orders
4. Manufacturing
5. Inventory
6. Packing
7. Billing
8. Returns
9. Fine Silver
10. Silver Rates
11. Customer Dues
12. Payments
13. Reports
14. Settings

- **Windows / Wide screens (`>= 1024 px`):** Persistent left sidebar (`NavigationRail` extended or custom collapsible sidebar), top status bar showing active business selector, stale silver-rate badge, sync status indicator, and manual "Sync now" button; dense sortable data tables and keyboard-friendly forms.
- **Tablet / Medium (`600–1023 px`):** Compact `NavigationRail` + adaptive list/detail layout.
- **Android / Narrow (`< 600 px`):** Bottom navigation for top 4–5 frequent views (e.g., Dashboard, Orders, Customers, Billing) + `Drawer` for the full 14 destinations; touch-friendly cards instead of wide tables.

---

## 4. Numeric Precision & Calculation Policy

Rule 12 prohibits floating-point storage for money or weights. All calculations use **integer scaled units** in SQLite (`INTEGER`) and PostgreSQL (`BIGINT`), wrapped in typed Dart value objects using `BigInt`/`Decimal` during intermediate math.

| Domain Quantity | Stored Type | Scale / Unit | Example |
| --- | --- | --- | --- |
| Money (INR) | `INTEGER` / `BIGINT` | **Paise** (`1 INR = 100 paise`) | `₹153,000.00` -> `15300000` |
| Unit rate per gram | `INTEGER` / `BIGINT` | **1/10,000 INR per gram (`0.0001 ₹/g`)** *(exact sub-paise rate)* | `₹153.25/g` -> `1532500` |
| Unit rate per kg | `INTEGER` / `BIGINT` | **Paise per kg** | `₹153,000/kg` -> `15300000` |
| Weight | `INTEGER` / `BIGINT` | **Milligrams** (`1 g = 1,000 mg`, `1 kg = 1,000,000 mg`) | `1,000.500 g` -> `1000500` |
| Touch / purity | `INTEGER` | **Basis points of 1000** (`1000 = 100%`, or `1/100` touch -> `99900` for `999.00`, `92550` for `925.50`) | `925` -> `92500` |
| Percentages (markup, deduction, GST) | `INTEGER` | **Basis points** (`1% = 100 bps`, `0.01% = 1 bp`; or `1/10000%` if needed) | `2.00%` -> `200` |

> **Rounding rule:** Default rounding policy is **configurable per business** (`half_up` to paise on line items and `half_up` to nearest mg for fractional weights; configurable `round_off_paise` on invoice total). Intermediate math uses `Decimal` (arbitrary precision) and rounds only at documented boundaries.

> **Rate conversion note (`paise/kg` -> `rate_e4_per_g`):** Because `rate_e4_per_g = rate_paise_per_kg / 10` (1 kg = 1,000 g; 1 paisa = 100 e4 units; `100 / 1000 = 1/10`), always convert using `Decimal` and apply the business rounding policy (`half_up`) for non-zero trailing paise rather than truncating integer division.

Core transparent formulas (stored with full input snapshots):
- `selling_rate = base_market_rate * (1 + markup_bps / 10000)`
- `rate_per_gram = rate_per_kg / 1000`
- `fine_weight_mg = round(gross_weight_mg * touch_scaled / 100000)` (e.g., `1000 g × 925 / 1000 = 925 g`)
- `gross_fine_value = fine_weight_g * agreed_rate_per_gram`
- `accepted_value = gross_fine_value * (1 - deduction_bps / 10000)`
- `outstanding_paise = opening_balance + invoice_debits + debit_notes - payments - credit_notes - allocated_credits`
- Material reconciliation: `input_mg = finished_output_mg + recoverable_scrap_mg + process_loss_mg + other_explained_mg`

---

## 5. Offline-First Sync Design

### Write Path (Local-First)
1. User triggers an action (e.g., save customer, create invoice, post payment).
2. Repository validates business rules and opens a **single SQLite transaction**.
3. Inserts/updates domain table(s) with client-generated UUID v4, `business_id`, `created_at`, `updated_at`, `created_by`, `updated_by`, `sync_status = 'pending'`.
4. Writes an immutable entry to `audit_logs` (for financial/rate/stock/security changes).
5. Inserts an idempotent mutation record into `sync_outbox` with a unique `idempotency_key` (UUID v4).
6. Commits transaction. UI immediately reflects saved local data even with zero connectivity.

### Push Path (Outbox -> Supabase)
1. Triggered manually ("Sync now"), on app start, or when connectivity transitions online (always gated by an actual Supabase health/RPC probe, not connectivity detection alone).
2. Reads pending `sync_outbox` rows in FIFO order (`created_at`, `sequence_no`), scoped to the active business (or user's permitted businesses).
3. Sends each mutation with `idempotency_key` to Supabase PostgreSQL RPC / upsert endpoints.
4. Server checks:
   - Caller is authenticated and is an active member of `business_id` with required role.
   - `idempotency_key` has not already been applied (prevents duplicates on retry — `OFF-06`).
   - Financial/stock/append-only records cannot be mutated destructively.
5. Only after **explicit server confirmation**, marks `sync_outbox.status = 'synced'` and domain row `sync_status = 'synced'`, and updates `last_successful_sync_at`.
6. On failure: increments `retry_count`, records `last_error`, computes exponential backoff (`min(base * 2^retry_count, max_cap)`), and keeps local data completely usable (`OFF-05`).

### Pull Path & Conflict Handling
1. Pulls server changes strictly where `business_id = active_business_id` and `server_updated_at > last_pull_cursor`.
2. **Append-only tables** (`stock_movements`, `ledger_entries`, `payments`, `payment_allocations`, `fine_silver_movements`, `audit_logs`): merged by primary key UUID (never overwritten). Negative stock or balance anomalies trigger a conflict/alert entry rather than silent deletion.
3. **Mutable master/draft records** (`customers`, `products`, `orders` in draft, `business_settings`): compared via `version` / `base_updated_at`. If the local row has `sync_status = 'pending'` and server has a newer different version, **neither side is silently overwritten** — a record is created in `sync_conflicts` for explicit user review (`OFF-07`).
4. **Immutable snapshots** (`invoices`, `invoice_items`, `rate_locks`, `fine_silver_deposits`): never updated after issuance/confirmation; corrections use cancellation/reversal/credit-note entries.

### Sync Limitations Documented
- Two offline devices cannot always be reconciled automatically for money, stock, or invoice numbers. Conflicts are surfaced for human review.
- Cloud sync is **not** a substitute for backup; free-tier Supabase projects can pause after inactivity and do not guarantee commercial backup retention. Local backup/export/restore is mandatory (Phase 8).

---

## 6. Security & Multi-Business Isolation Design

1. **Tenant Scoping:** Every business-owned table carries `business_id TEXT NOT NULL REFERENCES businesses(id)`. All local SQLite queries filter strictly by `active_business_id`.
2. **Cloud Isolation (Supabase RLS):**
   - Row Level Security enabled on every business-owned table in PostgreSQL.
   - Policies verify `EXISTS (SELECT 1 FROM business_members bm WHERE bm.business_id = table.business_id AND bm.user_id = auth.uid() AND bm.is_active = true)`.
   - Role checks enforced in SQL/RLS for sensitive operations (e.g., overriding negative stock, changing markup settings, cancelling invoices, adjusting production reconciliations).
3. **Client Secret Safety:** Only Supabase project URL and public anon key (via `--dart-define` or untracked local env) are ever supplied to the Flutter app. **Never** embed a `service_role` key in client code.
4. **Local Mode / Demo Mode:** When Supabase is unconfigured or offline, app runs in documented local mode with a local owner profile so college demos and offline shops work with zero paid services or internet.
5. **No Silent Destructive Deletes:** Customers with transactions, issued invoices, payments, ledger entries, and stock movements cannot be hard-deleted; use deactivation, cancellation, or reversal entries.
6. **Audit Trail:** Price/rate overrides, markup edits, stock overrides, manufacturing reconciliations, invoice cancellations, fine-silver corrections, and backup restores record user, timestamp, reason, and before/after JSON snapshots in `audit_logs`.

---

## 7. Package / Dependency Plan

All proposed packages are free, open-source, actively maintained, and compatible with both **Windows** and **Android** (with platform split noted for SQLite).

| Package | Resolved Version (Phase 1) | Purpose | License | Windows | Android | Phase |
| --- | --- | --- | --- | --- | --- | --- |
| `flutter_riverpod` | `3.4.3` | State management & DI | MIT | Yes | Yes | Phase 1 |
| `go_router` | `17.5.0` | Declarative navigation & shell routes | BSD-3-Clause | Yes | Yes | Phase 1 |
| `sqflite` | `2.4.8` | SQLite on mobile | BSD-2-Clause | No (see FFI) | Yes | Phase 1 |
| `sqflite_common_ffi` | `2.4.8` | SQLite via FFI on Windows & unit tests | BSD-2-Clause | Yes | Optional | Phase 1 |
| `path_provider` | `2.1.6` | App document/support/backup paths | BSD-3-Clause | Yes | Yes | Phase 1 |
| `path` | `1.9.1` | Cross-platform path joining | BSD-3-Clause | Yes | Yes | Phase 1 |
| `uuid` | `4.7.0` | Client-generated UUID v4 & idempotency keys | MIT | Yes | Yes | Phase 1 |
| `intl` | `0.20.3` | Date/currency (`en_IN`) formatting | BSD-3-Clause | Yes | Yes | Phase 1 |
| `decimal` | `3.2.7` | Exact decimal math for intermediate formulas | Apache-2.0 | Yes | Yes | Phase 1 |
| `rational` | `2.3.0` | Exact rational arithmetic for boundary rounding | Apache-2.0 | Yes | Yes | Phase 1 |
| `crypto` | `3.0.8` | SHA-256 backup checksums / integrity | BSD-3-Clause | Yes | Yes | Phase 8 |
| `pdf` | `3.14.0` | Pure Dart PDF invoice/receipt/statement generation | Apache-2.0 | Yes | Yes | Phase 5 |
| `printing` | `5.16.0` | PDF preview & native Windows/Android print dialog | Apache-2.0 | Yes | Yes | Phase 5 |
| `share_plus` | `13.3.1` | Native share sheet for PDF invoices/statements | BSD-3-Clause | Yes | Yes | Phase 5 |
| `file_picker` | `13.6.3` | Save/pick local backup & restore files | MIT | Yes | Yes | Phase 8 |
| `supabase_flutter` | `2.18.6` | Optional cloud Auth, PostgreSQL sync & Storage | MIT | Yes | Yes | Phase 7 |
| `connectivity_plus` | `7.3.2` | Network state change hints (paired with probe) | BSD-3-Clause | Yes | Yes | Phase 7 |
| `fl_chart` | *(pending)* | Optional lightweight dashboard/report charts | MIT | Yes | Yes | Phase 8 (only if useful) |

*Note:* Versions and licenses will be double-checked from `pubspec.lock` / package `LICENSE` files when each phase adds them. Code-generation packages (e.g., `build_runner`, `freezed`, `riverpod_generator`) are intentionally avoided in Phase 1 to keep builds fast, readable, and transparent (Rule 20).

---

## 8. Phase 1 Implementation Plan (Pending Approval)

Once Phase 0 is approved, Phase 1 will deliver:

1. Add Phase 1 dependencies (`flutter_riverpod`, `go_router`, `sqflite`, `sqflite_common_ffi`, `path_provider`, `path`, `uuid`, `intl`, `decimal`).
2. Create the `lib/app/`, `lib/core/`, `lib/features/`, and `lib/shared/` directory skeleton.
3. Implement `Money`, `WeightGrams`, `Touch`, and `PercentageBps` value objects in `lib/core/utils/` with unit tests.
4. Implement SQLite initialization (`sqfliteFfiInit` on Windows/tests, native `sqflite` on Android) with `PRAGMA foreign_keys = ON`, WAL mode where supported, and versioned migration runner (`v1` core foundation schema: `businesses`, `profiles`, `business_members`, `business_settings`, `app_settings`, `audit_logs`, `sync_outbox`, `sync_conflicts` — or full baseline schema if approved).
5. Implement `BusinessContext` / active business selector and initial local business setup flow (first-run wizard).
6. Implement responsive Material 3 navigation shell covering all 14 routes (Phase 1 functional screens: Dashboard shell, Business Setup/Settings basics, Status indicators; unimplemented modules clearly labelled "Planned for Phase X" with zero fake buttons).
7. Add repository interfaces and SQLite implementations for `businesses` and `business_settings`.
8. Add automated tests: database creation, migration v1 test, foreign-key/isolation test, value-object precision tests, app launch widget test.
9. Run `dart format`, `flutter analyze`, `flutter test`, and verify Windows launch build (and Android build if toolchain is available).

---

## 9. Risks & Testing Strategy

| Risk | Severity | Mitigation |
| --- | --- | --- |
| Offline invoice number collisions across two devices | High | Device-scoped series/prefix (e.g., `INV-2627-D1-0001`) or server reservation; confirm exact rule in `OPEN_QUESTIONS.md`. |
| Rounding drift between line items, GST, and invoice totals | High | Store integer paise/mg, centralize rounding in tested domain calculator, snapshot final totals immutably. |
| Free-tier Supabase project pausing / no guaranteed backups | High | Offline-first local SQLite primary source; explicit local backup/restore with SHA-256 verification; clear UI disclaimers. |
| Unverified Windows/Android plugin behavior (e.g., `share_plus` on Windows) | Medium | Provide manual "Save PDF / Open folder" fallback on Windows alongside native share sheet. |
| Scope creep into logistics or retail POS | Medium | Strict adherence to `IMPLEMENTATION_PLAN.md`; extra ideas parked in `docs/FUTURE_ENHANCEMENTS.md` without coding. |
| Floating-point inaccuracy | High | Ban `double` for stored money/weight; enforce `int` scaled units + `Decimal` arithmetic in calculators. |
| Cross-business data leakage | High | Mandatory `business_id` filter in all local queries + RLS in Supabase + dedicated isolation tests (`SEC-01`–`SEC-05`). |

### Testing Strategy
- **Unit tests:** Pure Dart tests for rate markup, kg→g conversion, touch/fine-weight, deduction, rounding, ledger balance, manufacturing reconciliation, and precision value objects.
- **Database & migration tests:** Run via `sqflite_common_ffi` in-memory/temp file SQLite; verify schema constraints, FK enforcement, migrations, business isolation, append-only immutability, and outbox idempotency.
- **Widget tests:** Responsive shell breakpoints (desktop vs mobile), forms/validation, stale-rate badge, sync status indicator.
- **Integration/platform tests:** Windows build & Android build smoke tests, offline persistence (`OFF-01`–`OFF-07`), PDF generation & share/save flow, backup/restore (`BK-01`–`BK-05`).
- **Cloud/RLS tests (Phase 7):** Executed against a free-tier Supabase test project verifying `SEC-01`–`SEC-05` and duplicate retry safety (`OFF-06`).
