-- =============================================================================
-- Silver Wholesale Manufacturing Management System
-- Supabase PostgreSQL Initial Schema, Idempotent Sync RPCs & RLS Policies
-- Migration: 0001_initial_schema.sql (mirrors SQLite schema v1–v6 + sync metadata)
--
-- IMPORTANT:
-- * Device-local tables (`app_settings`, `sync_outbox`, `document_sequences`,
--   `sync_cursors`) are intentionally NOT created here.
-- * All monetary, weight, touch, rate, and bps columns use exact BIGINT/INTEGER
--   scaled units matching local SQLite (`_paise`, `_mg`, `_rate_e4_per_g`,
--   `_touch_scaled`, `_bps`).
-- * Never embed a `service_role` key in client code. All client access is
--   governed by Row Level Security (RLS) and `SECURITY DEFINER` helpers.
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- -----------------------------------------------------------------------------
-- 1. Trigger helper to maintain `server_updated_at` for pull-cursor sync
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.touch_server_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.server_updated_at := clock_timestamp();
  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Foundation & Multi-Business Tables (mirrors SQLite v1)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.businesses (
  id uuid PRIMARY KEY,
  name text NOT NULL,
  legal_name text,
  address text,
  city text,
  state text,
  pin_code text,
  phone text,
  email text,
  gstin text,
  logo_path text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
  full_name text NOT NULL,
  email text,
  phone text,
  is_local_only boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.business_members (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  profile_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  role text NOT NULL CHECK (role IN ('owner', 'manager', 'employee')),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, profile_id)
);

CREATE INDEX IF NOT EXISTS idx_bm_business_active ON public.business_members(business_id, is_active);
CREATE INDEX IF NOT EXISTS idx_bm_profile_active ON public.business_members(profile_id, is_active);

