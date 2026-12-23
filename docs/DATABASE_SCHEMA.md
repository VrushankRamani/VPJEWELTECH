# Database Schema & Migration Design

> **Status:** Phase 0 Approved • **SQLite Migrations Implemented:** `v1`–`v8` (no `v9` schema migration needed in Phase 8: composite `(business_id, ...)` indexes already cover Dashboard & Report queries; Phase 8 auto-backup settings live in `app_settings`). **Supabase PostgreSQL SQL Ready (Not Yet Executed on Live Cloud):** `supabase/migrations/202612220001_phase7_schema.sql` and `202612220002_phase7_rls_and_rpcs.sql` with RLS, safe `SECURITY DEFINER` helpers, `processed_sync_operations` idempotency, and `apply_sync_operation` / `pull_sync_changes` RPCs.
> **Source of Truth:** [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md)
> **Local Engine:** SQLite 3 via `sqflite` + `sqflite_common_ffi` (plain SQLite for college/MVP; revisit encryption before commercial deployment)
> **Cloud Engine (Phase 7):** Supabase PostgreSQL + Row Level Security (RLS)

---

## 1. Schema Conventions

### Common Columns on Every Business-Owned Table
| Column | SQLite Type | Postgres Type | Purpose |
| --- | --- | --- | --- |
| `id` | `TEXT PRIMARY KEY` | `UUID PRIMARY KEY` | Client-generated UUID |
| `business_id` | `TEXT NOT NULL REFERENCES businesses(id)` | `UUID NOT NULL REFERENCES businesses(id)` | Mandatory tenant partition key |
| `UNIQUE (business_id, id)` | Composite unique constraint | Composite unique constraint | Enables **tenant-safe composite foreign keys** from child tables |
| `created_at` | `TEXT NOT NULL` | `TIMESTAMPTZ NOT NULL` | UTC ISO-8601 timestamp |
| `updated_at` | `TEXT NOT NULL` | `TIMESTAMPTZ NOT NULL` | UTC ISO-8601 timestamp |
| `server_updated_at` | `TEXT` | `TIMESTAMPTZ NOT NULL DEFAULT now()` | Cloud delta-sync cursor (assigned by Postgres) |
| `created_by` | `TEXT REFERENCES profiles(id)` | `UUID REFERENCES profiles(id)` | Creator profile ID |
| `updated_by` | `TEXT REFERENCES profiles(id)` | `UUID REFERENCES profiles(id)` | Last editor profile ID |
| `row_version` | `INTEGER NOT NULL DEFAULT 1` | `INTEGER NOT NULL DEFAULT 1` | Optimistic concurrency version for mutable records |
| `sync_status` | `TEXT NOT NULL DEFAULT 'pending'` | *(local only — not stored on server)* | `'pending' \| 'syncing' \| 'synced' \| 'failed' \| 'conflict'` |
| `is_deleted` | `INTEGER NOT NULL DEFAULT 0` | `BOOLEAN NOT NULL DEFAULT false` | Soft-delete flag (never used to silently delete financial records) |
| `deleted_at` | `TEXT` | `TIMESTAMPTZ` | Soft-delete timestamp |

### Tenant-Safe Composite Foreign Keys
Every relationship between two business-owned tables uses:
```sql
FOREIGN KEY (business_id, <parent_id>) REFERENCES <parent_table>(business_id, id)
```
This guarantees at the **database layer** (not just in UI/repositories) that a child record belonging to Business A can never reference a parent record belonging to Business B. Nullable foreign keys (e.g. `order_id IS NULL`) are permitted under SQLite/PostgreSQL `MATCH SIMPLE` semantics when the child FK column is `NULL`.

### Numeric Precision Suffixes
- `*_paise`: integer minor INR units (`₹1.00 = 100`)
- `*_paise_per_kg`: integer INR/kg scaled by `100` (`₹150,000.00/kg = 15000000`)
- `*_micro_inr_per_g`: integer INR/g scaled by `1,000,000` (`₹153.00/g = 153000000`)
- `*_mg`: integer milligrams (`1 g = 1,000 mg`, `1 kg = 1,000,000 mg`)
- `*_touch_x100`: integer fineness per 1000 scaled by `100` (`925 = 92500`, `999.5 = 99950`, range `0..100000`)
- `*_pct_x10000`: integer percentage scaled by `10,000` (`2% = 20000`, `1.5% = 15000`, `0.125% = 1250`)

### SQLite Runtime Pragmas
```sql
PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
PRAGMA busy_timeout = 5000;
```

---

## 2. Core Tables (SQLite DDL — Composite Tenant-Safe Keys)

### 2.1 Migration Metadata & Local App Settings
```sql
CREATE TABLE schema_migrations (
  version INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  applied_at TEXT NOT NULL
);

CREATE TABLE app_settings (
  key TEXT PRIMARY KEY,
  value TEXT,
  updated_at TEXT NOT NULL
);
-- Stores: device_id (stable UUID), active_business_id, active_profile_id,
-- last_successful_sync_at, backup_directory, auto_backup_enabled,
-- auto_backup_interval_hours (default '24'), backup_retention_count (default '7'), theme_mode
```

