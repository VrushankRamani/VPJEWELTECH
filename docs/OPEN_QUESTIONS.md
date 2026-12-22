# Open Questions & Unresolved Decisions

> **Status:** Updated after Phase 0 Owner Review
> **Rule:** Do not hardcode or guess answers to open items. Keep them configurable in `business_settings` / `rate_rules` until confirmed.

---

## 1. Confirmed Decisions (Closed in Phase 0 Review)

| ID | Decision Topic | Confirmed Decision | Status |
| --- | --- | --- | --- |
| `OQ-SPEC-01` | **Test case `FINE-03` expected result** | `₹138,750 × (1 - 2/100) = ₹135,975.00` (not `₹136,012.50`). | **Confirmed / Closed** |
| `OQ-TECH-01` / `OQ-BIZ-11` | **Offline multi-device invoice numbering** | **Device-prefixed series** via `document_sequences` as the sole source of truth (e.g. `INV-2627-W1-0001`, `INV-2627-A1-0001`). `device_code` is non-null, registered uniquely per business, and backed by a stable device UUID. Independently offline devices **must** be assigned distinct codes. | **Confirmed / Closed** |
| `OQ-DB-01` | **Local SQLite package choice** | `sqflite` + `sqflite_common_ffi` (+ `sqlite3_flutter_libs`) to keep SQL transparent and readable. | **Confirmed / Closed** |
| `OQ-TECH-02` | **Rounding policy default** | `half_up` rounding to paise (`₹0.01`). Nearest-rupee invoice total rounding is **disabled by default** (`invoice_total_rounding = 'none'`). | **Confirmed / Closed** |
| `OQ-TECH-03` | **Standalone `debit_notes` table** | **No standalone `debit_notes` table in MVP**; represent debit notes as `ledger_entries` rows (`entry_type = 'debit_note'`). | **Confirmed / Closed** |
| `OQ-TECH-04` | **Suppliers UI scope** | **Defer Suppliers UI from main navigation** for MVP (keep `suppliers` table design ready for future phase). | **Confirmed / Closed** |
| `OQ-TECH-05` | **Local database encryption** | **Plain SQLite** for college/MVP release; revisit encryption (e.g. SQLCipher) before commercial deployment. | **Confirmed / Closed** |
| `OQ-TECH-06` | **Initial cloud account linking (Phase 7)** | One local owner profile links to one Supabase Auth identity (`profiles.auth_user_id`), retaining existing UUIDs. | **Confirmed / Closed** |
| `OQ-TECH-07` | **Negative-stock override permission** | **Owner only** (with mandatory audit reason). | **Confirmed / Closed** |
| `OQ-TECH-08` | **Phase 8 local backup default proposal** | **Daily**, retaining the last **7 successful backups** (configurable). | **Confirmed / Closed** |

---

## 2. Business Decisions Still Open (From Implementation Plan §11)

| ID | Decision Needed | Impacted Modules | Configurable Interim Approach | Status |
| --- | --- | --- | --- | --- |
| `OQ-BIZ-01` | Exact source/provider for live silver rates and its licence | `silver_rates` | Manual rate entry + abstract `SilverRateProvider` interface. No scraping or unverified API. | Open |
| `OQ-BIZ-02` | Whether the benchmark silver rate is 999, 995, or another purity | `silver_rates`, `rate_locks`, `billing` | Store `purity_benchmark` explicitly on every rate record and lock. | Open |
| `OQ-BIZ-03` | Whether markup applies before or after any purity adjustment | `silver_rates`, `billing` | Make formula step order configurable / transparent in calculation breakdown. | Open |
| `OQ-BIZ-04` | Whether customer-specific pricing overrides default business markup | `rate_rules`, `orders`, `billing` | Supported via `rate_rules.scope` and disabled by default via `customer_specific_pricing_enabled`. | Open |
| `OQ-BIZ-05` | Fine silver touch-testing and acceptance procedure | `fine_silver` | Capture declared `touch_x100`, optional `verified_touch_x100`, explicit `applied_touch_basis` + `applied_touch_x100`, and `assay_note`. | Open |
| `OQ-BIZ-06` | Whether fine-silver deductions apply to fine weight, rate, or final value | `fine_silver` | Schema explicitly stores `deduction_basis` (`none`, `fine_weight`, `rate`, `final_value`), `gross_fine_value_paise`, `deduction_pct_x10000`, `deduction_amount_paise`, and `accepted_value_paise` (plus `direct_agreed` mode). | Open |
| `OQ-BIZ-07` | Whether fine silver is held as customer-owned metal or purchased outright per transaction type | `fine_silver`, `inventory`, `ledger` | Explicit `ownership_mode` (`customer_owned`, `outright_purchase`, `unspecified`); kept strictly separate from cash ledger. | Open |
| `OQ-BIZ-08` | Default rate-lock timing (deposit time, explicit agreement, order confirmation, or final bill) | `orders`, `fine_silver`, `rate_locks` | Per-order `rate_policy` selector + explicit `rate_agreed_at` on fine silver deposits. | Open |
| `OQ-BIZ-09` | Making-charge and wastage calculation methods (per gram, per kg, per piece, flat, %) | `products`, `billing`, `settings` | Configurable method fields (`default_making_charge_method`, `default_wastage_method`). | Open |
| `OQ-BIZ-10` | GST treatment and final invoice format (CGST/SGST vs IGST, HSN, taxability of making charges) | `billing`, `settings` | Toggleable GST / non-GST mode with separate tax fields; owner/accountant must confirm before production. | Open |
| `OQ-BIZ-12` | Return workflow outcomes (restock, repair, rework, reject/scrap, replace, credit note) and approval rules | `returns`, `inventory`, `ledger` | All 6 outcomes supported; stock only moves after acceptance. | Open |
| `OQ-BIZ-13` | Payment allocation rules and customer advance handling (FIFO vs manual invoice selection) | `payments`, `ledger` | Support explicit manual multi-invoice allocation plus unallocated advance credit; `payment_allocations` never double-subtract from `ledger_entries`. | Open |
