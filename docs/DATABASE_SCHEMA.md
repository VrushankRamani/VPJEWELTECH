# Database Schema & Entity-Relationship Design

**Project:** Silver Wholesale Manufacturing Management System (`silvershop_management`)
**Phase:** Phases 0–8 Complete (`v7` live; Local MVP & Hardening baseline verified)
**Databases:** Local SQLite (primary offline source) + Supabase PostgreSQL (optional cloud sync)
**Status:** Approved baseline (`v1.0.0-local-baseline`; Windows build and live Supabase SQL execution pending environment setup)

---

## 1. Conventions & Precision Rules

1. **Primary keys:** Client-generated UUID v4 (`TEXT` in SQLite, `UUID` in PostgreSQL).
2. **Multi-business isolation:** Every business-owned table includes `business_id TEXT NOT NULL REFERENCES businesses(id)`.
3. **Standard sync & audit metadata** (present on all synced domain tables):
   - `created_at` (ISO-8601 UTC string in SQLite, `TIMESTAMPTZ` in PostgreSQL)
   - `updated_at` (ISO-8601 UTC string in SQLite, `TIMESTAMPTZ` in PostgreSQL)
   - `created_by` (profile UUID, nullable only for system seed)
   - `updated_by` (profile UUID, nullable)
   - `sync_status` (`'local_only' | 'pending' | 'synced' | 'failed' | 'conflict'`, default `'pending'`)
   - `version` (`INTEGER NOT NULL DEFAULT 1`, incremented on allowed edits for conflict detection)
   - `is_deleted` / `deleted_at` / `deleted_by` **only** where soft-deactivation is allowed (master records). Financial, ledger, stock, rate-lock, and issued invoice tables are **never deleted** — they use `status = 'cancelled' | 'reversed'`.
4. **No floating-point money or weights:**
   - Money: `INTEGER` / `BIGINT` in **paise** (`1 INR = 100 paise`). Suffix: `_paise`.
   - Rates per gram: `INTEGER` / `BIGINT` in **1/10,000 INR per gram** (`0.0001 ₹/g`). Suffix: `_rate_e4_per_g`.
   - Rates per kg: `INTEGER` / `BIGINT` in **paise per kg**. Suffix: `_rate_paise_per_kg`.
   - Weights: `INTEGER` / `BIGINT` in **milligrams** (`1 g = 1,000 mg`, `1 kg = 1,000,000 mg`). Suffix: `_mg`.
   - Touch / fineness (out of 1000): `INTEGER` scaled ×100 (e.g., `925` = `92500`, `999.00` = `99900`, `999.50` = `99950`). Range check: `1 <= touch_scaled <= 100000`. Suffix: `_touch_scaled`.
   - Percentages (markup, deduction, GST): `INTEGER` basis points (`1% = 100 bps`, `2.5% = 250 bps`). Suffix: `_bps`.
5. **SQLite pragmas required on open:**
   - `PRAGMA foreign_keys = ON;`
   - `PRAGMA journal_mode = WAL;` (where supported)
   - `PRAGMA busy_timeout = 5000;`

---

## 2. Entity-Relationship Diagram (Mermaid)

```mermaid
erDiagram
    businesses ||--|| business_settings : configures
    businesses ||--o{ business_members : has
    profiles ||--o{ business_members : joins
    businesses ||--o{ customers : owns
    businesses ||--o{ suppliers : owns
    businesses ||--o{ product_categories : owns
    product_categories ||--o{ products : groups
    businesses ||--o{ products : owns

    customers ||--o{ orders : places
    orders ||--|{ order_items : contains
    products ||--o{ order_items : referenced_in

    orders ||--o{ production_batches : fulfills
    production_batches ||--o{ production_inputs : consumes
    production_batches ||--o{ production_outputs : produces
    businesses ||--o{ stock_movements : tracks
    orders ||--o{ packing_records : packs

    customers ||--o{ invoices : billed_to
    orders ||--o{ invoices : billed_from
    invoices ||--|{ invoice_items : contains
    products ||--o{ invoice_items : billed_item

    customers ||--o{ payments : makes
    payments ||--o{ payment_allocations : allocates
    invoices ||--o{ payment_allocations : receives
    customers ||--o{ ledger_entries : records

    invoices ||--o{ returns : returned_against
    returns ||--|{ return_items : contains
    returns ||--o{ credit_notes : generates
    invoices ||--o{ credit_notes : adjusts

    businesses ||--o{ silver_rates : stores
    businesses ||--o{ rate_rules : defines
    customers ||--o{ rate_locks : locks
    customers ||--o{ fine_silver_deposits : deposits
    rate_locks ||--o{ fine_silver_deposits : prices
    fine_silver_deposits ||--o{ fine_silver_allocations : consumes
    orders ||--o{ fine_silver_allocations : settles
    fine_silver_deposits ||--o{ fine_silver_movements : tracks
```