### 2.2 Multi-Business, Users, Members, Devices, Settings & Sequences
```sql
CREATE TABLE businesses (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  legal_name TEXT,
  address TEXT,
  city TEXT,
  state TEXT,
  pin_code TEXT,
  phone TEXT,
  alternate_phone TEXT,
  email TEXT,
  gstin TEXT,
  logo_path TEXT,
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT
);

CREATE TABLE profiles (
  id TEXT PRIMARY KEY,
  auth_user_id TEXT UNIQUE,          -- NULL in local-only mode; Supabase auth.users.id in cloud (1:1 owner link)
  full_name TEXT NOT NULL,
  email TEXT,
  phone TEXT,
  is_local_only INTEGER NOT NULL DEFAULT 1 CHECK (is_local_only IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict'))
);

CREATE TABLE business_members (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  profile_id TEXT NOT NULL REFERENCES profiles(id),
  role TEXT NOT NULL CHECK (role IN ('platform_admin', 'owner', 'manager', 'employee')),
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id),
  UNIQUE (business_id, profile_id)
);

CREATE TABLE business_settings (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL UNIQUE REFERENCES businesses(id),
  currency_code TEXT NOT NULL DEFAULT 'INR',
  default_weight_unit TEXT NOT NULL DEFAULT 'g' CHECK (default_weight_unit IN ('g', 'kg')),
  gst_enabled INTEGER NOT NULL DEFAULT 0 CHECK (gst_enabled IN (0, 1)),
  default_gst_rate_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_gst_rate_pct_x10000 >= 0),
  invoice_prefix TEXT NOT NULL DEFAULT 'INV',
  -- NOTE: invoice_next_number intentionally removed; document_sequences is the SOLE source of truth.
  invoice_footer_terms TEXT,
  default_silver_markup_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_silver_markup_pct_x10000 >= 0),
  default_fine_deduction_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_fine_deduction_pct_x10000 >= 0),
  default_making_charge_method TEXT NOT NULL DEFAULT 'per_gram',
  default_wastage_method TEXT NOT NULL DEFAULT 'none',
  rounding_mode TEXT NOT NULL DEFAULT 'half_up' CHECK (rounding_mode IN ('half_up', 'half_even', 'floor', 'ceil')),
  invoice_total_rounding TEXT NOT NULL DEFAULT 'none' CHECK (invoice_total_rounding IN ('none', 'nearest_rupee')),
  default_payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (default_payment_terms_days >= 0),
  default_credit_limit_paise INTEGER CHECK (default_credit_limit_paise IS NULL OR default_credit_limit_paise >= 0),
  raw_material_tracking_enabled INTEGER NOT NULL DEFAULT 1 CHECK (raw_material_tracking_enabled IN (0, 1)),
  wip_tracking_enabled INTEGER NOT NULL DEFAULT 0 CHECK (wip_tracking_enabled IN (0, 1)),
  customer_specific_pricing_enabled INTEGER NOT NULL DEFAULT 0 CHECK (customer_specific_pricing_enabled IN (0, 1)),
  allow_negative_stock_override INTEGER NOT NULL DEFAULT 0 CHECK (allow_negative_stock_override IN (0, 1)), -- owner role only
  stale_rate_threshold_hours INTEGER NOT NULL DEFAULT 12 CHECK (stale_rate_threshold_hours > 0),
  auto_backup_enabled INTEGER NOT NULL DEFAULT 1 CHECK (auto_backup_enabled IN (0, 1)),
  auto_backup_frequency_days INTEGER NOT NULL DEFAULT 1 CHECK (auto_backup_frequency_days >= 1), -- default daily
  backup_retention_count INTEGER NOT NULL DEFAULT 7 CHECK (backup_retention_count >= 1),       -- retain last 7
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
  UNIQUE (business_id, id)
);

-- Stable device UUID + unique human-readable device_code per business.
-- IMPORTANT: Independently offline devices MUST be assigned distinct device_code values (e.g. 'W1', 'A1')
-- so device-prefixed invoice/document numbers can never collide when synced.
CREATE TABLE registered_devices (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  device_uuid TEXT NOT NULL,
  device_code TEXT NOT NULL CHECK (length(trim(device_code)) >= 1 AND device_code = upper(device_code)),
  device_name TEXT NOT NULL,
  platform TEXT NOT NULL CHECK (platform IN ('windows', 'android', 'other')),
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
  UNIQUE (business_id, id),
  UNIQUE (business_id, device_uuid),
  UNIQUE (business_id, device_code)
);

-- SOLE source of truth for invoice and document numbering.
-- Formatted example: INV-2627-W1-0001
CREATE TABLE document_sequences (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  doc_type TEXT NOT NULL CHECK (doc_type IN ('invoice', 'order', 'batch', 'fine_receipt', 'payment', 'return', 'credit_note')),
  fiscal_year TEXT NOT NULL DEFAULT '',           -- e.g. '2627'; non-null so UNIQUE constraint strictly prevents duplicates
  device_code TEXT NOT NULL CHECK (length(trim(device_code)) >= 1 AND device_code = upper(device_code)),
  prefix TEXT NOT NULL,
  next_number INTEGER NOT NULL DEFAULT 1 CHECK (next_number >= 1),
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
  UNIQUE (business_id, id),
  UNIQUE (business_id, doc_type, fiscal_year, device_code),
  FOREIGN KEY (business_id, device_code) REFERENCES registered_devices(business_id, device_code)
);
```

**Transactional Sequence Allocation Rule:**
Inside a single SQLite write transaction (`db.transaction`, serialized by SQLite writer lock):
1. `INSERT OR IGNORE` the sequence row for `(business_id, doc_type, fiscal_year, device_code)`.
2. Read `prefix` and `next_number`.
3. `UPDATE document_sequences SET next_number = next_number + 1, updated_at = ?, sync_status = 'pending' WHERE id = ?`.
4. Format `<prefix>-<fiscal_year>-<device_code>-<zero_padded_4+>` (omitting `<fiscal_year>-` if blank).
5. Insert the target document (`invoice`, `order`, etc.) in the **same transaction**. If document insertion fails, the sequence increment rolls back cleanly.

### 2.3 Master Data (Customers, Suppliers, Categories, Products)
*(Note: Suppliers UI is deferred from main navigation for MVP; schema retained for future phase.)*
```sql
CREATE TABLE customers (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  customer_code TEXT,
  name TEXT NOT NULL,
  contact_person TEXT,
  phone TEXT NOT NULL,
  alternate_phone TEXT,
  email TEXT,
  gstin TEXT,
  billing_address TEXT,
  shipping_address TEXT,
  city TEXT,
  state TEXT,
  pin_code TEXT,
  opening_balance_paise INTEGER NOT NULL DEFAULT 0,
  credit_limit_paise INTEGER CHECK (credit_limit_paise IS NULL OR credit_limit_paise >= 0),
  payment_terms_days INTEGER,
  notes TEXT,
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id)
);

CREATE TABLE suppliers (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  name TEXT NOT NULL,
  contact_person TEXT,
  phone TEXT,
  alternate_phone TEXT,
  email TEXT,
  gstin TEXT,
  address TEXT,
  city TEXT,
  state TEXT,
  pin_code TEXT,
  notes TEXT,
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id)
);

CREATE TABLE product_categories (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  name TEXT NOT NULL,
  description TEXT,
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id),
  UNIQUE (business_id, name)
);

CREATE TABLE products (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  category_id TEXT,
  sku TEXT NOT NULL,
  name TEXT NOT NULL,
  description TEXT,
  image_path TEXT,
  default_touch_x100 INTEGER CHECK (default_touch_x100 IS NULL OR (default_touch_x100 >= 0 AND default_touch_x100 <= 100000)),
  weight_basis TEXT NOT NULL DEFAULT 'gross' CHECK (weight_basis IN ('gross', 'fine', 'per_piece')),
  default_unit TEXT NOT NULL DEFAULT 'g' CHECK (default_unit IN ('g', 'kg')),
  default_piece_weight_mg INTEGER CHECK (default_piece_weight_mg IS NULL OR default_piece_weight_mg >= 0),
  track_quantity INTEGER NOT NULL DEFAULT 1 CHECK (track_quantity IN (0, 1)),
  rate_basis TEXT NOT NULL DEFAULT 'per_gram' CHECK (rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
  default_making_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (default_making_charge_paise >= 0),
  default_making_charge_basis TEXT NOT NULL DEFAULT 'per_gram',
  default_wastage_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_wastage_pct_x10000 >= 0),
  hsn_code TEXT,
  gst_rate_pct_x10000 INTEGER CHECK (gst_rate_pct_x10000 IS NULL OR gst_rate_pct_x10000 >= 0),
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id),
  UNIQUE (business_id, sku),
  FOREIGN KEY (business_id, category_id) REFERENCES product_categories(business_id, id)
);
```

