-- ============================================================================
-- VP Silver Wholesale Management System — Phase 7 Supabase PostgreSQL Schema
-- File: supabase/migrations/202612220001_phase7_schema.sql
--
-- Precision rules (ZERO floating-point financial or weight columns):
--   *_paise           BIGINT  (1 INR = 100 paise)
--   *_paise_per_kg    BIGINT  (1 INR/kg = 100)
--   *_micro_inr_per_g BIGINT  (1 INR/g = 1,000,000)
--   *_mg              BIGINT  (1 g = 1,000 mg; 1 kg = 1,000,000 mg)
--   *_touch_x100      INTEGER (0..100000; 925 = 92500)
--   *_pct_x10000      INTEGER (1% = 10000; 2% = 20000)
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Helper trigger to stamp server-assigned delta-sync cursor on every write.
CREATE OR REPLACE FUNCTION public.set_server_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.server_updated_at := clock_timestamp();
  RETURN NEW;
END;
$$;

-- ----------------------------------------------------------------------------
-- 1. Core multi-business, identity, membership, settings, devices & sequences
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY,
  auth_user_id UUID UNIQUE REFERENCES auth.users(id) ON DELETE SET NULL,
  full_name TEXT NOT NULL,
  email TEXT,
  phone TEXT,
  is_local_only BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS public.businesses (
  id UUID PRIMARY KEY,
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
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  created_by UUID REFERENCES public.profiles(id),
  updated_by UUID REFERENCES public.profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  is_deleted BOOLEAN NOT NULL DEFAULT false,
  deleted_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS public.business_members (
  id UUID PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  profile_id UUID NOT NULL REFERENCES public.profiles(id),
  role TEXT NOT NULL CHECK (role IN ('platform_admin', 'owner', 'manager', 'employee', 'viewer')),
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  created_by UUID REFERENCES public.profiles(id),
  updated_by UUID REFERENCES public.profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  is_deleted BOOLEAN NOT NULL DEFAULT false,
  deleted_at TIMESTAMPTZ,
  UNIQUE (business_id, id),
  UNIQUE (business_id, profile_id)
);

CREATE TABLE IF NOT EXISTS public.business_settings (
  id UUID PRIMARY KEY,
  business_id UUID NOT NULL UNIQUE REFERENCES public.businesses(id),
  currency_code TEXT NOT NULL DEFAULT 'INR',
  default_weight_unit TEXT NOT NULL DEFAULT 'g' CHECK (default_weight_unit IN ('g', 'kg')),
  gst_enabled BOOLEAN NOT NULL DEFAULT false,
  default_gst_rate_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_gst_rate_pct_x10000 >= 0),
  invoice_prefix TEXT NOT NULL DEFAULT 'INV',
  invoice_footer_terms TEXT,
  default_silver_markup_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_silver_markup_pct_x10000 >= 0),
  default_fine_deduction_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_fine_deduction_pct_x10000 >= 0),
  default_fine_deduction_basis TEXT NOT NULL DEFAULT 'none'
    CHECK (default_fine_deduction_basis IN ('none', 'fine_weight', 'rate', 'final_value')),
  default_fine_valuation_mode TEXT NOT NULL DEFAULT 'formula'
    CHECK (default_fine_valuation_mode IN ('formula', 'direct_agreed', 'metal_only')),
  default_fine_ownership_mode TEXT NOT NULL DEFAULT 'ask'
    CHECK (default_fine_ownership_mode IN ('ask', 'customer_owned', 'outright_purchase')),
  default_making_charge_method TEXT NOT NULL DEFAULT 'per_gram',
  default_making_charge_paise BIGINT NOT NULL DEFAULT 0 CHECK (default_making_charge_paise >= 0),
  default_wastage_method TEXT NOT NULL DEFAULT 'none',
  default_wastage_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_wastage_pct_x10000 >= 0),
  rounding_mode TEXT NOT NULL DEFAULT 'half_up' CHECK (rounding_mode IN ('half_up', 'half_even', 'floor', 'ceil')),
  invoice_total_rounding TEXT NOT NULL DEFAULT 'none' CHECK (invoice_total_rounding IN ('none', 'nearest_rupee')),
  invoice_number_include_fy BOOLEAN NOT NULL DEFAULT true,
  manual_rate_fallback_enabled BOOLEAN NOT NULL DEFAULT true,
  require_packing_before_billing BOOLEAN NOT NULL DEFAULT false,
  default_payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (default_payment_terms_days >= 0),
  default_credit_limit_paise BIGINT CHECK (default_credit_limit_paise IS NULL OR default_credit_limit_paise >= 0),
  allow_negative_stock_override BOOLEAN NOT NULL DEFAULT false,
  stale_rate_threshold_hours INTEGER NOT NULL DEFAULT 12 CHECK (stale_rate_threshold_hours > 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  created_by UUID REFERENCES public.profiles(id),
  updated_by UUID REFERENCES public.profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  UNIQUE (business_id, id)
);