---

## 3. Core Tables (All 33 Plan Tables + Document Sequences)

### 3.1 Multi-Business, Users & Settings

1. **`businesses`**
   - `id` (PK), `name`, `legal_name`, `address`, `city`, `state`, `pin_code`, `phone`, `email`, `gstin`, `logo_path`, `is_active`, metadata (`created_at`, `updated_at`, `sync_status`, `version`).
2. **`profiles`**
   - `id` (PK, matches `auth.users.id` when cloud-linked), `full_name`, `email`, `phone`, `is_local_only`, metadata.
3. **`business_members`**
   - `id` (PK), `business_id` (FK → `businesses`), `profile_id` (FK → `profiles`), `role` (`'owner' | 'manager' | 'employee'`), `is_active`, `UNIQUE(business_id, profile_id)`, metadata.
4. **`business_settings`**
   - `business_id` (PK, FK → `businesses`), `currency_code` (default `'INR'`), `default_weight_unit` (`'g' | 'kg'`), `enable_gst` (bool), `default_gst_bps`, `gst_mode` (`'intra_state' | 'inter_state' | 'configurable'`), `invoice_prefix`, `order_prefix`, `batch_prefix`, `receipt_prefix`, `default_markup_bps`, `default_deduction_bps`, `default_making_charge_mode`, `default_making_charge_paise`, `default_wastage_bps`, `rounding_policy` (`'half_up' | 'half_even' | 'floor' | 'ceil'`), `default_payment_terms_days`, `enable_raw_material_tracking`, `enable_wip_tracking`, `allow_negative_stock_override`, `enable_customer_specific_rates`, `bill_footer_terms`, `stale_rate_threshold_minutes`, metadata.
   - *Important:* `device_series_code` is intentionally **not** stored in synced `business_settings` so syncing settings between two devices never overwrites another device's offline invoice prefix (`BILL-08`).
5. **`app_settings`** (device-local, **not** synced to cloud)
   - `key` (PK), `value`, `updated_at`. Stores active business ID, `device_series_code` (for offline numbering, e.g. `D1`, `D2`), last sync timestamp, pull cursor, backup directory/schedule preferences, theme mode.

### 3.2 Master Data

6. **`customers`**
   - `id` (PK), `business_id` (FK), `customer_code`, `business_name`, `contact_person`, `phone`, `alt_phone`, `email`, `gstin`, `billing_address`, `shipping_address` (records only — no delivery tracking), `city`, `state`, `pin_code`, `opening_balance_paise` (signed: positive = customer owes business, negative = advance; **Phase 6 note:** reconcile against `ledger_entries` without double-counting), `credit_limit_paise` (nullable), `payment_terms_days`, `notes`, `is_active`, metadata.
   - Index: `(business_id, business_name)`, `(business_id, phone)`, `(business_id, is_active)`.
   - Rule: Cannot delete a customer with linked orders/invoices/payments/ledger/fine-silver rows; deactivate instead.
7. **`suppliers`** *(included in schema per Section 7; UI scope confirmed in `OPEN_QUESTIONS.md`)*
   - `id` (PK), `business_id` (FK), `name`, `contact_person`, `phone`, `email`, `gstin`, `address`, `city`, `state`, `pin_code`, `notes`, `is_active`, metadata.
8. **`product_categories`**
   - `id` (PK), `business_id` (FK), `name`, `description`, `is_active`, metadata.
   - `UNIQUE(business_id, name)`.