### 2.4 Silver Rates, Markup Rules & Rate Locks
```sql
CREATE TABLE silver_rates (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  source TEXT NOT NULL,
  source_reference TEXT,
  purity_benchmark TEXT NOT NULL,
  rate_paise_per_kg INTEGER NOT NULL CHECK (rate_paise_per_kg > 0),
  rate_micro_inr_per_g INTEGER NOT NULL CHECK (rate_micro_inr_per_g > 0),
  effective_at TEXT NOT NULL,
  fetched_at TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'superseded', 'manual_override')),
  override_reason TEXT,
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id)
);

CREATE TABLE rate_rules (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  scope TEXT NOT NULL CHECK (scope IN ('business_default', 'category', 'product', 'customer', 'customer_product')),
  customer_id TEXT,
  category_id TEXT,
  product_id TEXT,
  markup_pct_x10000 INTEGER NOT NULL CHECK (markup_pct_x10000 >= 0),
  deduction_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (deduction_pct_x10000 >= 0),
  making_charge_override_paise INTEGER,
  making_charge_override_basis TEXT,
  effective_from TEXT,
  effective_to TEXT,
  is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, category_id) REFERENCES product_categories(business_id, id),
  FOREIGN KEY (business_id, product_id) REFERENCES products(business_id, id)
);

CREATE TABLE rate_locks (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  lock_number TEXT NOT NULL,
  customer_id TEXT NOT NULL,
  metal TEXT NOT NULL DEFAULT 'silver',
  purity_benchmark TEXT NOT NULL,
  silver_rate_id TEXT,
  base_rate_paise_per_kg INTEGER CHECK (base_rate_paise_per_kg IS NULL OR base_rate_paise_per_kg > 0),
  markup_or_adj_pct_x10000 INTEGER NOT NULL DEFAULT 0,
  locked_rate_paise_per_kg INTEGER NOT NULL CHECK (locked_rate_paise_per_kg > 0),
  locked_rate_micro_inr_per_g INTEGER NOT NULL CHECK (locked_rate_micro_inr_per_g > 0),
  rate_source TEXT NOT NULL,
  locked_at TEXT NOT NULL,
  covered_weight_mg INTEGER CHECK (covered_weight_mg IS NULL OR covered_weight_mg > 0),
  covered_value_paise INTEGER CHECK (covered_value_paise IS NULL OR covered_value_paise > 0),
  remaining_weight_mg INTEGER CHECK (remaining_weight_mg IS NULL OR remaining_weight_mg >= 0),
  remaining_value_paise INTEGER CHECK (remaining_value_paise IS NULL OR remaining_value_paise >= 0),
  status TEXT NOT NULL DEFAULT 'available' CHECK (status IN ('available', 'partially_used', 'fully_used', 'cancelled')),
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, lock_number),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, silver_rate_id) REFERENCES silver_rates(business_id, id)
);
```

### 2.5 Orders, Manufacturing, Inventory & Packing
```sql
CREATE TABLE orders (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  order_number TEXT NOT NULL,
  customer_id TEXT NOT NULL,
  order_date TEXT NOT NULL,
  expected_completion_date TEXT,
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN (
    'draft', 'confirmed', 'in_manufacturing', 'partially_ready',
    'ready_for_packing', 'packed', 'completed', 'cancelled'
  )),
  rate_policy TEXT NOT NULL DEFAULT 'at_billing' CHECK (rate_policy IN ('at_order_confirmation', 'at_billing', 'manual_lock')),
  rate_lock_id TEXT,
  applied_base_rate_paise_per_kg INTEGER,
  applied_markup_pct_x10000 INTEGER,
  notes TEXT,
  cancellation_reason TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id),
  UNIQUE (business_id, order_number),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, rate_lock_id) REFERENCES rate_locks(business_id, id)
);

CREATE TABLE order_items (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  order_id TEXT NOT NULL,
  product_id TEXT NOT NULL,
  requested_qty INTEGER CHECK (requested_qty IS NULL OR requested_qty >= 0),
  target_weight_mg INTEGER CHECK (target_weight_mg IS NULL OR target_weight_mg >= 0),
  target_touch_x100 INTEGER CHECK (target_touch_x100 IS NULL OR (target_touch_x100 >= 0 AND target_touch_x100 <= 100000)),
  produced_qty INTEGER NOT NULL DEFAULT 0,
  produced_weight_mg INTEGER NOT NULL DEFAULT 0,
  packed_qty INTEGER NOT NULL DEFAULT 0,
  packed_weight_mg INTEGER NOT NULL DEFAULT 0,
  billed_qty INTEGER NOT NULL DEFAULT 0,
  billed_weight_mg INTEGER NOT NULL DEFAULT 0,
  agreed_rate_rule_id TEXT,
  agreed_making_charge_paise INTEGER,
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
  deleted_at TEXT,
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, order_id) REFERENCES orders(business_id, id),
  FOREIGN KEY (business_id, product_id) REFERENCES products(business_id, id),
  FOREIGN KEY (business_id, agreed_rate_rule_id) REFERENCES rate_rules(business_id, id)
);

CREATE TABLE production_batches (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  batch_number TEXT NOT NULL,
  order_id TEXT,
  production_date TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'in_progress' CHECK (status IN ('in_progress', 'completed', 'cancelled')),
  responsible_person TEXT,
  reconciliation_basis TEXT NOT NULL DEFAULT 'gross_weight' CHECK (reconciliation_basis IN ('gross_weight', 'fine_weight')),
  total_input_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_input_weight_mg >= 0),
  total_input_fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_input_fine_weight_mg >= 0),
  total_output_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_output_weight_mg >= 0),
  total_output_fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_output_fine_weight_mg >= 0),
  recoverable_scrap_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (recoverable_scrap_weight_mg >= 0),
  recoverable_scrap_fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (recoverable_scrap_fine_weight_mg >= 0),
  process_loss_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (process_loss_weight_mg >= 0),
  process_loss_fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (process_loss_fine_weight_mg >= 0),
  other_adjustment_weight_mg INTEGER NOT NULL DEFAULT 0,
  unexplained_diff_weight_mg INTEGER NOT NULL DEFAULT 0, -- displayed explicitly; never silently posted
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, batch_number),
  FOREIGN KEY (business_id, order_id) REFERENCES orders(business_id, id)
);

CREATE TABLE production_inputs (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  batch_id TEXT NOT NULL,
  material_bucket TEXT NOT NULL CHECK (material_bucket IN ('raw_silver', 'scrap', 'wip', 'customer_fine_silver')),
  product_id TEXT,
  gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
  touch_x100 INTEGER NOT NULL CHECK (touch_x100 >= 0 AND touch_x100 <= 100000),
  fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
  quantity INTEGER,
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, batch_id) REFERENCES production_batches(business_id, id),
  FOREIGN KEY (business_id, product_id) REFERENCES products(business_id, id)
);

CREATE TABLE production_outputs (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  batch_id TEXT NOT NULL,
  order_item_id TEXT,
  product_id TEXT,
  output_type TEXT NOT NULL CHECK (output_type IN ('finished_goods', 'recoverable_scrap', 'wip')),
  quantity INTEGER CHECK (quantity IS NULL OR quantity >= 0),
  gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
  touch_x100 INTEGER NOT NULL CHECK (touch_x100 >= 0 AND touch_x100 <= 100000),
  fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, batch_id) REFERENCES production_batches(business_id, id),
  FOREIGN KEY (business_id, order_item_id) REFERENCES order_items(business_id, id),
  FOREIGN KEY (business_id, product_id) REFERENCES products(business_id, id)
);

-- APPEND-ONLY stock movement ledger (business fields immutable; only sync_status & server_updated_at updatable)
CREATE TABLE stock_movements (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  movement_date TEXT NOT NULL,
  stock_bucket TEXT NOT NULL CHECK (stock_bucket IN ('raw_silver', 'wip', 'finished_goods', 'recoverable_scrap', 'customer_fine_silver')),
  movement_type TEXT NOT NULL CHECK (movement_type IN (
    'opening_stock', 'purchase_receipt', 'manufacturing_consumption',
    'manufacturing_output', 'sale_billing', 'customer_return_accepted',
    'scrap_recovery', 'adjustment', 'reversal'
  )),
  product_id TEXT,
  quantity_delta INTEGER NOT NULL DEFAULT 0,
  weight_delta_mg INTEGER NOT NULL DEFAULT 0,
  touch_x100 INTEGER CHECK (touch_x100 IS NULL OR (touch_x100 >= 0 AND touch_x100 <= 100000)),
  fine_weight_delta_mg INTEGER,
  source_type TEXT NOT NULL,
  source_id TEXT,
  reversal_of_id TEXT,
  override_reason TEXT,                        -- owner only when overriding negative stock
  notes TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, product_id) REFERENCES products(business_id, id),
  FOREIGN KEY (business_id, reversal_of_id) REFERENCES stock_movements(business_id, id)
);

CREATE TABLE packing_records (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  order_id TEXT NOT NULL,
  order_item_id TEXT,
  packed_date TEXT NOT NULL,
  packed_qty INTEGER CHECK (packed_qty IS NULL OR packed_qty >= 0),
  packed_weight_mg INTEGER CHECK (packed_weight_mg IS NULL OR packed_weight_mg >= 0),
  packet_count INTEGER CHECK (packet_count IS NULL OR packet_count >= 0),
  is_completed INTEGER NOT NULL DEFAULT 0 CHECK (is_completed IN (0, 1)),
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, order_id) REFERENCES orders(business_id, id),
  FOREIGN KEY (business_id, order_item_id) REFERENCES order_items(business_id, id)
);
```