CREATE TABLE IF NOT EXISTS public.registered_devices (
  id UUID PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  device_uuid UUID NOT NULL,
  device_code TEXT NOT NULL CHECK (length(trim(device_code)) >= 1 AND device_code = upper(device_code)),
  device_name TEXT NOT NULL,
  platform TEXT NOT NULL CHECK (platform IN ('windows', 'android', 'other')),
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (business_id, id),
  UNIQUE (business_id, device_uuid),
  UNIQUE (business_id, device_code)
);

-- ----------------------------------------------------------------------------
-- 2. Master Data (Customers, Categories, Products)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.customers (
  id UUID PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  customer_code TEXT,
  name TEXT NOT NULL,
  contact_person TEXT,
  phone TEXT NOT NULL,
  phone_normalized TEXT NOT NULL,
  alternate_phone TEXT,
  email TEXT,
  gstin TEXT,
  gstin_normalized TEXT,
  billing_address TEXT,
  shipping_address TEXT,
  city TEXT,
  state TEXT,
  pin_code TEXT,
  opening_balance_paise BIGINT NOT NULL DEFAULT 0,
  credit_limit_paise BIGINT CHECK (credit_limit_paise IS NULL OR credit_limit_paise >= 0),
  payment_terms_days INTEGER CHECK (payment_terms_days IS NULL OR payment_terms_days >= 0),
  notes TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  created_by UUID REFERENCES public.profiles(id),
  updated_by UUID REFERENCES public.profiles(id),
  row_version INTEGER NOT NULL DEFAULT 1,
  is_deleted BOOLEAN NOT NULL DEFAULT false,
  deleted_at TIMESTAMPTZ,
  UNIQUE (business_id, id)
);

CREATE TABLE IF NOT EXISTS public.product_categories (
  id UUID PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  name TEXT NOT NULL,
  name_normalized TEXT NOT NULL,
  description TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  row_version INTEGER NOT NULL DEFAULT 1,
  is_deleted BOOLEAN NOT NULL DEFAULT false,
  UNIQUE (business_id, id),
  UNIQUE (business_id, name_normalized)
);

CREATE TABLE IF NOT EXISTS public.products (
  id UUID PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  category_id UUID NOT NULL,
  sku TEXT NOT NULL,
  sku_normalized TEXT NOT NULL,
  name TEXT NOT NULL,
  description TEXT,
  default_touch_x100 INTEGER CHECK (default_touch_x100 IS NULL OR (default_touch_x100 BETWEEN 0 AND 100000)),
  weight_basis TEXT NOT NULL DEFAULT 'gross',
  default_unit TEXT NOT NULL DEFAULT 'g',
  default_piece_weight_mg BIGINT,
  rate_basis TEXT NOT NULL DEFAULT 'per_gram',
  default_making_charge_paise BIGINT NOT NULL DEFAULT 0,
  default_making_charge_basis TEXT NOT NULL DEFAULT 'per_gram',
  default_wastage_pct_x10000 INTEGER NOT NULL DEFAULT 0,
  hsn_code TEXT,
  gst_rate_pct_x10000 INTEGER,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  row_version INTEGER NOT NULL DEFAULT 1,
  is_deleted BOOLEAN NOT NULL DEFAULT false,
  UNIQUE (business_id, id),
  UNIQUE (business_id, sku_normalized),
  FOREIGN KEY (business_id, category_id) REFERENCES public.product_categories(business_id, id) ON DELETE RESTRICT
);