9. **`products`**
   - `id` (PK), `business_id` (FK), `category_id` (FK → `product_categories`, nullable), `sku`, `name`, `description`, `image_path`, `default_touch_scaled`, `weight_basis` (`'gross' | 'net' | 'fine'`), `default_unit` (`'g' | 'kg' | 'pcs'`), `track_quantity` (bool), `default_piece_weight_mg` (nullable), `default_rate_basis` (`'per_gram' | 'per_kg' | 'per_piece'`), `default_making_charge_mode`, `default_making_charge_paise`, `default_making_charge_bps`, `is_active`, metadata.
   - `UNIQUE(business_id, sku)` (where sku not null).

### 3.3 Orders, Manufacturing, Inventory & Packing

10. **`orders`**
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `order_number`, `order_date`, `expected_completion_date` (nullable), `status` (`'draft' | 'confirmed' | 'in_manufacturing' | 'partially_ready' | 'ready_for_packing' | 'packed' | 'completed' | 'cancelled'`), `rate_rule_type` (`'at_order' | 'at_billing' | 'rate_lock'`), `rate_lock_id` (nullable `TEXT`; indexed via `idx_orders_rate_lock` and validated inside repository transactions rather than rebuilding `orders` for a SQL FK), `agreed_base_rate_e4_per_g` (nullable), `agreed_markup_bps` (nullable), `agreed_selling_rate_e4_per_g` (nullable), `notes`, metadata.
    - `UNIQUE(business_id, order_number)`.
11. **`order_items`**
    - `id` (PK), `business_id` (FK), `order_id` (FK → `orders`), `product_id` (FK → `products`), `quantity`, `target_piece_weight_mg`, `target_gross_weight_mg`, `touch_scaled`, `fine_weight_mg`, `produced_quantity`, `produced_weight_mg`, `billed_quantity`, `billed_weight_mg`, `rate_basis`, `making_charge_mode`, `making_charge_paise`, `notes`, metadata.
12. **`production_batches`**
    - `id` (PK), `business_id` (FK), `order_id` (FK → `orders`, nullable), `batch_number`, `production_date`, `responsible_person`, `status` (`'draft' | 'completed' | 'cancelled'`), `total_input_mg`, `total_output_mg`, `recoverable_scrap_mg`, `process_loss_mg`, `other_adjustment_mg`, `unexplained_diff_mg` (computed/stored for reconciliation check; never auto-posted), `adjustment_reason`, `notes`, metadata.
    - `UNIQUE(business_id, batch_number)`.
13. **`production_inputs`**
    - `id` (PK), `business_id` (FK), `batch_id` (FK → `production_batches`), `material_type` (`'raw_silver' | 'scrap' | 'wip' | 'customer_fine_silver'`), `product_id` (nullable), `gross_weight_mg`, `touch_scaled`, `fine_weight_mg`, `quantity`, `notes`, metadata.
14. **`production_outputs`**
    - `id` (PK), `business_id` (FK), `batch_id` (FK → `production_batches`), `order_item_id` (FK → `order_items`, nullable), `product_id` (FK → `products`), `output_type` (`'finished_goods' | 'recoverable_scrap' | 'wip'`), `quantity`, `gross_weight_mg`, `touch_scaled`, `fine_weight_mg`, `notes`, metadata.
15. **`stock_movements`** *(append-only ledger)*
    - `id` (PK), `business_id` (FK), `movement_date`, `stock_bucket` (`'raw_silver' | 'wip' | 'finished_goods' | 'recoverable_scrap' | 'customer_fine_silver'`), `product_id` (FK, nullable), `customer_id` (FK, nullable — for customer-owned silver), `movement_type` (`'opening' | 'purchase' | 'mfg_consumption' | 'mfg_output' | 'sale' | 'return_restock' | 'scrap_recovery' | 'adjustment' | 'reversal'`), `direction` (`'in' | 'out'`), `quantity_delta` (signed int), `weight_delta_mg` (signed int), `touch_scaled`, `fine_weight_delta_mg`, `source_type`, `source_id`, `reversal_of_id` (nullable), `override_reason` (nullable — required if negative stock override), `idempotency_key` (UNIQUE), `created_by`, `created_at`, `sync_status`.
    - Index: `(business_id, stock_bucket, product_id, movement_date)`.