### 2.6 Billing, Payments, Ledger, Returns & Credit Notes
*(Note: No standalone `debit_notes` table in MVP; debit notes are recorded directly in `ledger_entries` with `entry_type = 'debit_note'`.)*

**Payment-Ledger Accounting Rule (Prevents Double Subtraction):**
- Recording a posted payment inserts **one** `ledger_entries` row (`entry_type = 'payment_credit'`, `credit_paise = payments.amount_paise`).
- `payment_allocations` only link that payment to specific invoice(s) for invoice-level balance due, ageing, and overdue status. **Allocations never create additional ledger entries** and must **never** be subtracted again from the customer's overall balance.
- Overall customer balance:
  `outstanding_paise = opening_balance_paise + SUM(invoice_debits) + SUM(debit_notes) - SUM(payment_credits) - SUM(credit_notes) - SUM(fine_silver_settlements) + SUM(net_adjustments)`
- Unallocated advance credit = `SUM(posted payments.amount_paise) - SUM(payment_allocations.allocated_amount_paise)`.

```sql
CREATE TABLE invoices (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  invoice_number TEXT NOT NULL,
  invoice_date TEXT NOT NULL,
  due_date TEXT,
  customer_id TEXT NOT NULL,
  order_id TEXT,
  invoice_mode TEXT NOT NULL CHECK (invoice_mode IN ('gst', 'non_gst')),
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'issued', 'cancelled')),
  business_snapshot_json TEXT NOT NULL,
  customer_snapshot_json TEXT NOT NULL,
  payment_terms_days INTEGER NOT NULL DEFAULT 0,
  rate_source TEXT,
  rate_timestamp TEXT,
  base_rate_paise_per_kg INTEGER,
  markup_pct_x10000 INTEGER,
  subtotal_paise INTEGER NOT NULL DEFAULT 0,
  discount_paise INTEGER NOT NULL DEFAULT 0,
  taxable_value_paise INTEGER NOT NULL DEFAULT 0,
  cgst_paise INTEGER NOT NULL DEFAULT 0,
  sgst_paise INTEGER NOT NULL DEFAULT 0,
  igst_paise INTEGER NOT NULL DEFAULT 0,
  total_tax_paise INTEGER NOT NULL DEFAULT 0,
  rounding_adjustment_paise INTEGER NOT NULL DEFAULT 0,
  final_total_paise INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  terms_text TEXT,
  issued_at TEXT,
  cancelled_at TEXT,
  cancellation_reason TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, invoice_number),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, order_id) REFERENCES orders(business_id, id)
);

CREATE TABLE invoice_items (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  invoice_id TEXT NOT NULL,
  order_item_id TEXT,
  product_id TEXT,
  product_name_snapshot TEXT NOT NULL,
  sku_snapshot TEXT,
  hsn_snapshot TEXT,
  quantity INTEGER CHECK (quantity IS NULL OR quantity >= 0),
  gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg >= 0),
  touch_x100 INTEGER CHECK (touch_x100 IS NULL OR (touch_x100 >= 0 AND touch_x100 <= 100000)),
  fine_weight_mg INTEGER,
  rate_lock_id TEXT,
  base_rate_paise_per_kg INTEGER NOT NULL CHECK (base_rate_paise_per_kg >= 0),
  markup_pct_x10000 INTEGER NOT NULL DEFAULT 0,
  applied_rate_micro_inr_per_g INTEGER NOT NULL CHECK (applied_rate_micro_inr_per_g >= 0),
  metal_value_paise INTEGER NOT NULL DEFAULT 0,
  making_charge_paise INTEGER NOT NULL DEFAULT 0,
  wastage_other_charge_paise INTEGER NOT NULL DEFAULT 0,
  discount_paise INTEGER NOT NULL DEFAULT 0,
  taxable_value_paise INTEGER NOT NULL DEFAULT 0,
  gst_rate_pct_x10000 INTEGER NOT NULL DEFAULT 0,
  cgst_paise INTEGER NOT NULL DEFAULT 0,
  sgst_paise INTEGER NOT NULL DEFAULT 0,
  igst_paise INTEGER NOT NULL DEFAULT 0,
  line_total_paise INTEGER NOT NULL DEFAULT 0,
  calculation_notes TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, invoice_id) REFERENCES invoices(business_id, id),
  FOREIGN KEY (business_id, order_item_id) REFERENCES order_items(business_id, id),
  FOREIGN KEY (business_id, product_id) REFERENCES products(business_id, id),
  FOREIGN KEY (business_id, rate_lock_id) REFERENCES rate_locks(business_id, id)
);

CREATE TABLE payments (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  payment_number TEXT NOT NULL,
  customer_id TEXT NOT NULL,
  payment_date TEXT NOT NULL,
  amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
  method TEXT NOT NULL CHECK (method IN ('cash', 'bank_transfer', 'upi', 'cheque', 'other')),
  reference_number TEXT,
  status TEXT NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'reversed')),
  reversal_of_id TEXT,
  reversal_reason TEXT,
  notes TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, payment_number),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, reversal_of_id) REFERENCES payments(business_id, id)
);

CREATE TABLE payment_allocations (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  payment_id TEXT NOT NULL,
  invoice_id TEXT NOT NULL,
  allocated_amount_paise INTEGER NOT NULL CHECK (allocated_amount_paise > 0),
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, payment_id, invoice_id),
  FOREIGN KEY (business_id, payment_id) REFERENCES payments(business_id, id),
  FOREIGN KEY (business_id, invoice_id) REFERENCES invoices(business_id, id)
);

-- APPEND-ONLY customer financial ledger (separate from fine silver metal account)
CREATE TABLE ledger_entries (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  customer_id TEXT NOT NULL,
  entry_date TEXT NOT NULL,
  entry_type TEXT NOT NULL CHECK (entry_type IN (
    'opening_balance', 'invoice_debit', 'payment_credit',
    'credit_note', 'debit_note', 'fine_silver_settlement', 'adjustment', 'reversal'
  )),
  debit_paise INTEGER NOT NULL DEFAULT 0 CHECK (debit_paise >= 0),
  credit_paise INTEGER NOT NULL DEFAULT 0 CHECK (credit_paise >= 0),
  source_type TEXT NOT NULL,
  source_id TEXT,
  reversal_of_id TEXT,
  description TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, reversal_of_id) REFERENCES ledger_entries(business_id, id)
);

CREATE TABLE returns (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  return_number TEXT NOT NULL,
  customer_id TEXT NOT NULL,
  invoice_id TEXT NOT NULL,
  order_id TEXT,
  return_date TEXT NOT NULL,
  inspection_status TEXT NOT NULL DEFAULT 'pending' CHECK (inspection_status IN ('pending', 'in_inspection', 'completed')),
  overall_status TEXT NOT NULL DEFAULT 'open' CHECK (overall_status IN ('open', 'resolved', 'cancelled')),
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, return_number),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, invoice_id) REFERENCES invoices(business_id, id),
  FOREIGN KEY (business_id, order_id) REFERENCES orders(business_id, id)
);

CREATE TABLE return_items (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  return_id TEXT NOT NULL,
  invoice_item_id TEXT NOT NULL,
  product_id TEXT,
  returned_qty INTEGER CHECK (returned_qty IS NULL OR returned_qty >= 0),
  returned_weight_mg INTEGER NOT NULL CHECK (returned_weight_mg >= 0),
  touch_x100 INTEGER CHECK (touch_x100 IS NULL OR (touch_x100 >= 0 AND touch_x100 <= 100000)),
  reason TEXT NOT NULL CHECK (reason IN ('defect', 'wrong_item', 'excess', 'other')),
  reason_notes TEXT,
  accepted_qty INTEGER NOT NULL DEFAULT 0 CHECK (accepted_qty >= 0),
  accepted_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (accepted_weight_mg >= 0),
  rejected_qty INTEGER NOT NULL DEFAULT 0 CHECK (rejected_qty >= 0),
  rejected_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (rejected_weight_mg >= 0),
  outcome TEXT CHECK (outcome IS NULL OR outcome IN ('restock', 'repair', 'rework', 'scrap_reject', 'replace', 'credit_note')),
  replacement_order_id TEXT,
  replacement_invoice_id TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, return_id) REFERENCES returns(business_id, id),
  FOREIGN KEY (business_id, invoice_item_id) REFERENCES invoice_items(business_id, id),
  FOREIGN KEY (business_id, product_id) REFERENCES products(business_id, id),
  FOREIGN KEY (business_id, replacement_order_id) REFERENCES orders(business_id, id),
  FOREIGN KEY (business_id, replacement_invoice_id) REFERENCES invoices(business_id, id)
);

CREATE TABLE credit_notes (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  credit_note_number TEXT NOT NULL,
  customer_id TEXT NOT NULL,
  invoice_id TEXT,
  return_id TEXT,
  issue_date TEXT NOT NULL,
  amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'issued' CHECK (status IN ('issued', 'cancelled')),
  notes TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, credit_note_number),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, invoice_id) REFERENCES invoices(business_id, id),
  FOREIGN KEY (business_id, return_id) REFERENCES returns(business_id, id)
);
```

