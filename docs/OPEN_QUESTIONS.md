# Open Questions & Unresolved Decisions

> **Status:** Updated after Phase 7 Implementation (Real Cloud Testing Pending)
> **Rule:** Do not hardcode or guess answers to open items. Keep them configurable in `business_settings` / `rate_rules` until confirmed.

---

## 1. Confirmed Decisions (Closed in Phase 0–2)

| ID | Decision Topic | Confirmed Decision | Status |
| --- | --- | --- | --- |
| `OQ-P2-01` | **Opening balance accounting (`ledger_entries` in `v2`)** | `ledger_entries` introduced in Migration `v2` with append-only triggers. Creating/updating a customer opening balance posts immutable `opening_balance` / `reversal` entries so Phase 6 ledger math never double counts `customers.opening_balance_paise`. | **Confirmed / Implemented (Phase 2)** |
| `OQ-P2-02` | **Products navigation placement** | Added **Products** directly in main navigation alongside the original 14 modules; **Suppliers** remains deferred (`OQ-TECH-04`). | **Implemented (Phase 2)** |
| `OQ-P3-01` | **Rate provider decision (Phase 3)** | No free licensed live silver-rate API verified yet; implemented `SilverRateProvider` interface with honest `ManualOnlyRateProvider` fallback. No website scraping or fake rates. | **Implemented (Phase 3)** |
| `OQ-P3-02` | **Order rate lock numbering** | Rate lock numbers derive deterministically as `RLK-<order_number>` (e.g. `RLK-ORD-2627-W1-0001`) so confirming an order never skips an `order` sequence number. | **Implemented (Phase 3)** |
| `OQ-P4-01` | **Packing record numbering** | Packing numbers derive per batch as `PK-<batch_number>-01`, `PK-<batch_number>-02`, etc., because `MigrationV1`'s `document_sequences.doc_type` CHECK constraint does not include `'packing'` and released migrations are never edited. | **Implemented (Phase 4)** |
| `OQ-P4-02` | **Stock balance derivation & customer metal separation** | Business-owned stock balances (`raw_silver`, `wip`, `finished_goods`, `recoverable_scrap`) are derived directly via `COALESCE(SUM(quantity_delta / gross_weight_delta_mg / fine_weight_delta_mg), 0)` from append-only `stock_movements`. Customer-owned fine silver is excluded from `stock_items`. | **Implemented (Phase 4)** |
| `OQ-P5-01` | **Invoice sequential numbering timing** | Draft invoices receive a temporary `DRAFT-<id8>` label. Official sequential `document_sequences` numbers (`INV-2627-W1-0001`) are allocated atomically only at **finalization**, preventing gaps in issued GST invoice series. | **Implemented (Phase 5)** |
| `OQ-P5-02` | **Billing before packing policy** | Controlled by `business_settings.require_packing_before_billing` (default `0` / disabled) so businesses may bill confirmed orders before or after packing. | **Implemented (Phase 5)** |
| `OQ-P5-03` | **GST accountant validation checklist** | Before live production GST use, a qualified Indian CA/GST professional must confirm: HSN/SAC codes (e.g. `7113` jewellery vs `7118` coins), applicable GST rates on silver & making charges, place-of-supply (`CGST+SGST` vs `IGST`) rules, e-invoicing/e-way bill thresholds, and statutory credit-note / cancellation time limits. | **Required before production** |
| `OQ-P6-01` | **Default fine silver ownership mode** | `business_settings.default_fine_ownership_mode` defaults to `'ask'`, requiring explicit user choice (`customer_owned` vs `outright_purchase`) on every deposit so metal ownership is never silently assumed. | **Implemented (Phase 6)** |
| `OQ-P6-02` | **Automatic background local backups** | Manual verified backups via `VACUUM INTO` work identically on Windows and Android. Scheduled automatic background backups are deferred to platform-specific scheduler work after MVP review because Android WorkManager / Windows Task Scheduler require OS-level permissions and lifecycle testing. | **Documented Limitation (Phase 6)** |
| `OQ-P7-01` | **Real Supabase Cloud Project & Two-User RLS Verification** | SQL migrations, RLS policies, auth, and `SyncEngine` are implemented and verified with **mocked** tests only. Live testing against a real Supabase project with two separate authenticated users and a `viewer` account is **still required** before declaring Phase 7 production-ready. | **Pending User Supabase Setup** |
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