16. **`packing_records`**
    - `id` (PK), `business_id` (FK), `order_id` (FK → `orders`), `order_item_id` (FK → `order_items`, nullable), `packed_date`, `packed_quantity`, `packed_weight_mg`, `packet_count` (nullable), `status` (`'ready' | 'packed'`), `notes`, `packed_by`, metadata.
    - *Explicitly excludes transporter, LR, courier, GPS, or delivery tracking fields.*

### 3.4 Billing, Payments, Ledger & Returns

17. **`invoices`** *(immutable snapshot once `status = 'issued'`)*
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `order_id` (FK → `orders`, nullable), `invoice_number`, `invoice_date`, `due_date`, `is_gst_invoice` (bool), `status` (`'draft' | 'issued' | 'cancelled'`), `business_snapshot_json` (name, address, GSTIN, phone), `customer_snapshot_json` (name, address, GSTIN, phone, city/state), `rate_snapshot_json` (base rate, markup %, selling rate, source, timestamp, rate_lock_id if used), `subtotal_paise`, `discount_paise`, `taxable_value_paise`, `cgst_paise`, `sgst_paise`, `igst_paise`, `round_off_paise`, `total_paise`, `payment_terms_days`, `notes`, `terms_snapshot`, `cancellation_reason`, `cancelled_at`, `cancelled_by`, `idempotency_key` (UNIQUE), metadata.
    - `UNIQUE(business_id, invoice_number)`.
    - *Note:* `amount_paid` and `balance_due` are **derived** from `payment_allocations` and `credit_notes` (never drifting stored fields), though cached for display only in queries.
18. **`invoice_items`** *(immutable snapshot once parent invoice is issued)*
    - `id` (PK), `business_id` (FK), `invoice_id` (FK → `invoices`), `order_item_id` (FK, nullable), `product_id` (FK), `product_name_snapshot`, `sku_snapshot`, `hsn_code` (nullable), `quantity`, `gross_weight_mg`, `touch_scaled`, `fine_weight_mg`, `rate_basis`, `base_rate_e4_per_g`, `markup_bps`, `applied_rate_e4_per_g`, `rate_rule_snapshot_json`, `metal_value_paise`, `making_charge_paise`, `wastage_charge_paise`, `other_charge_paise`, `discount_paise`, `taxable_value_paise`, `gst_bps`, `gst_paise`, `line_total_paise`, metadata.
19. **`payments`** *(append-only; corrections via reversal)*
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `payment_number`, `payment_date`, `amount_paise` (> 0), `method` (`'cash' | 'bank_transfer' | 'upi' | 'cheque' | 'other' | 'metal_settlement'`), `reference_no`, `notes`, `status` (`'posted' | 'reversed'`), `reversal_of_id` (nullable), `idempotency_key` (UNIQUE), metadata.
20. **`payment_allocations`** *(append-only)*
    - `id` (PK), `business_id` (FK), `payment_id` (FK → `payments`), `invoice_id` (FK → `invoices`), `allocated_paise` (> 0), `allocated_at`, `created_by`, `sync_status`.
    - *Note:* `unallocated_advance = payment.amount_paise - SUM(payment_allocations.allocated_paise)`.
21. **`ledger_entries`** *(append-only financial ledger — separate from fine silver)*
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `entry_date`, `entry_type` (`'opening_balance' | 'invoice_debit' | 'payment_credit' | 'credit_note' | 'debit_note' | 'adjustment' | 'reversal'`), `debit_paise` (>= 0), `credit_paise` (>= 0), `source_type`, `source_id`, `description`, `reversal_of_id` (nullable), `idempotency_key` (UNIQUE), `created_by`, `created_at`, `sync_status`.
    - Index: `(business_id, customer_id, entry_date)`.
22. **`returns`**
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `invoice_id` (FK → `invoices`), `order_id` (FK → `orders`, nullable), `return_number`, `return_date`, `reason_category` (`'defect' | 'wrong_item' | 'excess' | 'other'`), `reason_notes`, `inspection_status` (`'pending' | 'inspected' | 'resolved'`), `replacement_order_id` (FK → `orders`, nullable), `status` (`'open' | 'resolved' | 'cancelled'`), metadata.
23. **`return_items`**
    - `id` (PK), `business_id` (FK), `return_id` (FK → `returns`), `invoice_item_id` (FK → `invoice_items`), `product_id` (FK), `returned_quantity`, `returned_weight_mg`, `touch_scaled`, `accepted_quantity`, `accepted_weight_mg`, `rejected_quantity`, `rejected_weight_mg`, `outcome` (`'restock' | 'repair' | 'rework' | 'scrap_reject' | 'replace' | 'credit_note'`), `inspection_notes`, metadata.
    - Constraint checked in repository transaction: `returned_quantity <= invoiced_quantity - previously_returned_qty` (unless authorized override).