### 2.7 Fine Silver Customer Metal Account (Separate from Cash Ledger)
```sql
CREATE TABLE fine_silver_deposits (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  receipt_number TEXT NOT NULL,
  customer_id TEXT NOT NULL,
  received_at TEXT NOT NULL,
  ownership_mode TEXT NOT NULL DEFAULT 'unspecified' CHECK (ownership_mode IN ('customer_owned', 'outright_purchase', 'unspecified')),
  gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
  touch_x100 INTEGER NOT NULL CHECK (touch_x100 >= 0 AND touch_x100 <= 100000),          -- declared touch
  assay_note TEXT,
  verified_touch_x100 INTEGER CHECK (verified_touch_x100 IS NULL OR (verified_touch_x100 >= 0 AND verified_touch_x100 <= 100000)),
  applied_touch_basis TEXT NOT NULL DEFAULT 'declared' CHECK (applied_touch_basis IN ('declared', 'verified', 'custom_agreed')),
  applied_touch_x100 INTEGER NOT NULL CHECK (applied_touch_x100 >= 0 AND applied_touch_x100 <= 100000),
  fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
  remaining_fine_weight_mg INTEGER NOT NULL CHECK (remaining_fine_weight_mg >= 0),
  rate_lock_id TEXT,
  agreed_rate_paise_per_kg INTEGER CHECK (agreed_rate_paise_per_kg IS NULL OR agreed_rate_paise_per_kg > 0),
  agreed_rate_micro_inr_per_g INTEGER CHECK (agreed_rate_micro_inr_per_g IS NULL OR agreed_rate_micro_inr_per_g > 0),
  rate_agreed_at TEXT,
  gross_fine_value_paise INTEGER,
  deduction_basis TEXT NOT NULL DEFAULT 'none' CHECK (deduction_basis IN ('none', 'fine_weight', 'rate', 'final_value')),
  deduction_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (deduction_pct_x10000 >= 0),
  deduction_amount_paise INTEGER NOT NULL DEFAULT 0 CHECK (deduction_amount_paise >= 0),
  accepted_value_paise INTEGER,
  remaining_value_paise INTEGER,
  valuation_mode TEXT NOT NULL DEFAULT 'formula' CHECK (valuation_mode IN ('formula', 'direct_agreed', 'metal_only')),
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  updated_by TEXT REFERENCES profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  UNIQUE (business_id, receipt_number),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, rate_lock_id) REFERENCES rate_locks(business_id, id)
);

CREATE TABLE fine_silver_allocations (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  deposit_id TEXT NOT NULL,
  customer_id TEXT NOT NULL,
  order_id TEXT,
  invoice_id TEXT,
  allocated_at TEXT NOT NULL,
  fine_weight_used_mg INTEGER NOT NULL CHECK (fine_weight_used_mg > 0),
  value_used_paise INTEGER CHECK (value_used_paise IS NULL OR value_used_paise >= 0),
  notes TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, deposit_id) REFERENCES fine_silver_deposits(business_id, id),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, order_id) REFERENCES orders(business_id, id),
  FOREIGN KEY (business_id, invoice_id) REFERENCES invoices(business_id, id)
);

-- APPEND-ONLY customer fine silver metal ledger
CREATE TABLE fine_silver_movements (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  customer_id TEXT NOT NULL,
  deposit_id TEXT,
  movement_date TEXT NOT NULL,
  movement_type TEXT NOT NULL CHECK (movement_type IN ('deposit', 'allocation', 'settlement_to_cash', 'adjustment', 'reversal')),
  fine_weight_delta_mg INTEGER NOT NULL,
  value_delta_paise INTEGER,
  source_type TEXT NOT NULL,
  source_id TEXT,
  reversal_of_id TEXT,
  notes TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  created_by TEXT REFERENCES profiles(id),
  sync_status TEXT NOT NULL DEFAULT 'pending',
  UNIQUE (business_id, id),
  FOREIGN KEY (business_id, customer_id) REFERENCES customers(business_id, id),
  FOREIGN KEY (business_id, deposit_id) REFERENCES fine_silver_deposits(business_id, id),
  FOREIGN KEY (business_id, reversal_of_id) REFERENCES fine_silver_movements(business_id, id)
);
```