-- ----------------------------------------------------------------------------
-- 3. Generic sync envelope mirror + server-side idempotency registry
--    Allows idempotent upload/download for every V1–V7 domain entity while
--    enforcing tenant safety, role permissions, and immutability rules.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.synced_records (
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  entity_type TEXT NOT NULL,
  entity_id UUID NOT NULL,
  payload_json JSONB NOT NULL,
  row_version INTEGER NOT NULL DEFAULT 1,
  is_immutable BOOLEAN NOT NULL DEFAULT false,
  updated_by_auth_uid UUID REFERENCES auth.users(id),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (business_id, entity_type, entity_id)
);

CREATE INDEX IF NOT EXISTS idx_synced_records_cursor
  ON public.synced_records (business_id, entity_type, server_updated_at, entity_id);

-- Server-side idempotency table: duplicate uploads with the same key NEVER double-apply.
CREATE TABLE IF NOT EXISTS public.processed_sync_operations (
  idempotency_key UUID PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  entity_type TEXT NOT NULL,
  entity_id UUID NOT NULL,
  operation TEXT NOT NULL CHECK (operation IN ('insert', 'update', 'soft_delete', 'rpc')),
  processed_by_auth_uid UUID REFERENCES auth.users(id),
  processed_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  result_status TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.audit_logs (
  id UUID PRIMARY KEY,
  business_id UUID NOT NULL REFERENCES public.businesses(id),
  actor_profile_id UUID REFERENCES public.profiles(id),
  device_id TEXT,
  action TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  before_json JSONB,
  after_json JSONB,
  reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  server_updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (business_id, id)
);

-- Indexes for common cloud queries
CREATE INDEX IF NOT EXISTS idx_business_members_auth_lookup
  ON public.business_members (business_id, profile_id) WHERE is_active = true AND is_deleted = false;
CREATE INDEX IF NOT EXISTS idx_customers_biz_updated
  ON public.customers (business_id, server_updated_at, id);
CREATE INDEX IF NOT EXISTS idx_products_biz_updated
  ON public.products (business_id, server_updated_at, id);
CREATE INDEX IF NOT EXISTS idx_audit_logs_biz_entity
  ON public.audit_logs (business_id, entity_type, entity_id);

-- Stamp server_updated_at triggers
DROP TRIGGER IF EXISTS trg_businesses_server_ts ON public.businesses;
CREATE TRIGGER trg_businesses_server_ts BEFORE INSERT OR UPDATE ON public.businesses
  FOR EACH ROW EXECUTE FUNCTION public.set_server_updated_at();

DROP TRIGGER IF EXISTS trg_business_settings_server_ts ON public.business_settings;
CREATE TRIGGER trg_business_settings_server_ts BEFORE INSERT OR UPDATE ON public.business_settings
  FOR EACH ROW EXECUTE FUNCTION public.set_server_updated_at();

DROP TRIGGER IF EXISTS trg_customers_server_ts ON public.customers;
CREATE TRIGGER trg_customers_server_ts BEFORE INSERT OR UPDATE ON public.customers
  FOR EACH ROW EXECUTE FUNCTION public.set_server_updated_at();

DROP TRIGGER IF EXISTS trg_products_server_ts ON public.products;
CREATE TRIGGER trg_products_server_ts BEFORE INSERT OR UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.set_server_updated_at();

DROP TRIGGER IF EXISTS trg_synced_records_server_ts ON public.synced_records;
CREATE TRIGGER trg_synced_records_server_ts BEFORE INSERT OR UPDATE ON public.synced_records
  FOR EACH ROW EXECUTE FUNCTION public.set_server_updated_at();