-- Synced business settings (device_series_code intentionally excluded).
CREATE TABLE IF NOT EXISTS public.business_settings (
  business_id uuid PRIMARY KEY REFERENCES public.businesses(id) ON DELETE RESTRICT,
  currency_code text NOT NULL DEFAULT 'INR',
  default_weight_unit text NOT NULL DEFAULT 'g' CHECK (default_weight_unit IN ('g', 'kg')),
  enable_gst boolean NOT NULL DEFAULT true,
  default_gst_bps integer NOT NULL DEFAULT 300 CHECK (default_gst_bps >= 0 AND default_gst_bps <= 10000),
  gst_mode text NOT NULL DEFAULT 'configurable' CHECK (gst_mode IN ('intra_state', 'inter_state', 'configurable')),
  invoice_prefix text NOT NULL DEFAULT 'INV',
  order_prefix text NOT NULL DEFAULT 'ORD',
  batch_prefix text NOT NULL DEFAULT 'BAT',
  receipt_prefix text NOT NULL DEFAULT 'FSD',
  default_markup_bps integer NOT NULL DEFAULT 0 CHECK (default_markup_bps >= 0 AND default_markup_bps <= 10000),
  default_deduction_bps integer NOT NULL DEFAULT 0 CHECK (default_deduction_bps >= 0 AND default_deduction_bps <= 10000),
  default_making_charge_mode text NOT NULL DEFAULT 'per_gram',
  default_making_charge_paise bigint NOT NULL DEFAULT 0 CHECK (default_making_charge_paise >= 0),
  default_wastage_bps integer NOT NULL DEFAULT 0 CHECK (default_wastage_bps >= 0 AND default_wastage_bps <= 10000),
  rounding_policy text NOT NULL DEFAULT 'half_up' CHECK (rounding_policy IN ('half_up', 'half_even', 'floor', 'ceil')),
  default_payment_terms_days integer NOT NULL DEFAULT 0 CHECK (default_payment_terms_days >= 0),
  enable_raw_material_tracking boolean NOT NULL DEFAULT true,
  enable_wip_tracking boolean NOT NULL DEFAULT false,
  allow_negative_stock_override boolean NOT NULL DEFAULT false,
  enable_customer_specific_rates boolean NOT NULL DEFAULT false,
  bill_footer_terms text,
  stale_rate_threshold_minutes integer NOT NULL DEFAULT 1440 CHECK (stale_rate_threshold_minutes > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.audit_logs (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  actor_profile_id uuid,
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id text NOT NULL,
  before_json jsonb,
  after_json jsonb,
  reason text,
  device_code text,
  created_at timestamptz NOT NULL DEFAULT now(),
  sync_status text NOT NULL DEFAULT 'synced',
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_audit_logs_business_created ON public.audit_logs(business_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.sync_conflicts (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  entity_type text NOT NULL,
  entity_id text NOT NULL,
  local_payload_json jsonb NOT NULL,
  server_payload_json jsonb NOT NULL,
  conflict_reason text NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved_local', 'resolved_server', 'resolved_manual')),
  resolved_by uuid,
  resolved_at timestamptz,
  resolution_notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

-- Server-side idempotency tracking (`OFF-06`)
CREATE TABLE IF NOT EXISTS public.processed_idempotency_keys (
  idempotency_key text PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  entity_type text NOT NULL,
  entity_id text NOT NULL,
  operation text NOT NULL,
  actor_profile_id uuid,
  response_json jsonb NOT NULL DEFAULT '{}'::jsonb,
  processed_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_pik_business ON public.processed_idempotency_keys(business_id, processed_at DESC);

-- -----------------------------------------------------------------------------
-- 3. Master Tables (mirrors SQLite v2)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.customers (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_code text,
  business_name text NOT NULL,
  contact_person text,
  phone text,
  alt_phone text,
  email text,
  gstin text,
  billing_address text,
  shipping_address text,
  city text,
  state text,
  pin_code text,
  opening_balance_paise bigint NOT NULL DEFAULT 0,
  credit_limit_paise bigint CHECK (credit_limit_paise IS NULL OR credit_limit_paise >= 0),
  payment_terms_days integer NOT NULL DEFAULT 0 CHECK (payment_terms_days >= 0),
  notes text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_customers_business_name ON public.customers(business_id, business_name);

CREATE TABLE IF NOT EXISTS public.suppliers (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  name text NOT NULL,
  contact_person text,
  phone text,
  email text,
  gstin text,
  address text,
  city text,
  state text,
  pin_code text,
  notes text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.product_categories (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  name text NOT NULL,
  description text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, name)
);

CREATE TABLE IF NOT EXISTS public.products (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  category_id uuid REFERENCES public.product_categories(id) ON DELETE RESTRICT,
  sku text,
  name text NOT NULL,
  description text,
  image_path text,
  default_touch_scaled integer CHECK (default_touch_scaled IS NULL OR (default_touch_scaled >= 1 AND default_touch_scaled <= 100000)),
  weight_basis text NOT NULL DEFAULT 'gross' CHECK (weight_basis IN ('gross', 'net', 'fine')),
  default_unit text NOT NULL DEFAULT 'g' CHECK (default_unit IN ('g', 'kg', 'pcs')),
  track_quantity boolean NOT NULL DEFAULT true,
  default_piece_weight_mg bigint CHECK (default_piece_weight_mg IS NULL OR default_piece_weight_mg >= 0),
  default_rate_basis text NOT NULL DEFAULT 'per_gram' CHECK (default_rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
  default_making_charge_mode text NOT NULL DEFAULT 'per_gram' CHECK (default_making_charge_mode IN ('per_gram', 'per_piece', 'flat', 'percent')),
  default_making_charge_paise bigint NOT NULL DEFAULT 0 CHECK (default_making_charge_paise >= 0),
  default_making_charge_bps integer NOT NULL DEFAULT 0 CHECK (default_making_charge_bps >= 0 AND default_making_charge_bps <= 10000),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, sku)
);

-- -----------------------------------------------------------------------------
-- 4. Orders, Manufacturing, Inventory & Packing (mirrors SQLite v3)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.orders (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  order_number text NOT NULL,
  order_date text NOT NULL,
  expected_completion_date text,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'confirmed', 'in_manufacturing', 'partially_ready', 'ready_for_packing', 'packed', 'completed', 'cancelled')),
  rate_rule_type text NOT NULL DEFAULT 'at_billing' CHECK (rate_rule_type IN ('at_order', 'at_billing', 'rate_lock')),
  rate_lock_id uuid,
  agreed_base_rate_e4_per_g bigint CHECK (agreed_base_rate_e4_per_g IS NULL OR agreed_base_rate_e4_per_g > 0),
  agreed_markup_bps integer CHECK (agreed_markup_bps IS NULL OR (agreed_markup_bps >= 0 AND agreed_markup_bps <= 10000)),
  agreed_selling_rate_e4_per_g bigint CHECK (agreed_selling_rate_e4_per_g IS NULL OR agreed_selling_rate_e4_per_g > 0),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, order_number)
);

CREATE TABLE IF NOT EXISTS public.order_items (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  quantity integer NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  target_piece_weight_mg bigint CHECK (target_piece_weight_mg IS NULL OR target_piece_weight_mg >= 0),
  target_gross_weight_mg bigint NOT NULL DEFAULT 0 CHECK (target_gross_weight_mg >= 0),
  touch_scaled integer CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
  fine_weight_mg bigint NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
  produced_quantity integer NOT NULL DEFAULT 0 CHECK (produced_quantity >= 0),
  produced_weight_mg bigint NOT NULL DEFAULT 0 CHECK (produced_weight_mg >= 0),
  billed_quantity integer NOT NULL DEFAULT 0 CHECK (billed_quantity >= 0),
  billed_weight_mg bigint NOT NULL DEFAULT 0 CHECK (billed_weight_mg >= 0),
  rate_basis text NOT NULL DEFAULT 'per_gram' CHECK (rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
  making_charge_mode text NOT NULL DEFAULT 'per_gram' CHECK (making_charge_mode IN ('per_gram', 'per_piece', 'flat', 'percent')),
  making_charge_paise bigint NOT NULL DEFAULT 0 CHECK (making_charge_paise >= 0),
  making_charge_bps integer NOT NULL DEFAULT 0 CHECK (making_charge_bps >= 0 AND making_charge_bps <= 10000),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.production_batches (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  order_id uuid REFERENCES public.orders(id) ON DELETE RESTRICT,
  batch_number text NOT NULL,
  production_date text NOT NULL,
  responsible_person text,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'completed', 'cancelled')),
  total_input_mg bigint NOT NULL DEFAULT 0 CHECK (total_input_mg >= 0),
  total_output_mg bigint NOT NULL DEFAULT 0 CHECK (total_output_mg >= 0),
  recoverable_scrap_mg bigint NOT NULL DEFAULT 0 CHECK (recoverable_scrap_mg >= 0),
  process_loss_mg bigint NOT NULL DEFAULT 0 CHECK (process_loss_mg >= 0),
  other_adjustment_mg bigint NOT NULL DEFAULT 0,
  unexplained_diff_mg bigint NOT NULL DEFAULT 0,
  adjustment_reason text,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, batch_number)
);

CREATE TABLE IF NOT EXISTS public.production_inputs (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  batch_id uuid NOT NULL REFERENCES public.production_batches(id) ON DELETE RESTRICT,
  material_type text NOT NULL CHECK (material_type IN ('raw_silver', 'scrap', 'wip', 'customer_fine_silver')),
  product_id uuid REFERENCES public.products(id) ON DELETE RESTRICT,
  gross_weight_mg bigint NOT NULL CHECK (gross_weight_mg > 0),
  touch_scaled integer CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
  fine_weight_mg bigint NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
  quantity integer NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.production_outputs (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  batch_id uuid NOT NULL REFERENCES public.production_batches(id) ON DELETE RESTRICT,
  order_item_id uuid REFERENCES public.order_items(id) ON DELETE RESTRICT,
  product_id uuid REFERENCES public.products(id) ON DELETE RESTRICT,
  output_type text NOT NULL CHECK (output_type IN ('finished_goods', 'recoverable_scrap', 'wip')),
  quantity integer NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  gross_weight_mg bigint NOT NULL CHECK (gross_weight_mg > 0),
  touch_scaled integer CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
  fine_weight_mg bigint NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.stock_movements (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  movement_date text NOT NULL,
  stock_bucket text NOT NULL CHECK (stock_bucket IN ('raw_silver', 'wip', 'finished_goods', 'recoverable_scrap', 'customer_fine_silver')),
  product_id uuid REFERENCES public.products(id) ON DELETE RESTRICT,
  customer_id uuid REFERENCES public.customers(id) ON DELETE RESTRICT,
  order_id uuid REFERENCES public.orders(id) ON DELETE RESTRICT,
  movement_type text NOT NULL CHECK (movement_type IN ('opening', 'purchase', 'mfg_consumption', 'mfg_output', 'sale', 'return_restock', 'scrap_recovery', 'adjustment', 'reversal', 'allocation')),
  direction text NOT NULL CHECK (direction IN ('in', 'out')),
  quantity_delta integer NOT NULL DEFAULT 0,
  weight_delta_mg bigint NOT NULL DEFAULT 0,
  touch_scaled integer CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
  fine_weight_delta_mg bigint NOT NULL DEFAULT 0,
  source_type text,
  source_id text,
  reversal_of_id uuid REFERENCES public.stock_movements(id) ON DELETE RESTRICT,
  override_reason text,
  notes text,
  idempotency_key text NOT NULL UNIQUE,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  sync_status text NOT NULL DEFAULT 'synced',
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.packing_records (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  order_item_id uuid REFERENCES public.order_items(id) ON DELETE RESTRICT,
  packed_date text NOT NULL,
  packed_quantity integer NOT NULL DEFAULT 0 CHECK (packed_quantity >= 0),
  packed_weight_mg bigint NOT NULL DEFAULT 0 CHECK (packed_weight_mg >= 0),
  packet_count integer CHECK (packet_count IS NULL OR packet_count >= 0),
  status text NOT NULL DEFAULT 'ready' CHECK (status IN ('ready', 'packed')),
  notes text,
  packed_by text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

-- -----------------------------------------------------------------------------
-- 5. Silver Rates, Rate Locks & Fine Silver (mirrors SQLite v4)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.silver_rates (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  source_type text NOT NULL CHECK (source_type IN ('manual', 'provider')),
  source_name text NOT NULL,
  purity_benchmark text NOT NULL DEFAULT '999',
  unit text NOT NULL DEFAULT 'kg' CHECK (unit IN ('kg', 'g')),
  base_rate_paise_per_kg bigint NOT NULL CHECK (base_rate_paise_per_kg > 0),
  base_rate_e4_per_g bigint NOT NULL CHECK (base_rate_e4_per_g > 0),
  markup_bps_applied integer NOT NULL DEFAULT 0 CHECK (markup_bps_applied >= 0 AND markup_bps_applied <= 10000),
  effective_selling_e4_per_g bigint NOT NULL CHECK (effective_selling_e4_per_g > 0),
  fetched_at timestamptz NOT NULL,
  effective_date text NOT NULL,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'superseded', 'invalid')),
  override_reason text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  sync_status text NOT NULL DEFAULT 'synced',
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.rate_rules (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  scope_type text NOT NULL CHECK (scope_type IN ('default', 'category', 'product', 'customer', 'customer_product')),
  scope_id text,
  markup_bps integer NOT NULL CHECK (markup_bps >= 0 AND markup_bps <= 10000),
  effective_from text NOT NULL,
  effective_to text,
  is_active boolean NOT NULL DEFAULT true,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.rate_locks (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  lock_number text NOT NULL,
  metal text NOT NULL DEFAULT 'silver',
  purity_basis text NOT NULL DEFAULT '999',
  locked_rate_paise_per_kg bigint NOT NULL CHECK (locked_rate_paise_per_kg > 0),
  locked_rate_e4_per_g bigint NOT NULL CHECK (locked_rate_e4_per_g > 0),
  rate_source_ref text,
  locked_at timestamptz NOT NULL,
  total_weight_mg bigint CHECK (total_weight_mg IS NULL OR total_weight_mg > 0),
  total_value_paise bigint CHECK (total_value_paise IS NULL OR total_value_paise > 0),
  adjustment_bps integer NOT NULL DEFAULT 0 CHECK (adjustment_bps >= -10000 AND adjustment_bps <= 10000),
  status text NOT NULL DEFAULT 'available' CHECK (status IN ('available', 'partially_used', 'fully_used', 'cancelled')),
  cancellation_reason text,
  notes text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, lock_number)
);

CREATE TABLE IF NOT EXISTS public.fine_silver_deposits (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  receipt_number text NOT NULL,
  received_at timestamptz NOT NULL,
  holding_type text NOT NULL DEFAULT 'customer_owned' CHECK (holding_type IN ('customer_owned', 'purchased_outright', 'unspecified')),
  gross_weight_mg bigint NOT NULL CHECK (gross_weight_mg > 0),
  touch_scaled integer NOT NULL CHECK (touch_scaled >= 1 AND touch_scaled <= 100000),
  assay_note text,
  verified_touch_scaled integer CHECK (verified_touch_scaled IS NULL OR (verified_touch_scaled >= 1 AND verified_touch_scaled <= 100000)),
  fine_weight_mg bigint NOT NULL CHECK (fine_weight_mg >= 0),
  rate_lock_id uuid REFERENCES public.rate_locks(id) ON DELETE RESTRICT,
  agreed_rate_e4_per_g bigint CHECK (agreed_rate_e4_per_g IS NULL OR agreed_rate_e4_per_g > 0),
  rate_basis text NOT NULL DEFAULT 'per_gram',
  deduction_bps integer NOT NULL DEFAULT 0 CHECK (deduction_bps >= 0 AND deduction_bps <= 10000),
  deduction_paise bigint NOT NULL DEFAULT 0 CHECK (deduction_paise >= 0),
  gross_fine_value_paise bigint NOT NULL DEFAULT 0 CHECK (gross_fine_value_paise >= 0),
  accepted_value_paise bigint NOT NULL DEFAULT 0 CHECK (accepted_value_paise >= 0),
  manual_override_reason text,
  notes text,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'partially_used', 'fully_used', 'cancelled')),
  idempotency_key text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, receipt_number)
);

CREATE TABLE IF NOT EXISTS public.fine_silver_allocations (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  deposit_id uuid NOT NULL REFERENCES public.fine_silver_deposits(id) ON DELETE RESTRICT,
  order_id uuid REFERENCES public.orders(id) ON DELETE RESTRICT,
  invoice_id uuid,
  consumed_fine_weight_mg bigint NOT NULL CHECK (consumed_fine_weight_mg > 0),
  consumed_value_paise bigint NOT NULL DEFAULT 0 CHECK (consumed_value_paise >= 0),
  settlement_type text NOT NULL DEFAULT 'metal_against_order' CHECK (settlement_type IN ('metal_against_order', 'explicit_cash_settlement')),
  linked_payment_id uuid,
  allocated_at timestamptz NOT NULL,
  notes text,
  idempotency_key text NOT NULL UNIQUE,
  created_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.fine_silver_movements (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  deposit_id uuid NOT NULL REFERENCES public.fine_silver_deposits(id) ON DELETE RESTRICT,
  movement_date text NOT NULL,
  movement_type text NOT NULL CHECK (movement_type IN ('deposit', 'allocation', 'return', 'adjustment', 'reversal')),
  fine_weight_delta_mg bigint NOT NULL,
  value_delta_paise bigint NOT NULL DEFAULT 0,
  source_type text,
  source_id text,
  reversal_of_id uuid REFERENCES public.fine_silver_movements(id) ON DELETE RESTRICT,
  notes text,
  idempotency_key text NOT NULL UNIQUE,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  sync_status text NOT NULL DEFAULT 'synced',
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

-- -----------------------------------------------------------------------------
-- 6. Billing, Payments, Ledger, Returns & Credit Notes (mirrors SQLite v5–v6)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.invoices (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  order_id uuid REFERENCES public.orders(id) ON DELETE RESTRICT,
  invoice_number text NOT NULL,
  invoice_date text NOT NULL,
  due_date text,
  is_gst_invoice boolean NOT NULL DEFAULT true,
  gst_mode text NOT NULL DEFAULT 'intra_state' CHECK (gst_mode IN ('intra_state', 'inter_state', 'none')),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'issued', 'cancelled')),
  business_snapshot_json jsonb NOT NULL,
  customer_snapshot_json jsonb NOT NULL,
  rate_snapshot_json jsonb NOT NULL,
  subtotal_paise bigint NOT NULL DEFAULT 0 CHECK (subtotal_paise >= 0),
  discount_paise bigint NOT NULL DEFAULT 0 CHECK (discount_paise >= 0),
  taxable_value_paise bigint NOT NULL DEFAULT 0 CHECK (taxable_value_paise >= 0),
  cgst_paise bigint NOT NULL DEFAULT 0 CHECK (cgst_paise >= 0),
  sgst_paise bigint NOT NULL DEFAULT 0 CHECK (sgst_paise >= 0),
  igst_paise bigint NOT NULL DEFAULT 0 CHECK (igst_paise >= 0),
  round_off_paise bigint NOT NULL DEFAULT 0,
  total_paise bigint NOT NULL DEFAULT 0 CHECK (total_paise >= 0),
  payment_terms_days integer NOT NULL DEFAULT 0 CHECK (payment_terms_days >= 0),
  notes text,
  terms_snapshot text,
  cancellation_reason text,
  cancelled_at timestamptz,
  cancelled_by uuid,
  idempotency_key text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, invoice_number)
);

CREATE TABLE IF NOT EXISTS public.invoice_items (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  invoice_id uuid NOT NULL REFERENCES public.invoices(id) ON DELETE RESTRICT,
  order_item_id uuid REFERENCES public.order_items(id) ON DELETE RESTRICT,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  product_name_snapshot text NOT NULL,
  sku_snapshot text,
  hsn_code text,
  quantity integer NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  gross_weight_mg bigint NOT NULL DEFAULT 0 CHECK (gross_weight_mg >= 0),
  touch_scaled integer CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
  fine_weight_mg bigint NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
  rate_basis text NOT NULL DEFAULT 'per_gram' CHECK (rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
  base_rate_e4_per_g bigint NOT NULL DEFAULT 0 CHECK (base_rate_e4_per_g >= 0),
  markup_bps integer NOT NULL DEFAULT 0 CHECK (markup_bps >= 0 AND markup_bps <= 10000),
  applied_rate_e4_per_g bigint NOT NULL DEFAULT 0 CHECK (applied_rate_e4_per_g >= 0),
  rate_rule_snapshot_json jsonb NOT NULL,
  metal_value_paise bigint NOT NULL DEFAULT 0 CHECK (metal_value_paise >= 0),
  making_charge_paise bigint NOT NULL DEFAULT 0 CHECK (making_charge_paise >= 0),
  wastage_charge_paise bigint NOT NULL DEFAULT 0 CHECK (wastage_charge_paise >= 0),
  other_charge_paise bigint NOT NULL DEFAULT 0 CHECK (other_charge_paise >= 0),
  discount_paise bigint NOT NULL DEFAULT 0 CHECK (discount_paise >= 0),
  taxable_value_paise bigint NOT NULL DEFAULT 0 CHECK (taxable_value_paise >= 0),
  gst_bps integer NOT NULL DEFAULT 0 CHECK (gst_bps >= 0 AND gst_bps <= 10000),
  gst_paise bigint NOT NULL DEFAULT 0 CHECK (gst_paise >= 0),
  line_total_paise bigint NOT NULL DEFAULT 0 CHECK (line_total_paise >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.payments (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  payment_number text NOT NULL,
  payment_date text NOT NULL,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  method text NOT NULL CHECK (method IN ('cash', 'bank_transfer', 'upi', 'cheque', 'other', 'metal_settlement')),
  reference_no text,
  notes text,
  status text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'reversed')),
  reversal_of_id uuid REFERENCES public.payments(id) ON DELETE RESTRICT,
  reversal_reason text,
  idempotency_key text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, payment_number)
);

CREATE TABLE IF NOT EXISTS public.payment_allocations (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  payment_id uuid NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
  invoice_id uuid NOT NULL REFERENCES public.invoices(id) ON DELETE RESTRICT,
  allocated_paise bigint NOT NULL CHECK (allocated_paise > 0),
  allocated_at timestamptz NOT NULL,
  created_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.ledger_entries (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  entry_date text NOT NULL,
  entry_type text NOT NULL CHECK (entry_type IN ('opening_balance', 'invoice_debit', 'payment_credit', 'credit_note', 'debit_note', 'adjustment', 'reversal')),
  debit_paise bigint NOT NULL DEFAULT 0 CHECK (debit_paise >= 0),
  credit_paise bigint NOT NULL DEFAULT 0 CHECK (credit_paise >= 0),
  source_type text,
  source_id text,
  description text NOT NULL,
  reversal_of_id uuid REFERENCES public.ledger_entries(id) ON DELETE RESTRICT,
  idempotency_key text NOT NULL UNIQUE,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  sync_status text NOT NULL DEFAULT 'synced',
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.returns (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  invoice_id uuid NOT NULL REFERENCES public.invoices(id) ON DELETE RESTRICT,
  order_id uuid REFERENCES public.orders(id) ON DELETE RESTRICT,
  return_number text NOT NULL,
  return_date text NOT NULL,
  reason_category text NOT NULL CHECK (reason_category IN ('defect', 'wrong_item', 'excess', 'other')),
  reason_notes text,
  inspection_status text NOT NULL DEFAULT 'pending' CHECK (inspection_status IN ('pending', 'inspected', 'resolved')),
  replacement_order_id uuid REFERENCES public.orders(id) ON DELETE RESTRICT,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, return_number)
);

CREATE TABLE IF NOT EXISTS public.return_items (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  return_id uuid NOT NULL REFERENCES public.returns(id) ON DELETE RESTRICT,
  invoice_item_id uuid NOT NULL REFERENCES public.invoice_items(id) ON DELETE RESTRICT,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  returned_quantity integer NOT NULL DEFAULT 0 CHECK (returned_quantity >= 0),
  returned_weight_mg bigint NOT NULL DEFAULT 0 CHECK (returned_weight_mg >= 0),
  touch_scaled integer CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
  accepted_quantity integer NOT NULL DEFAULT 0 CHECK (accepted_quantity >= 0),
  accepted_weight_mg bigint NOT NULL DEFAULT 0 CHECK (accepted_weight_mg >= 0),
  rejected_quantity integer NOT NULL DEFAULT 0 CHECK (rejected_quantity >= 0),
  rejected_weight_mg bigint NOT NULL DEFAULT 0 CHECK (rejected_weight_mg >= 0),
  outcome text CHECK (outcome IS NULL OR outcome IN ('restock', 'repair', 'rework', 'scrap_reject', 'replace', 'credit_note')),
  inspection_notes text,
  override_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.credit_notes (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  invoice_id uuid REFERENCES public.invoices(id) ON DELETE RESTRICT,
  return_id uuid REFERENCES public.returns(id) ON DELETE RESTRICT,
  credit_note_number text NOT NULL,
  issue_date text NOT NULL,
  amount_paise bigint NOT NULL CHECK (amount_paise > 0),
  reason text NOT NULL,
  status text NOT NULL DEFAULT 'issued' CHECK (status IN ('issued', 'cancelled')),
  idempotency_key text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_by uuid,
  sync_status text NOT NULL DEFAULT 'synced',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  server_updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, credit_note_number)
);

-- Attach `server_updated_at` triggers to all synced tables
DO $$
DECLARE
  t text;
  tbls text[] := ARRAY[
    'businesses', 'profiles', 'business_members', 'business_settings',
    'audit_logs', 'sync_conflicts', 'customers', 'suppliers',
    'product_categories', 'products', 'orders', 'order_items',
    'production_batches', 'production_inputs', 'production_outputs',
    'stock_movements', 'packing_records', 'silver_rates', 'rate_rules',
    'rate_locks', 'fine_silver_deposits', 'fine_silver_allocations',
    'fine_silver_movements', 'invoices', 'invoice_items', 'payments',
    'payment_allocations', 'ledger_entries', 'returns', 'return_items',
    'credit_notes'
  ];
BEGIN
  FOREACH t IN ARRAY tbls LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_touch_%I ON public.%I;', t, t);
    EXECUTE format(
      'CREATE TRIGGER trg_touch_%I BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.touch_server_updated_at();',
      t, t
    );
  END LOOP;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Security Helper Functions (`SECURITY DEFINER SET search_path = public`)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_business_member(target_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.business_members bm
    WHERE bm.business_id = target_business_id
      AND bm.profile_id = auth.uid()
      AND bm.is_active = true
  );
$$;

CREATE OR REPLACE FUNCTION public.has_business_role(target_business_id uuid, allowed_roles text[])
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.business_members bm
    WHERE bm.business_id = target_business_id
      AND bm.profile_id = auth.uid()
      AND bm.is_active = true
      AND bm.role = ANY(allowed_roles)
  );
$$;

CREATE OR REPLACE FUNCTION public.is_business_owner(target_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_business_role(target_business_id, ARRAY['owner']);
$$;

-- Lightweight health probe RPC used by SyncEngine before draining outbox.
CREATE OR REPLACE FUNCTION public.sync_health_probe()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT jsonb_build_object(
    'ok', true,
    'authenticated', (auth.uid() IS NOT NULL),
    'server_time', clock_timestamp()
  );
$$;

-- Controlled RPC to create a business and attach `auth.uid()` as initial owner.
-- Prevents direct client self-insertion into arbitrary businesses.
CREATE OR REPLACE FUNCTION public.bootstrap_business(
  p_business_id uuid,
  p_name text,
  p_full_name text DEFAULT NULL,
  p_gstin text DEFAULT NULL,
  p_city text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_phone text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_existing_owner boolean;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required to bootstrap a business';
  END IF;

  INSERT INTO public.profiles (id, full_name, is_local_only)
  VALUES (v_uid, COALESCE(NULLIF(trim(p_full_name), ''), 'Owner'), false)
  ON CONFLICT (id) DO NOTHING;

  SELECT EXISTS (
    SELECT 1 FROM public.business_members
    WHERE business_id = p_business_id AND profile_id = v_uid AND role = 'owner'
  ) INTO v_existing_owner;

  IF EXISTS (SELECT 1 FROM public.businesses WHERE id = p_business_id) THEN
    IF v_existing_owner THEN
      RETURN jsonb_build_object('status', 'already_linked', 'business_id', p_business_id);
    END IF;
    RAISE EXCEPTION 'Business % already exists and caller is not an owner', p_business_id;
  END IF;

  INSERT INTO public.businesses (id, name, gstin, city, state, phone, created_by, updated_by)
  VALUES (p_business_id, trim(p_name), p_gstin, p_city, p_state, p_phone, v_uid, v_uid);

  INSERT INTO public.business_members (id, business_id, profile_id, role, is_active, created_by, updated_by)
  VALUES (gen_random_uuid(), p_business_id, v_uid, 'owner', true, v_uid, v_uid);

  INSERT INTO public.business_settings (business_id, created_by, updated_by)
  VALUES (p_business_id, v_uid, v_uid)
  ON CONFLICT (business_id) DO NOTHING;

  INSERT INTO public.audit_logs (
    id, business_id, actor_profile_id, action, entity_type, entity_id, reason
  ) VALUES (
    gen_random_uuid(), p_business_id, v_uid, 'cloud_business_bootstrapped',
    'businesses', p_business_id::text, 'Linked via bootstrap_business RPC'
  );

  RETURN jsonb_build_object('status', 'created', 'business_id', p_business_id);
END;
$$;

-- Server-side idempotent sync mutation RPC (`OFF-06` + `OFF-07`).
-- Checks membership, deduplicates by `idempotency_key`, protects immutable
-- snapshots and append-only tables, and reports version conflicts cleanly.
CREATE OR REPLACE FUNCTION public.apply_sync_mutation(
  p_business_id uuid,
  p_entity_type text,
  p_entity_id text,
  p_operation text,
  p_idempotency_key text,
  p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_existing_resp jsonb;
  v_pk_col text := 'id';
  v_server_row jsonb;
  v_server_ver integer;
  v_local_ver integer;
  v_update_set text;
  v_response jsonb;
  v_mutable_tables text[] := ARRAY[
    'businesses', 'business_settings', 'customers', 'suppliers',
    'product_categories', 'products', 'orders', 'order_items',
    'production_batches', 'production_inputs', 'production_outputs',
    'packing_records', 'rate_rules', 'returns', 'return_items'
  ];
  v_append_only_tables text[] := ARRAY[
    'stock_movements', 'ledger_entries', 'payments', 'payment_allocations',
    'fine_silver_movements', 'audit_logs', 'silver_rates'
  ];
  v_immutable_snapshot_tables text[] := ARRAY[
    'invoices', 'invoice_items', 'rate_locks', 'fine_silver_deposits',
    'fine_silver_allocations', 'credit_notes'
  ];
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT public.is_business_member(p_business_id) THEN
    RAISE EXCEPTION 'Not authorized for business %', p_business_id;
  END IF;

  -- Idempotency check (`OFF-06`)
  SELECT response_json INTO v_existing_resp
  FROM public.processed_idempotency_keys
  WHERE idempotency_key = p_idempotency_key;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'status', 'duplicate_ignored',
      'idempotency_key', p_idempotency_key,
      'previous', v_existing_resp
    );
  END IF;

  IF p_entity_type = 'business_settings' THEN
    v_pk_col := 'business_id';
  END IF;

  IF p_entity_type = ANY(v_append_only_tables) THEN
    -- Append-only: never overwrite existing UUID rows.
    EXECUTE format(
      'SELECT to_jsonb(t) FROM public.%I t WHERE t.%I = $1::uuid AND t.business_id = $2',
      p_entity_type, v_pk_col
    ) INTO v_server_row USING p_entity_id, p_business_id;

    IF v_server_row IS NOT NULL THEN
      v_response := jsonb_build_object('status', 'synced', 'note', 'already_exists_append_only');
    ELSE
      -- Client sends normalized JSON matching table columns (booleans as true/false).
      EXECUTE format(
        'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO NOTHING',
        p_entity_type, p_entity_type, v_pk_col
      ) USING p_payload;
      v_response := jsonb_build_object('status', 'synced', 'entity_type', p_entity_type, 'entity_id', p_entity_id);
    END IF;
  ELSIF p_entity_type = ANY(v_immutable_snapshot_tables) THEN
    EXECUTE format(
      'SELECT to_jsonb(t) FROM public.%I t WHERE t.%I = $1::uuid AND t.business_id = $2',
      p_entity_type, v_pk_col
    ) INTO v_server_row USING p_entity_id, p_business_id;

    IF v_server_row IS NOT NULL AND (v_server_row->>'status') IN ('issued', 'confirmed', 'active', 'fully_used') AND p_operation = 'update' THEN
      v_response := jsonb_build_object(
        'status', 'conflict',
        'reason', 'immutable_snapshot_cannot_be_overwritten',
        'server_payload', v_server_row
      );
    ELSE
      IF v_server_row IS NULL THEN
        EXECUTE format(
          'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO NOTHING',
          p_entity_type, p_entity_type, v_pk_col
        ) USING p_payload;
      END IF;
      v_response := jsonb_build_object('status', 'synced', 'entity_type', p_entity_type, 'entity_id', p_entity_id);
    END IF;
  ELSIF p_entity_type = ANY(v_mutable_tables) THEN
    IF p_entity_type = 'businesses' THEN
      SELECT to_jsonb(b) INTO v_server_row FROM public.businesses b WHERE b.id = p_entity_id::uuid;
    ELSE
      EXECUTE format(
        'SELECT to_jsonb(t) FROM public.%I t WHERE t.%I = $1::uuid AND t.business_id = $2',
        p_entity_type, v_pk_col
      ) INTO v_server_row USING p_entity_id, p_business_id;
    END IF;

    v_local_ver := COALESCE((p_payload->>'version')::integer, 1);
    v_server_ver := COALESCE((v_server_row->>'version')::integer, 0);

    IF p_operation = 'update' AND v_server_row IS NOT NULL AND v_server_ver >= v_local_ver THEN
      v_response := jsonb_build_object(
        'status', 'conflict',
        'reason', 'server_version_diverged',
        'server_payload', v_server_row
      );
    ELSE
      SELECT string_agg(format('%I = EXCLUDED.%I', c.column_name, c.column_name), ', ')
      INTO v_update_set
      FROM information_schema.columns c
      WHERE c.table_schema = 'public'
        AND c.table_name = p_entity_type
        AND c.column_name <> v_pk_col
        AND c.column_name <> 'server_updated_at'
        AND p_payload ? c.column_name;

      EXECUTE format(
        'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO UPDATE SET %s',
        p_entity_type, p_entity_type, v_pk_col, v_update_set
      ) USING p_payload;
      v_response := jsonb_build_object('status', 'synced', 'entity_type', p_entity_type, 'entity_id', p_entity_id);
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported sync entity type: %', p_entity_type;
  END IF;

  INSERT INTO public.processed_idempotency_keys (
    idempotency_key, business_id, entity_type, entity_id, operation, actor_profile_id, response_json
  ) VALUES (
    p_idempotency_key, p_business_id, p_entity_type, p_entity_id, p_operation, v_uid, v_response
  );

  RETURN v_response;
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. Row Level Security (RLS) on Every Business-Owned Table
-- -----------------------------------------------------------------------------
ALTER TABLE public.businesses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.business_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.processed_idempotency_keys ENABLE ROW LEVEL SECURITY;

-- profiles: users can read/update only their own profile
DROP POLICY IF EXISTS profiles_select_own ON public.profiles;
CREATE POLICY profiles_select_own ON public.profiles
  FOR SELECT USING (id = auth.uid());

DROP POLICY IF EXISTS profiles_insert_own ON public.profiles;
CREATE POLICY profiles_insert_own ON public.profiles
  FOR INSERT WITH CHECK (id = auth.uid());

DROP POLICY IF EXISTS profiles_update_own ON public.profiles;
CREATE POLICY profiles_update_own ON public.profiles
  FOR UPDATE USING (id = auth.uid()) WITH CHECK (id = auth.uid());

-- businesses: members can read; only owners can update (creation goes via bootstrap_business RPC)
DROP POLICY IF EXISTS businesses_select_member ON public.businesses;
CREATE POLICY businesses_select_member ON public.businesses
  FOR SELECT USING (public.is_business_member(id));

DROP POLICY IF EXISTS businesses_update_owner ON public.businesses;
CREATE POLICY businesses_update_owner ON public.businesses
  FOR UPDATE USING (public.is_business_owner(id)) WITH CHECK (public.is_business_owner(id));

-- business_members: strictly locked down!
-- Users CANNOT insert or promote themselves into another business.
-- Only an active owner of that business may manage memberships.
DROP POLICY IF EXISTS bm_select_member ON public.business_members;
CREATE POLICY bm_select_member ON public.business_members
  FOR SELECT USING (profile_id = auth.uid() OR public.is_business_member(business_id));

DROP POLICY IF EXISTS bm_insert_owner_only ON public.business_members;
CREATE POLICY bm_insert_owner_only ON public.business_members
  FOR INSERT WITH CHECK (public.is_business_owner(business_id));

DROP POLICY IF EXISTS bm_update_owner_only ON public.business_members;
CREATE POLICY bm_update_owner_only ON public.business_members
  FOR UPDATE USING (public.is_business_owner(business_id))
  WITH CHECK (public.is_business_owner(business_id));

-- processed_idempotency_keys: members can read their business keys; no direct deletes
DROP POLICY IF EXISTS pik_select_member ON public.processed_idempotency_keys;
CREATE POLICY pik_select_member ON public.processed_idempotency_keys
  FOR SELECT USING (public.is_business_member(business_id));

-- Standard member-scoped policies on operational/master tables (NO DELETE policies)
DO $$
DECLARE
  t text;
  tbls text[] := ARRAY[
    'customers', 'suppliers', 'product_categories', 'products',
    'orders', 'order_items', 'production_batches', 'production_inputs',
    'production_outputs', 'packing_records', 'rate_rules', 'returns',
    'return_items', 'sync_conflicts'
  ];
BEGIN
  FOREACH t IN ARRAY tbls LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
    EXECUTE format('DROP POLICY IF EXISTS %I_select ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_select ON public.%I FOR SELECT USING (public.is_business_member(business_id));',
      t, t
    );
    EXECUTE format('DROP POLICY IF EXISTS %I_insert ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_insert ON public.%I FOR INSERT WITH CHECK (public.is_business_member(business_id));',
      t, t
    );
    EXECUTE format('DROP POLICY IF EXISTS %I_update ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_update ON public.%I FOR UPDATE USING (public.is_business_member(business_id)) WITH CHECK (public.is_business_member(business_id));',
      t, t
    );
  END LOOP;
END;
$$;

-- business_settings: members read; owner/manager update
ALTER TABLE public.business_settings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS bs_select_member ON public.business_settings;
CREATE POLICY bs_select_member ON public.business_settings
  FOR SELECT USING (public.is_business_member(business_id));
DROP POLICY IF EXISTS bs_update_mgr ON public.business_settings;
CREATE POLICY bs_update_mgr ON public.business_settings
  FOR UPDATE USING (public.has_business_role(business_id, ARRAY['owner', 'manager']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner', 'manager']));

-- Append-only & immutable financial/stock/metal/audit tables:
-- SELECT + INSERT for members; NO UPDATE on pure append-only tables; NO DELETE policies anywhere.
DO $$
DECLARE
  t text;
  append_tbls text[] := ARRAY[
    'audit_logs', 'stock_movements', 'ledger_entries',
    'payment_allocations', 'fine_silver_movements', 'silver_rates'
  ];
BEGIN
  FOREACH t IN ARRAY append_tbls LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
    EXECUTE format('DROP POLICY IF EXISTS %I_select ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_select ON public.%I FOR SELECT USING (public.is_business_member(business_id));',
      t, t
    );
    EXECUTE format('DROP POLICY IF EXISTS %I_insert ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_insert ON public.%I FOR INSERT WITH CHECK (public.is_business_member(business_id));',
      t, t
    );
  END LOOP;
END;
$$;

-- Snapshot/reversal-capable financial tables:
-- Members can read & insert; only owner/manager may update (e.g., draft -> issued, or cancel/reverse status).
-- Destructive DELETE policies are strictly omitted.
DO $$
DECLARE
  t text;
  fin_tbls text[] := ARRAY[
    'invoices', 'invoice_items', 'payments', 'credit_notes',
    'rate_locks', 'fine_silver_deposits', 'fine_silver_allocations'
  ];
BEGIN
  FOREACH t IN ARRAY fin_tbls LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
    EXECUTE format('DROP POLICY IF EXISTS %I_select ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_select ON public.%I FOR SELECT USING (public.is_business_member(business_id));',
      t, t
    );
    EXECUTE format('DROP POLICY IF EXISTS %I_insert ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_insert ON public.%I FOR INSERT WITH CHECK (public.is_business_member(business_id));',
      t, t
    );
    EXECUTE format('DROP POLICY IF EXISTS %I_update_mgr ON public.%I;', t, t);
    EXECUTE format(
      'CREATE POLICY %I_update_mgr ON public.%I FOR UPDATE USING (public.has_business_role(business_id, ARRAY[''owner'', ''manager''])) WITH CHECK (public.has_business_role(business_id, ARRAY[''owner'', ''manager'']));',
      t, t
    );
  END LOOP;
END;
$$;