### 2.8 Sync Queue, Conflicts & Audit Logs
```sql
CREATE TABLE sync_outbox (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  operation TEXT NOT NULL CHECK (operation IN ('insert', 'update', 'soft_delete', 'rpc')),
  payload_json TEXT NOT NULL,
  idempotency_key TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'in_flight', 'synced', 'failed', 'conflict')),
  attempt_count INTEGER NOT NULL DEFAULT 0,
  next_retry_at TEXT,
  last_error TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE sync_conflicts (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  local_payload_json TEXT NOT NULL,
  remote_payload_json TEXT NOT NULL,
  conflict_reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved_local', 'resolved_remote', 'resolved_manual')),
  resolution_note TEXT,
  resolved_by TEXT REFERENCES profiles(id),
  resolved_at TEXT,
  created_at TEXT NOT NULL,
  UNIQUE (business_id, id)
);

-- APPEND-ONLY audit log (business fields immutable; only sync_status & server_updated_at updatable)
CREATE TABLE audit_logs (
  id TEXT PRIMARY KEY,
  business_id TEXT NOT NULL REFERENCES businesses(id),
  actor_profile_id TEXT REFERENCES profiles(id),
  device_id TEXT,
  action TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  before_json TEXT,
  after_json TEXT,
  reason TEXT,
  created_at TEXT NOT NULL,
  server_updated_at TEXT,
  sync_status TEXT NOT NULL DEFAULT 'pending' CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
  UNIQUE (business_id, id)
);
```

---

## 3. Required Indexes

```sql
CREATE INDEX idx_business_members_business_profile ON business_members (business_id, profile_id);
CREATE INDEX idx_business_members_profile ON business_members (profile_id);
CREATE INDEX idx_registered_devices_business ON registered_devices (business_id, is_active);
CREATE INDEX idx_document_sequences_business ON document_sequences (business_id, doc_type);
CREATE INDEX idx_customers_business_name ON customers (business_id, name);
CREATE INDEX idx_customers_business_phone ON customers (business_id, phone);
CREATE INDEX idx_suppliers_business_name ON suppliers (business_id, name);
CREATE INDEX idx_products_business_sku ON products (business_id, sku);
CREATE INDEX idx_products_business_category ON products (business_id, category_id);
CREATE INDEX idx_orders_business_customer ON orders (business_id, customer_id, order_date);
CREATE INDEX idx_orders_business_status ON orders (business_id, status);
CREATE INDEX idx_order_items_business_order ON order_items (business_id, order_id);
CREATE INDEX idx_production_batches_business_order ON production_batches (business_id, order_id);
CREATE INDEX idx_production_inputs_business_batch ON production_inputs (business_id, batch_id);
CREATE INDEX idx_production_outputs_business_batch ON production_outputs (business_id, batch_id);
CREATE INDEX idx_stock_movements_business_bucket ON stock_movements (business_id, stock_bucket, product_id, movement_date);
CREATE INDEX idx_packing_records_business_order ON packing_records (business_id, order_id);
CREATE INDEX idx_invoices_business_customer ON invoices (business_id, customer_id, invoice_date);
CREATE INDEX idx_invoices_business_status ON invoices (business_id, status, due_date);
CREATE INDEX idx_invoice_items_business_invoice ON invoice_items (business_id, invoice_id);
CREATE INDEX idx_payments_business_customer ON payments (business_id, customer_id, payment_date);
CREATE INDEX idx_payment_allocations_business_payment ON payment_allocations (business_id, payment_id);
CREATE INDEX idx_payment_allocations_business_invoice ON payment_allocations (business_id, invoice_id);
CREATE INDEX idx_ledger_business_customer_date ON ledger_entries (business_id, customer_id, entry_date);
CREATE INDEX idx_returns_business_invoice ON returns (business_id, invoice_id);
CREATE INDEX idx_return_items_business_return ON return_items (business_id, return_id);
CREATE INDEX idx_credit_notes_business_customer ON credit_notes (business_id, customer_id);
CREATE INDEX idx_credit_notes_business_invoice ON credit_notes (business_id, invoice_id);
CREATE INDEX idx_silver_rates_business_eff ON silver_rates (business_id, effective_at);
CREATE INDEX idx_rate_locks_business_customer ON rate_locks (business_id, customer_id, status);
CREATE INDEX idx_fine_deposits_business_customer ON fine_silver_deposits (business_id, customer_id, received_at);
CREATE INDEX idx_fine_allocations_business_deposit ON fine_silver_allocations (business_id, deposit_id);
CREATE INDEX idx_fine_allocations_business_order ON fine_silver_allocations (business_id, order_id);
CREATE INDEX idx_fine_movements_business_customer ON fine_silver_movements (business_id, customer_id, movement_date);
CREATE INDEX idx_sync_outbox_business_status_retry ON sync_outbox (business_id, status, next_retry_at);
CREATE INDEX idx_sync_conflicts_business_status ON sync_conflicts (business_id, status);
CREATE INDEX idx_audit_logs_business_entity ON audit_logs (business_id, entity_type, entity_id);
```

---

## 4. Append-Only & Immutability Triggers (SQLite)

All append-only tables (`audit_logs`, `stock_movements`, `ledger_entries`, `fine_silver_movements`) block `DELETE` completely and block `UPDATE` on **every business column**, permitting updates **only** to sync metadata (`sync_status`, `server_updated_at`).