24. **`credit_notes`** *(append-only financial adjustment)*
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `invoice_id` (FK → `invoices`, nullable), `return_id` (FK → `returns`, nullable), `credit_note_number`, `issue_date`, `amount_paise` (> 0), `reason`, `status` (`'issued' | 'cancelled'`), `idempotency_key` (UNIQUE), metadata.

### 3.5 Silver Rates, Rate Locks & Fine Silver Account

25. **`silver_rates`** *(append-only history)*
    - `id` (PK), `business_id` (FK), `source_type` (`'manual' | 'provider'`), `source_name`, `purity_benchmark` (e.g., `'999' | '995' | 'custom'`), `unit` (`'kg' | 'g'`), `base_rate_paise_per_kg`, `base_rate_e4_per_g`, `markup_bps_applied`, `effective_selling_e4_per_g`, `fetched_at`, `effective_date`, `status` (`'active' | 'superseded' | 'invalid'`), `override_reason` (nullable), `created_by`, `created_at`, `sync_status`.
    - Check: `base_rate_paise_per_kg > 0` and `base_rate_e4_per_g > 0`.
26. **`rate_rules`** *(configurable markup overrides)*
    - `id` (PK), `business_id` (FK), `scope_type` (`'default' | 'category' | 'product' | 'customer' | 'customer_product'`), `scope_id` (nullable), `markup_bps`, `effective_from`, `effective_to` (nullable), `is_active`, `notes`, metadata.
27. **`rate_locks`** *(immutable agreed rate once active; remaining tracked via movements/allocations or versioned consumption)*
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `lock_number`, `metal` (default `'silver'`), `purity_basis` (e.g., `'999'`), `locked_rate_paise_per_kg`, `locked_rate_e4_per_g`, `rate_source_ref`, `locked_at`, `total_weight_mg` (nullable), `total_value_paise` (nullable), `adjustment_bps`, `status` (`'available' | 'partially_used' | 'fully_used' | 'cancelled'`), `notes`, `created_by`, metadata.
    - *Note:* Remaining locked weight/value is computed from allocations/uses rather than losing original lock totals.
28. **`fine_silver_deposits`** *(separate lot per deposit; immutable once confirmed)*
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `receipt_number`, `received_at`, `holding_type` (`'customer_owned' | 'purchased_outright' | 'unspecified'`), `gross_weight_mg` (> 0), `touch_scaled` (`1..100000`), `assay_note`, `verified_touch_scaled` (nullable), `fine_weight_mg`, `rate_lock_id` (FK → `rate_locks`, nullable), `agreed_rate_e4_per_g` (nullable), `rate_basis`, `deduction_bps`, `deduction_paise`, `gross_fine_value_paise`, `accepted_value_paise`, `notes`, `status` (`'active' | 'partially_used' | 'fully_used' | 'cancelled'`), `idempotency_key` (UNIQUE), metadata.
    - `UNIQUE(business_id, receipt_number)`.
29. **`fine_silver_allocations`** *(lot-level consumption against orders/invoices)*
    - `id` (PK), `business_id` (FK), `deposit_id` (FK → `fine_silver_deposits`), `order_id` (FK → `orders`, nullable), `invoice_id` (nullable `TEXT`; indexed via `idx_fine_silver_allocations_invoice` in `v5` and validated in repository code), `consumed_fine_weight_mg` (> 0), `consumed_value_paise`, `settlement_type` (`'metal_against_order' | 'explicit_cash_settlement'`), `linked_payment_id` (nullable `TEXT`; indexed via `idx_fine_silver_allocations_payment` in `v6` and validated in repository code), `allocated_at`, `notes`, `idempotency_key` (UNIQUE), `created_by`, `sync_status`.
    - *Rule:* Never affects `ledger_entries` (cash ledger) unless `settlement_type = 'explicit_cash_settlement'` explicitly creates a linked payment/settlement record.
