# Open Business & Technical Questions

**Project:** Silver Wholesale Manufacturing Management System (`silvershop_management`)
**Phase:** 0 — Project Inspection and Design

Per the specification, do **not** guess these rules. Items below remain configurable or wait for project-owner confirmation before the corresponding phase locks them down.

---

## 1. Unresolved Business Decisions (from Section 11)

| ID | Topic | Question / Decision Needed | Needed By | Interim Default (Configurable) |
| --- | --- | --- | --- | --- |
| BQ-01 | Live silver rate source | Which free, licensed/permitted API or feed (if any) should the rate provider adapter target? | Phase 4 | Manual entry + abstract `SilverRateProvider` interface only. No scraping. |
| BQ-02 | Rate purity benchmark | Is the business's base silver rate quoted for `999`, `995`, or another purity benchmark? | Phase 4 | Configurable field per rate entry (default `999`). |
| BQ-03 | Markup order | Does percentage markup apply before or after any purity adjustment? | Phase 4 | Applied directly to base market rate per formula in §5.10. |
| BQ-04 | Customer/product pricing | Should customer-specific or product/category markup rules override the business default? | Phase 4 | Disabled by default; `rate_rules` table supports enabling in settings. |
| BQ-05 | Touch testing / assay | What touch-testing/assay procedure and acceptance criteria are used on fine-silver deposits? | Phase 4 | Free-text assay note + optional verified touch field. |
| BQ-06 | Fine-silver deduction | Are deductions applied to fine weight, rate, or final value? | Phase 4 | Formula supports deduction % on gross fine value (§5.12) plus direct agreed override with audit log. |
| BQ-07 | Fine-silver ownership | When a customer deposits fine silver, is it held as customer-owned metal, purchased outright, or both depending on transaction? | Phase 4 | Configurable `holding_type` field on each deposit lot. |
| BQ-08 | Rate-lock timing | When is a rate typically locked: deposit time, explicit agreement time, order confirmation, or final billing? | Phase 4 | User picks per order/deposit (`at_order`, `at_billing`, or explicit `rate_lock`). |
| BQ-09 | Making charge & wastage | What calculation methods are used (per gram, per piece, flat, percentage of metal value)? | Phase 3 / 5 | Configurable `making_charge_mode` and wastage fields per product/line item. |
| BQ-10 | GST treatment & invoice format | Are invoices GST, non-GST, or both? What CGST/SGST/IGST rules, HSN code, and legal invoice format are required? *(Needs accountant review before production.)* | Phase 5 | Both GST and non-GST modes supported; HSN/tax fields configurable. |
| BQ-11 | Multi-device invoice numbering | Should offline devices use unique device series prefixes (e.g., `INV-2627-D1-0001`), or reserve sequences from the cloud when online? | Phase 5 / 7 | Device series prefix (`document_sequences`) proposed so offline invoices never collide. |
| BQ-12 | Return outcomes | Default policy for restock vs repair vs rework vs scrap vs replacement vs credit note? | Phase 6 | Explicit per-item inspection outcome required before stock or ledger changes. |
| BQ-13 | Payment allocation & advances | Manual invoice allocation or FIFO auto-suggest? Can unallocated advances be adjusted automatically later? | Phase 6 | Explicit manual allocation (with optional FIFO suggestion only if approved) and unallocated advance tracking. |

---

## 2. Phase 0 Technical & Project Setup Questions (All Approved)

| ID | Question | Impact | Approved Decision |
| --- | --- | --- | --- |
| TQ-01 | Should we initialize a Git repository inside `silvershop_management/` (recommended) or at workspace root? | Version control & clean history per §3.1 | **Approved:** Inside `silvershop_management/`, with `.gitignore` excluding local DB files, backups, build outputs, and `.env`/secrets. |
| TQ-02 | Should we keep `suppliers` as a database table only for now, or also add a Suppliers screen under Inventory/Settings in a later phase? | Table is in §7, not in the 14-item nav list in §6 | **Approved:** Keep table in schema only; no extra top-level nav item unless requested later. |
| TQ-03 | What rounding policy should be the initial default (`half_up`, `half_even`, nearest ₹1 on invoice total)? | Affects `BILL-*`, `RATE-*`, `FINE-*` tests | **Approved:** Default to `half_up` to paise on line items (and `half_up` to nearest mg for fractional weights), with configurable `round_off_paise` on invoice total. |
| TQ-04 | Confirm Android `applicationId` (currently `com.example.silvershop_management`) and display app name. | Play/APK packaging & updates | **Approved:** Keep placeholder during dev; finalize before Phase 8 release build. |
| TQ-05 | In offline local/demo mode (Phase 1–6), should the app open directly into the active local business owner session, or show a simple local login/PIN switcher? | First-run UX & multi-business switching demo | **Approved:** First-run business setup wizard → direct local owner mode with business switcher in header (Supabase Auth deferred to Phase 7). |
| TQ-06 | For Phase 1 SQLite migration `v1`, create only Phase 1 tables or all 34 tables? | Migration testing & incremental readability | **Approved:** Create Phase 1 foundation tables (`businesses`, `profiles`, `business_members`, `business_settings`, `app_settings`, `audit_logs`, `sync_outbox`, `sync_conflicts`) in `v1`, and add domain tables incrementally (`v2`, `v3`, …) phase by phase. |

---

## 3. Specification Errata Log

`IMPLEMENTATION_PLAN.md` is kept intact as the original baseline. Confirmed corrections are logged here:

| Ref | Spec Value | Confirmed Value | Reason |
| --- | --- | --- | --- |
| `FINE-03` | `₹136,012.50` | **`₹135,975.00`** | `₹138,750.00 × (1 − 0.02) = ₹138,750.00 − ₹2,775.00 = ₹135,975.00`. |
| `device_series_code` | Listed under `business_settings` | **Moved to device-local `app_settings`** | Prevents cloud sync of `business_settings` from overwriting another device's offline invoice prefix (`BILL-08`). |
| `paise/kg → rate_e4_per_g` | Integer division implied | **`Decimal` + `half_up` rounding** | `rate_e4_per_g = rate_paise_per_kg / 10`; avoids truncating trailing paise. |
| Phase 7 RLS | `SECURITY DEFINER` without `search_path` | **`SET search_path = public` + locked `business_members` writes** | Hardens Postgres `SECURITY DEFINER` function and prevents self-assignment to other businesses. |

---

## 4. Approval Checklist Before Starting Phase 1

- [x] Architecture and feature-first folder structure approved (`docs/ARCHITECTURE.md`)
- [x] Database schema and precision policy approved (`docs/DATABASE_SCHEMA.md`)
- [x] Package list approved (`docs/ARCHITECTURE.md` §7)
- [x] Answers confirmed for TQ-01 through TQ-06
- [x] Explicit approval to begin **Phase 1: Flutter Foundation and Local Database**