```sql
-- 4.1 audit_logs (implemented in Migration v1)
CREATE TRIGGER trg_audit_logs_no_delete
BEFORE DELETE ON audit_logs
BEGIN
  SELECT RAISE(ABORT, 'audit_logs is append-only');
END;

CREATE TRIGGER trg_audit_logs_immutable
BEFORE UPDATE ON audit_logs
WHEN NEW.id IS NOT OLD.id
  OR NEW.business_id IS NOT OLD.business_id
  OR NEW.actor_profile_id IS NOT OLD.actor_profile_id
  OR NEW.device_id IS NOT OLD.device_id
  OR NEW.action IS NOT OLD.action
  OR NEW.entity_type IS NOT OLD.entity_type
  OR NEW.entity_id IS NOT OLD.entity_id
  OR NEW.before_json IS NOT OLD.before_json
  OR NEW.after_json IS NOT OLD.after_json
  OR NEW.reason IS NOT OLD.reason
  OR NEW.created_at IS NOT OLD.created_at
BEGIN
  SELECT RAISE(ABORT, 'audit_logs business columns are immutable; only sync metadata may change');
END;

-- 4.2 stock_movements (Migration v3)
CREATE TRIGGER trg_stock_movements_no_delete
BEFORE DELETE ON stock_movements
BEGIN
  SELECT RAISE(ABORT, 'stock_movements is append-only; use reversal entries');
END;

CREATE TRIGGER trg_stock_movements_immutable
BEFORE UPDATE ON stock_movements
WHEN NEW.id IS NOT OLD.id
  OR NEW.business_id IS NOT OLD.business_id
  OR NEW.movement_date IS NOT OLD.movement_date
  OR NEW.stock_bucket IS NOT OLD.stock_bucket
  OR NEW.movement_type IS NOT OLD.movement_type
  OR NEW.product_id IS NOT OLD.product_id
  OR NEW.quantity_delta IS NOT OLD.quantity_delta
  OR NEW.weight_delta_mg IS NOT OLD.weight_delta_mg
  OR NEW.touch_x100 IS NOT OLD.touch_x100
  OR NEW.fine_weight_delta_mg IS NOT OLD.fine_weight_delta_mg
  OR NEW.source_type IS NOT OLD.source_type
  OR NEW.source_id IS NOT OLD.source_id
  OR NEW.reversal_of_id IS NOT OLD.reversal_of_id
  OR NEW.override_reason IS NOT OLD.override_reason
  OR NEW.notes IS NOT OLD.notes
  OR NEW.created_at IS NOT OLD.created_at
  OR NEW.created_by IS NOT OLD.created_by
BEGIN
  SELECT RAISE(ABORT, 'stock_movements business columns are immutable; only sync metadata may change');
END;

-- 4.3 ledger_entries (Migration v6)
CREATE TRIGGER trg_ledger_entries_no_delete
BEFORE DELETE ON ledger_entries
BEGIN
  SELECT RAISE(ABORT, 'ledger_entries is append-only; use reversal entries');
END;

CREATE TRIGGER trg_ledger_entries_immutable
BEFORE UPDATE ON ledger_entries
WHEN NEW.id IS NOT OLD.id
  OR NEW.business_id IS NOT OLD.business_id
  OR NEW.customer_id IS NOT OLD.customer_id
  OR NEW.entry_date IS NOT OLD.entry_date
  OR NEW.entry_type IS NOT OLD.entry_type
  OR NEW.debit_paise IS NOT OLD.debit_paise
  OR NEW.credit_paise IS NOT OLD.credit_paise
  OR NEW.source_type IS NOT OLD.source_type
  OR NEW.source_id IS NOT OLD.source_id
  OR NEW.reversal_of_id IS NOT OLD.reversal_of_id
  OR NEW.description IS NOT OLD.description
  OR NEW.created_at IS NOT OLD.created_at
  OR NEW.created_by IS NOT OLD.created_by
BEGIN
  SELECT RAISE(ABORT, 'ledger_entries business columns are immutable; only sync metadata may change');
END;

-- 4.4 fine_silver_movements (Migration v4)
CREATE TRIGGER trg_fine_silver_movements_no_delete
BEFORE DELETE ON fine_silver_movements
BEGIN
  SELECT RAISE(ABORT, 'fine_silver_movements is append-only; use reversal entries');
END;

CREATE TRIGGER trg_fine_silver_movements_immutable
BEFORE UPDATE ON fine_silver_movements
WHEN NEW.id IS NOT OLD.id
  OR NEW.business_id IS NOT OLD.business_id
  OR NEW.customer_id IS NOT OLD.customer_id
  OR NEW.deposit_id IS NOT OLD.deposit_id
  OR NEW.movement_date IS NOT OLD.movement_date
  OR NEW.movement_type IS NOT OLD.movement_type
  OR NEW.fine_weight_delta_mg IS NOT OLD.fine_weight_delta_mg
  OR NEW.value_delta_paise IS NOT OLD.value_delta_paise
  OR NEW.source_type IS NOT OLD.source_type
  OR NEW.source_id IS NOT OLD.source_id
  OR NEW.reversal_of_id IS NOT OLD.reversal_of_id
  OR NEW.notes IS NOT OLD.notes
  OR NEW.created_at IS NOT OLD.created_at
  OR NEW.created_by IS NOT OLD.created_by
BEGIN
  SELECT RAISE(ABORT, 'fine_silver_movements business columns are immutable; only sync metadata may change');
END;

-- 4.5 Issued / Cancelled invoice snapshots (Migration v5)
CREATE TRIGGER trg_issued_invoice_no_delete
BEFORE DELETE ON invoices
WHEN OLD.status IN ('issued', 'cancelled')
BEGIN
  SELECT RAISE(ABORT, 'Issued invoices cannot be deleted; use cancellation/credit note');
END;

CREATE TRIGGER trg_issued_invoice_snapshot_immutable
BEFORE UPDATE ON invoices
WHEN OLD.status IN ('issued', 'cancelled')
  AND (
    NEW.id IS NOT OLD.id
    OR NEW.business_id IS NOT OLD.business_id
    OR NEW.invoice_number IS NOT OLD.invoice_number
    OR NEW.invoice_date IS NOT OLD.invoice_date
    OR NEW.customer_id IS NOT OLD.customer_id
    OR NEW.order_id IS NOT OLD.order_id
    OR NEW.invoice_mode IS NOT OLD.invoice_mode
    OR NEW.business_snapshot_json IS NOT OLD.business_snapshot_json
    OR NEW.customer_snapshot_json IS NOT OLD.customer_snapshot_json
    OR NEW.payment_terms_days IS NOT OLD.payment_terms_days
    OR NEW.rate_source IS NOT OLD.rate_source
    OR NEW.rate_timestamp IS NOT OLD.rate_timestamp
    OR NEW.base_rate_paise_per_kg IS NOT OLD.base_rate_paise_per_kg
    OR NEW.markup_pct_x10000 IS NOT OLD.markup_pct_x10000
    OR NEW.subtotal_paise IS NOT OLD.subtotal_paise
    OR NEW.discount_paise IS NOT OLD.discount_paise
    OR NEW.taxable_value_paise IS NOT OLD.taxable_value_paise
    OR NEW.cgst_paise IS NOT OLD.cgst_paise
    OR NEW.sgst_paise IS NOT OLD.sgst_paise
    OR NEW.igst_paise IS NOT OLD.igst_paise
    OR NEW.total_tax_paise IS NOT OLD.total_tax_paise
    OR NEW.rounding_adjustment_paise IS NOT OLD.rounding_adjustment_paise
    OR NEW.final_total_paise IS NOT OLD.final_total_paise
    OR NEW.issued_at IS NOT OLD.issued_at
    OR (OLD.status = 'cancelled' AND NEW.status IS NOT OLD.status)
    OR (OLD.status = 'issued' AND NEW.status NOT IN ('issued', 'cancelled'))
  )
BEGIN
  SELECT RAISE(ABORT, 'Issued invoice snapshots are immutable; use cancellation or credit note');
END;

CREATE TRIGGER trg_issued_invoice_items_no_delete
BEFORE DELETE ON invoice_items
WHEN EXISTS (SELECT 1 FROM invoices i WHERE i.id = OLD.invoice_id AND i.business_id = OLD.business_id AND i.status IN ('issued', 'cancelled'))
BEGIN
  SELECT RAISE(ABORT, 'Line items of issued invoices cannot be deleted');
END;

CREATE TRIGGER trg_issued_invoice_items_immutable
BEFORE UPDATE ON invoice_items
WHEN EXISTS (SELECT 1 FROM invoices i WHERE i.id = OLD.invoice_id AND i.business_id = OLD.business_id AND i.status IN ('issued', 'cancelled'))
  AND (
    NEW.id IS NOT OLD.id
    OR NEW.business_id IS NOT OLD.business_id
    OR NEW.invoice_id IS NOT OLD.invoice_id
    OR NEW.product_name_snapshot IS NOT OLD.product_name_snapshot
    OR NEW.quantity IS NOT OLD.quantity
    OR NEW.gross_weight_mg IS NOT OLD.gross_weight_mg
    OR NEW.touch_x100 IS NOT OLD.touch_x100
    OR NEW.fine_weight_mg IS NOT OLD.fine_weight_mg
    OR NEW.base_rate_paise_per_kg IS NOT OLD.base_rate_paise_per_kg
    OR NEW.markup_pct_x10000 IS NOT OLD.markup_pct_x10000
    OR NEW.applied_rate_micro_inr_per_g IS NOT OLD.applied_rate_micro_inr_per_g
    OR NEW.metal_value_paise IS NOT OLD.metal_value_paise
    OR NEW.making_charge_paise IS NOT OLD.making_charge_paise
    OR NEW.wastage_other_charge_paise IS NOT OLD.wastage_other_charge_paise
    OR NEW.discount_paise IS NOT OLD.discount_paise
    OR NEW.taxable_value_paise IS NOT OLD.taxable_value_paise
    OR NEW.gst_rate_pct_x10000 IS NOT OLD.gst_rate_pct_x10000
    OR NEW.cgst_paise IS NOT OLD.cgst_paise
    OR NEW.sgst_paise IS NOT OLD.sgst_paise
    OR NEW.igst_paise IS NOT OLD.igst_paise
    OR NEW.line_total_paise IS NOT OLD.line_total_paise
  )
BEGIN
  SELECT RAISE(ABORT, 'Line items of issued invoices are immutable; only sync metadata may change');
END;
```