30. **`fine_silver_movements`** *(append-only metal ledger)*
    - `id` (PK), `business_id` (FK), `customer_id` (FK → `customers`), `deposit_id` (FK → `fine_silver_deposits`), `movement_date`, `movement_type` (`'deposit' | 'allocation' | 'return' | 'adjustment' | 'reversal'`), `fine_weight_delta_mg` (signed), `value_delta_paise` (signed), `source_type`, `source_id`, `reversal_of_id` (nullable), `notes`, `idempotency_key` (UNIQUE), `created_by`, `created_at`, `sync_status`.

### 3.6 Sync, Conflicts, Audit & Offline Numbering

31. **`sync_outbox`** *(device-local queue)*
    - `id` (PK), `sequence_no` (`INTEGER` monotonic local order), `business_id`, `entity_type`, `entity_id`, `operation` (`'insert' | 'update' | 'rpc'`), `payload_json`, `idempotency_key` (UNIQUE), `status` (`'pending' | 'in_flight' | 'synced' | 'failed' | 'conflict'`), `retry_count`, `next_retry_at`, `last_error`, `created_at`, `synced_at`.
32. **`sync_conflicts`** *(device-local + optional cloud audit)*
    - `id` (PK), `business_id`, `entity_type`, `entity_id`, `local_payload_json`, `server_payload_json`, `conflict_reason`, `status` (`'open' | 'resolved_local' | 'resolved_server' | 'resolved_manual'`), `resolved_by`, `resolved_at`, `resolution_notes`, `created_at`.
33. **`audit_logs`** *(append-only)*
    - `id` (PK), `business_id`, `actor_profile_id`, `action` (e.g., `'rate_override'`, `'invoice_cancel'`, `'stock_override'`, `'fine_silver_adjust'`, `'backup_restore'`), `entity_type`, `entity_id`, `before_json`, `after_json`, `reason`, `device_code`, `created_at`, `sync_status`.
34. **`document_sequences`** *(proposed helper for collision-free offline numbering)*
    - `business_id`, `doc_type` (`'invoice' | 'order' | 'batch' | 'payment' | 'credit_note' | 'return' | 'fine_receipt' | 'rate_lock'`), `series_prefix` (e.g., `'INV-2627-D1-'`), `last_number`, `PRIMARY KEY(business_id, doc_type, series_prefix)`.
    - *Note:* Each device gets a distinct `device_series_code` (e.g., `D1`, `D2`) when multi-device sync is enabled so offline devices never collide (`BILL-08`). Alternative server-allocated numbering can be discussed in `OPEN_QUESTIONS.md`.

---

## 4. Migration Strategy

- **SQLite:** Sequential integer `schemaVersion` managed by `DatabaseMigrator` (wrapping each migration inside a transaction). Every schema change ships with a forward migration `vN -> v(N+1)` and an automated migration test from prior versions.
  - Proposed split: `v1` creates foundation tables (or full initial schema) so Phase 1–6 add tables cleanly without breaking existing local databases.
- **Supabase PostgreSQL:** Versioned SQL files under `supabase/migrations/` (Phase 7) mirroring the PostgreSQL types (`UUID`, `BIGINT`, `TIMESTAMPTZ`, `JSONB`), constraints, indexes, idempotent RPC functions, and RLS policies.

---

## 5. Supabase RLS Policy Outline (Phase 7)

Helper SQL function:

```sql
CREATE OR REPLACE FUNCTION is_business_member(target_business_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.business_members
    WHERE business_id = target_business_id
      AND profile_id = auth.uid()
      AND is_active = true
  );
$$;
```

- All business-owned tables enable RLS: `ALTER TABLE <table> ENABLE ROW LEVEL SECURITY;`
- `SELECT` / `INSERT` / allowed `UPDATE` require `is_business_member(business_id)`.
- Lock down `business_members` writes strictly: users must **never** be able to insert or promote themselves into another business. Only an existing active `'owner'` of `target_business_id` (or a controlled server-side invitation/business-creation RPC) may insert/update/deactivate `business_members` rows.
- Destructive `DELETE` policies are omitted on financial, ledger, invoice, payment, stock, rate-lock, and audit tables.
- Privileged actions (e.g., negative stock override, markup/settings changes, invoice cancellation) additionally check `role IN ('owner', 'manager')`.