---

## 5. Planned Migration Roadmap

| Version | Phase | Tables Added / Altered |
| --- | --- | --- |
| `v1` | Phase 1 (Implemented) | `schema_migrations`, `app_settings`, `businesses`, `profiles`, `business_members`, `business_settings`, `registered_devices`, `document_sequences`, `sync_outbox`, `sync_conflicts`, `audit_logs` (+ `audit_logs` append-only triggers) |
| `v2` | Phase 2 (Implemented) | `customers` (+ `phone_normalized`, `gstin_normalized`), `suppliers` (schema only, UI deferred), `product_categories` (+ `name_normalized` unique), `products` (+ `sku_normalized` unique, `'quantity_only'` weight basis, `'pcs'` unit, composite FK to categories), `ledger_entries` (+ append-only triggers — moved from `v6` into `v2` so opening balances are recorded atomically without double counting), and additive `business_settings` defaults (`default_fine_deduction_basis`, `default_fine_valuation_mode`, `default_making_charge_paise`, `default_wastage_pct_x10000`, `invoice_number_include_fy`, `manual_rate_fallback_enabled`). |
| `v3` | Phase 3 (Implemented — Silver Rates & Orders) | `silver_rates` (immutable base/markup/selling/fine snapshots + `replaces_rate_id`), `rate_locks` (immutable locked rate snapshots), `orders` (Phase 3 statuses `'draft' \| 'confirmed' \| 'cancelled'` + frozen commercial snapshot triggers), `order_items` (frozen line snapshot triggers), `order_status_history` (append-only triggers). Manufacturing/inventory/packing tables deferred to Phase 4. |
| `v4` | Phase 4 (Planned) | Manufacturing, Inventory, Packing, Rate Rules, Fine Silver deposits/allocations/movements |
| `v5` | Phase 5 (Planned) | `invoices`, `invoice_items` (+ snapshot immutability triggers) |
| `v6` | Phase 6 (Planned) | `payments`, `payment_allocations`, `returns`, `return_items`, `credit_notes` (`ledger_entries` already created in `v2`) |
| `v7` | Phase 7 (Planned) | Supabase SQL migrations matching `v1`–`v6` + RLS policies + idempotent sync RPCs |

---

## 6. Supabase PostgreSQL & Row Level Security (RLS) Design (Phase 7)

All business-owned tables mirror SQLite using `UUID`, `BIGINT`, `BOOLEAN`, `TIMESTAMPTZ`, and `JSONB`, plus composite `FOREIGN KEY (business_id, <fk>) REFERENCES <parent>(business_id, id)` and `processed_sync_operations(business_id, idempotency_key PRIMARY KEY, processed_at)`.

### RLS Helper Functions (`SECURITY DEFINER` avoids recursive policies on `business_members`)
```sql
CREATE OR REPLACE FUNCTION public.is_business_member(target_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.business_members bm
    JOIN public.profiles p ON p.id = bm.profile_id
    WHERE bm.business_id = target_business_id
      AND p.auth_user_id = auth.uid()
      AND bm.is_active = true
      AND bm.is_deleted = false
  );
$$;

CREATE OR REPLACE FUNCTION public.has_business_role(target_business_id UUID, allowed_roles TEXT[])
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.business_members bm
    JOIN public.profiles p ON p.id = bm.profile_id
    WHERE bm.business_id = target_business_id
      AND p.auth_user_id = auth.uid()
      AND bm.role = ANY(allowed_roles)
      AND bm.is_active = true
      AND bm.is_deleted = false
  );
$$;
```

### Explicit RLS Policies for `businesses`, `profiles`, and `business_members`
```sql
-- businesses
ALTER TABLE public.businesses ENABLE ROW LEVEL SECURITY;

CREATE POLICY businesses_select ON public.businesses
  FOR SELECT USING (public.is_business_member(id));

-- Initial business + owner membership created via SECURITY DEFINER RPC
-- (bootstrap_business_with_owner) to keep atomic ownership assignment safe.
CREATE POLICY businesses_update_owner ON public.businesses
  FOR UPDATE USING (public.has_business_role(id, ARRAY['owner']))
  WITH CHECK (public.has_business_role(id, ARRAY['owner']));

-- profiles (1:1 owner link to auth.uid())
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

CREATE POLICY profiles_select_self_or_coworker ON public.profiles
  FOR SELECT USING (
    auth_user_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.business_members bm
      WHERE bm.profile_id = profiles.id
        AND public.is_business_member(bm.business_id)
        AND bm.is_deleted = false
    )
  );

CREATE POLICY profiles_insert_self ON public.profiles
  FOR INSERT WITH CHECK (auth_user_id = auth.uid());

CREATE POLICY profiles_update_self ON public.profiles
  FOR UPDATE USING (auth_user_id = auth.uid())
  WITH CHECK (auth_user_id = auth.uid());

-- business_members
ALTER TABLE public.business_members ENABLE ROW LEVEL SECURITY;

CREATE POLICY business_members_select ON public.business_members
  FOR SELECT USING (public.is_business_member(business_id));

CREATE POLICY business_members_insert_owner ON public.business_members
  FOR INSERT WITH CHECK (public.has_business_role(business_id, ARRAY['owner']));

CREATE POLICY business_members_update_owner ON public.business_members
  FOR UPDATE USING (public.has_business_role(business_id, ARRAY['owner']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner']));
```

### Business-Owned Data Table Pattern
```sql
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;

CREATE POLICY customers_select ON public.customers
  FOR SELECT USING (public.is_business_member(business_id));

CREATE POLICY customers_insert ON public.customers
  FOR INSERT WITH CHECK (public.is_business_member(business_id));

CREATE POLICY customers_update ON public.customers
  FOR UPDATE USING (public.is_business_member(business_id))
  WITH CHECK (public.is_business_member(business_id));
-- No DELETE policy on financial/master records; soft-delete or reversal only.
```
Append-only tables (`stock_movements`, `ledger_entries`, `fine_silver_movements`, `audit_logs`) permit `SELECT` and `INSERT` only (no `UPDATE`, no `DELETE`).

### Phase 7 Sync RPC Pattern
Critical operations sync through PostgreSQL functions that:
1. Verify `is_business_member(business_id)` (and role checks where required).
2. Deduplicate via `processed_sync_operations` using `idempotency_key`.
3. Validate composite FKs, unique sequence keys, and snapshot immutability.
4. Return explicit ACK + `server_updated_at`.
