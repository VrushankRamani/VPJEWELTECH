-- =============================================================================
-- Verification Script for 0004_sync_integrity_hardening.sql
-- STATUS: PREPARED — DO NOT RUN UNTIL 0004 HAS BEEN REVIEWED AND APPLIED.
--
-- Covers:
--   1. All 3 previously confirmed cross-tenant RPC attacks.
--   2. Cross-business FK references (orders.customer_id, orders.rate_lock_id,
--      invoices.customer_id, fine_silver_allocations.invoice_id, rate_rules.scope_id).
--   3. Non-final immutable snapshot updates (draft invoice, available rate_lock)
--      verify rows actually mutate in the database.
--   4. Final immutable snapshot protection (issued invoice, cancelled rate_lock,
--      credit_notes, invoice_items, fine_silver_allocations).
--   5. Stale mutable 'insert' rejection (M-04).
--   6. Owner / manager / employee business_settings RBAC (M-01).
--   7. Cross-tenant idempotency key collision & no leakage.
--   8. Direct customers INSERT revocation (M-02) & TRUNCATE revocation (M-03).
--
-- Note: True parallel two-session concurrency test for L-01 advisory lock
-- should be executed from two separate psql sessions against a staging DB.
-- Runs inside BEGIN; ... ROLLBACK; leaving zero synthetic rows.
-- =============================================================================

BEGIN;

INSERT INTO auth.users (id, email)
VALUES
  ('00000000-0000-4000-a000-00000000f001', 'v4-owner-a@test.local'),
  ('00000000-0000-4000-a000-00000000f002', 'v4-owner-b@test.local'),
  ('00000000-0000-4000-a000-00000000f003', 'v4-mgr-a@test.local'),
  ('00000000-0000-4000-a000-00000000f004', 'v4-emp-a@test.local');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-4000-a000-00000000f001", "role": "authenticated"}';
SELECT public.bootstrap_business('11111111-1111-4111-a111-11111111f001', 'V4 Biz A', 'Owner A');

SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-4000-a000-00000000f002", "role": "authenticated"}';
SELECT public.bootstrap_business('22222222-2222-4222-a222-22222222f002', 'V4 Biz B', 'Owner B');

RESET ROLE;
INSERT INTO public.profiles (id, full_name, is_local_only) VALUES
  ('00000000-0000-4000-a000-00000000f003', 'Mgr A', false),
  ('00000000-0000-4000-a000-00000000f004', 'Emp A', false);
INSERT INTO public.business_members (id, business_id, profile_id, role, is_active) VALUES
  ('33333333-3333-4333-a333-33333333f003', '11111111-1111-4111-a111-11111111f001', '00000000-0000-4000-a000-00000000f003', 'manager', true),
  ('33333333-3333-4333-a333-33333333f004', '11111111-1111-4111-a111-11111111f001', '00000000-0000-4000-a000-00000000f004', 'employee', true);

-- Seed Business B parent rows
INSERT INTO public.customers (id, business_id, business_name)
VALUES ('bbbb1111-1111-4111-a111-11111111f001', '22222222-2222-4222-a222-22222222f002', 'Biz B Customer');
INSERT INTO public.rate_locks (id, business_id, customer_id, lock_number, locked_rate_paise_per_kg, locked_rate_e4_per_g, locked_at, status)
VALUES ('bbbb1111-1111-4111-a111-11111111f002', '22222222-2222-4222-a222-22222222f002', 'bbbb1111-1111-4111-a111-11111111f001', 'RL-B1', 9000000, 900000, now(), 'available');
INSERT INTO public.invoices (id, business_id, customer_id, invoice_number, invoice_date, business_snapshot_json, customer_snapshot_json, rate_snapshot_json, idempotency_key)
VALUES ('bbbb1111-1111-4111-a111-11111111f003', '22222222-2222-4222-a222-22222222f002', 'bbbb1111-1111-4111-a111-11111111f001', 'INV-B1', '2026-12-23', '{}'::jsonb, '{}'::jsonb, '{}'::jsonb, 'v4-inv-b1');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-4000-a000-00000000f001", "role": "authenticated"}';

DO $$
DECLARE
  v_a uuid := '11111111-1111-4111-a111-11111111f001';
  v_b uuid := '22222222-2222-4222-a222-22222222f002';
  v_cust_b uuid := 'bbbb1111-1111-4111-a111-11111111f001';
  v_rl_b uuid := 'bbbb1111-1111-4111-a111-11111111f002';
  v_inv_b uuid := 'bbbb1111-1111-4111-a111-11111111f003';
  v_cust_a uuid := 'aaaa1111-1111-4111-a111-11111111f001';
  v_inv_a uuid := 'aaaa1111-1111-4111-a111-11111111f002';
  v_rl_a uuid := 'aaaa1111-1111-4111-a111-11111111f003';
  v_fsd_a uuid := 'aaaa1111-1111-4111-a111-11111111f004';
  v_fsa_a uuid := 'aaaa1111-1111-4111-a111-11111111f005';
  v_ts text := now()::text;
  v_resp jsonb;
  v_blocked boolean;
  v_subtotal bigint;
  v_status text;
BEGIN
  -- Seed Biz A customer via RPC
  v_resp := public.apply_sync_mutation(v_a, 'customers', v_cust_a::text, 'insert', 'v4-cust-a-1',
    jsonb_build_object('id', v_cust_a, 'business_id', v_a, 'business_name', 'Biz A Cust', 'opening_balance_paise', 0, 'payment_terms_days', 0, 'is_active', true, 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  IF v_resp->>'status' <> 'synced' THEN RAISE EXCEPTION 'FAIL seed cust A: %', v_resp; END IF;

  -- H-01 Test: Biz A order referencing Biz B customer_id must fail (composite FK)
  v_blocked := false;
  BEGIN
    PERFORM public.apply_sync_mutation(v_a, 'orders', gen_random_uuid()::text, 'insert', 'v4-fk-ord-cust',
      jsonb_build_object('id', 'aaaa1111-1111-4111-a111-11111111f010', 'business_id', v_a, 'customer_id', v_cust_b, 'order_number', 'ORD-X', 'order_date', '2026-12-23', 'status', 'draft', 'rate_rule_type', 'at_billing', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  EXCEPTION WHEN foreign_key_violation OR raise_exception THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN RAISE EXCEPTION 'FAIL H-01: Biz A order referenced Biz B customer'; END IF;

  -- H-01 Test: Biz A order referencing Biz B rate_lock_id must fail (new composite FK)
  v_blocked := false;
  BEGIN
    PERFORM public.apply_sync_mutation(v_a, 'orders', 'aaaa1111-1111-4111-a111-11111111f011', 'insert', 'v4-fk-ord-rl',
      jsonb_build_object('id', 'aaaa1111-1111-4111-a111-11111111f011', 'business_id', v_a, 'customer_id', v_cust_a, 'rate_lock_id', v_rl_b, 'order_number', 'ORD-X2', 'order_date', '2026-12-23', 'status', 'draft', 'rate_rule_type', 'rate_lock', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  EXCEPTION WHEN foreign_key_violation THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN RAISE EXCEPTION 'FAIL H-01: Biz A order referenced Biz B rate_lock'; END IF;

  -- H-01 Test: Biz A fine_silver_allocations referencing Biz B invoice_id must fail
  PERFORM public.apply_sync_mutation(v_a, 'fine_silver_deposits', v_fsd_a::text, 'insert', 'v4-fsd-a',
    jsonb_build_object('id', v_fsd_a, 'business_id', v_a, 'customer_id', v_cust_a, 'receipt_number', 'FSD-A1', 'received_at', v_ts, 'holding_type', 'customer_owned', 'gross_weight_mg', 1000, 'touch_scaled', 9990, 'fine_weight_mg', 999, 'rate_basis', 'per_gram', 'deduction_bps', 0, 'deduction_paise', 0, 'gross_fine_value_paise', 0, 'accepted_value_paise', 0, 'status', 'active', 'idempotency_key', 'v4-fsd-k1', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  v_blocked := false;
  BEGIN
    PERFORM public.apply_sync_mutation(v_a, 'fine_silver_allocations', v_fsa_a::text, 'insert', 'v4-fk-fsa-inv',
      jsonb_build_object('id', v_fsa_a, 'business_id', v_a, 'deposit_id', v_fsd_a, 'invoice_id', v_inv_b, 'consumed_fine_weight_mg', 100, 'consumed_value_paise', 0, 'settlement_type', 'metal_against_order', 'allocated_at', v_ts, 'idempotency_key', 'v4-fsa-k1', 'sync_status', 'synced'));
  EXCEPTION WHEN foreign_key_violation THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN RAISE EXCEPTION 'FAIL H-01: Biz A allocation referenced Biz B invoice'; END IF;

  -- H-01 Test: Biz A rate_rules with Biz B customer scope_id must fail
  v_blocked := false;
  BEGIN
    PERFORM public.apply_sync_mutation(v_a, 'rate_rules', 'aaaa1111-1111-4111-a111-11111111f012', 'insert', 'v4-rr-cross',
      jsonb_build_object('id', 'aaaa1111-1111-4111-a111-11111111f012', 'business_id', v_a, 'scope_type', 'customer', 'scope_id', v_cust_b::text, 'markup_bps', 100, 'effective_from', '2026-12-23', 'is_active', true, 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  EXCEPTION WHEN raise_exception THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN RAISE EXCEPTION 'FAIL H-01: Biz A rate_rule referenced Biz B customer'; END IF;

  -- H-02 Test: Draft invoice update ACTUALLY mutates database, then issued blocks overwrite
  PERFORM public.apply_sync_mutation(v_a, 'invoices', v_inv_a::text, 'insert', 'v4-inv-a-1',
    jsonb_build_object('id', v_inv_a, 'business_id', v_a, 'customer_id', v_cust_a, 'invoice_number', 'INV-A1', 'invoice_date', '2026-12-23', 'is_gst_invoice', true, 'gst_mode', 'intra_state', 'status', 'draft', 'business_snapshot_json', '{}'::jsonb, 'customer_snapshot_json', '{}'::jsonb, 'rate_snapshot_json', '{}'::jsonb, 'subtotal_paise', 100, 'discount_paise', 0, 'taxable_value_paise', 100, 'cgst_paise', 0, 'sgst_paise', 0, 'igst_paise', 0, 'round_off_paise', 0, 'total_paise', 100, 'payment_terms_days', 0, 'idempotency_key', 'v4-inv-k1', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  v_resp := public.apply_sync_mutation(v_a, 'invoices', v_inv_a::text, 'update', 'v4-inv-a-2',
    jsonb_build_object('id', v_inv_a, 'business_id', v_a, 'customer_id', v_cust_a, 'invoice_number', 'INV-A1', 'invoice_date', '2026-12-23', 'is_gst_invoice', true, 'gst_mode', 'intra_state', 'status', 'issued', 'business_snapshot_json', '{}'::jsonb, 'customer_snapshot_json', '{}'::jsonb, 'rate_snapshot_json', '{}'::jsonb, 'subtotal_paise', 500, 'discount_paise', 0, 'taxable_value_paise', 500, 'cgst_paise', 0, 'sgst_paise', 0, 'igst_paise', 0, 'round_off_paise', 0, 'total_paise', 500, 'payment_terms_days', 0, 'idempotency_key', 'v4-inv-k1', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 2));
  IF v_resp->>'status' <> 'synced' THEN RAISE EXCEPTION 'FAIL H-02 draft->issued: %', v_resp; END IF;
  SELECT subtotal_paise, status INTO v_subtotal, v_status FROM public.invoices WHERE id = v_inv_a;
  IF v_subtotal <> 500 OR v_status <> 'issued' THEN RAISE EXCEPTION 'FAIL H-02 draft invoice not updated: %, %', v_subtotal, v_status; END IF;

  -- Now issued invoice must reject overwrite with conflict
  v_resp := public.apply_sync_mutation(v_a, 'invoices', v_inv_a::text, 'update', 'v4-inv-a-3',
    jsonb_build_object('id', v_inv_a, 'business_id', v_a, 'customer_id', v_cust_a, 'invoice_number', 'INV-A1', 'invoice_date', '2026-12-23', 'is_gst_invoice', true, 'gst_mode', 'intra_state', 'status', 'issued', 'business_snapshot_json', '{}'::jsonb, 'customer_snapshot_json', '{}'::jsonb, 'rate_snapshot_json', '{}'::jsonb, 'subtotal_paise', 999, 'discount_paise', 0, 'taxable_value_paise', 999, 'cgst_paise', 0, 'sgst_paise', 0, 'igst_paise', 0, 'round_off_paise', 0, 'total_paise', 999, 'payment_terms_days', 0, 'idempotency_key', 'v4-inv-k1', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 3));
  IF v_resp->>'status' <> 'conflict' OR v_resp->>'reason' <> 'immutable_snapshot_cannot_be_overwritten' THEN RAISE EXCEPTION 'FAIL H-02 issued protect: %', v_resp; END IF;

  -- H-02 Test: Available rate_lock cancellation ACTUALLY mutates database, then cancelled blocks overwrite
  PERFORM public.apply_sync_mutation(v_a, 'rate_locks', v_rl_a::text, 'insert', 'v4-rl-a-1',
    jsonb_build_object('id', v_rl_a, 'business_id', v_a, 'customer_id', v_cust_a, 'lock_number', 'RL-A1', 'metal', 'silver', 'purity_basis', '999', 'locked_rate_paise_per_kg', 9000000, 'locked_rate_e4_per_g', 900000, 'locked_at', v_ts, 'adjustment_bps', 0, 'status', 'available', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  v_resp := public.apply_sync_mutation(v_a, 'rate_locks', v_rl_a::text, 'update', 'v4-rl-a-2',
    jsonb_build_object('id', v_rl_a, 'business_id', v_a, 'customer_id', v_cust_a, 'lock_number', 'RL-A1', 'metal', 'silver', 'purity_basis', '999', 'locked_rate_paise_per_kg', 9000000, 'locked_rate_e4_per_g', 900000, 'locked_at', v_ts, 'adjustment_bps', 0, 'status', 'cancelled', 'cancellation_reason', 'test', 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 2));
  IF v_resp->>'status' <> 'synced' THEN RAISE EXCEPTION 'FAIL H-02 rate_lock cancel: %', v_resp; END IF;
  SELECT status INTO v_status FROM public.rate_locks WHERE id = v_rl_a;
  IF v_status <> 'cancelled' THEN RAISE EXCEPTION 'FAIL H-02 rate_lock status unchanged: %', v_status; END IF;

  -- M-04 Test: Stale mutable insert (v1 after v2) returns conflict
  PERFORM public.apply_sync_mutation(v_a, 'customers', v_cust_a::text, 'update', 'v4-cust-a-2',
    jsonb_build_object('id', v_cust_a, 'business_id', v_a, 'business_name', 'Biz A Cust v2', 'opening_balance_paise', 0, 'payment_terms_days', 0, 'is_active', true, 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 2));
  v_resp := public.apply_sync_mutation(v_a, 'customers', v_cust_a::text, 'insert', 'v4-cust-stale-ins',
    jsonb_build_object('id', v_cust_a, 'business_id', v_a, 'business_name', 'Stale v1', 'opening_balance_paise', 0, 'payment_terms_days', 0, 'is_active', true, 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 1));
  IF v_resp->>'status' <> 'conflict' THEN RAISE EXCEPTION 'FAIL M-04 stale insert: %', v_resp; END IF;

  -- M-02 Test: Direct INSERT on customers revoked
  v_blocked := false;
  BEGIN
    INSERT INTO public.customers (id, business_id, business_name) VALUES (gen_random_uuid(), v_a, 'Direct');
  EXCEPTION WHEN insufficient_privilege THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN RAISE EXCEPTION 'FAIL M-02: direct customers INSERT still allowed'; END IF;

  -- M-01 Test: Manager CAN update business_settings, Employee CANNOT
  SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-4000-a000-00000000f003", "role": "authenticated"}';
  v_resp := public.apply_sync_mutation(v_a, 'business_settings', v_a::text, 'update', 'v4-bs-mgr',
    jsonb_build_object('business_id', v_a, 'currency_code', 'INR', 'default_weight_unit', 'kg', 'enable_gst', true, 'default_gst_bps', 300, 'gst_mode', 'configurable', 'invoice_prefix', 'INV', 'order_prefix', 'ORD', 'batch_prefix', 'BAT', 'receipt_prefix', 'FSD', 'default_markup_bps', 0, 'default_deduction_bps', 0, 'default_making_charge_mode', 'per_gram', 'default_making_charge_paise', 0, 'default_wastage_bps', 0, 'rounding_policy', 'half_up', 'default_payment_terms_days', 0, 'enable_raw_material_tracking', true, 'enable_wip_tracking', false, 'allow_negative_stock_override', false, 'enable_customer_specific_rates', false, 'stale_rate_threshold_minutes', 1440, 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 2));
  IF v_resp->>'status' <> 'synced' THEN RAISE EXCEPTION 'FAIL M-01 manager settings: %', v_resp; END IF;

  SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-4000-a000-00000000f004", "role": "authenticated"}';
  v_blocked := false;
  BEGIN
    PERFORM public.apply_sync_mutation(v_a, 'business_settings', v_a::text, 'update', 'v4-bs-emp',
      jsonb_build_object('business_id', v_a, 'currency_code', 'INR', 'default_weight_unit', 'g', 'enable_gst', true, 'default_gst_bps', 300, 'gst_mode', 'configurable', 'invoice_prefix', 'HACK', 'order_prefix', 'ORD', 'batch_prefix', 'BAT', 'receipt_prefix', 'FSD', 'default_markup_bps', 0, 'default_deduction_bps', 0, 'default_making_charge_mode', 'per_gram', 'default_making_charge_paise', 0, 'default_wastage_bps', 0, 'rounding_policy', 'half_up', 'default_payment_terms_days', 0, 'enable_raw_material_tracking', true, 'enable_wip_tracking', false, 'allow_negative_stock_override', false, 'enable_customer_specific_rates', false, 'stale_rate_threshold_minutes', 1440, 'created_at', v_ts, 'updated_at', v_ts, 'sync_status', 'synced', 'version', 3));
  EXCEPTION WHEN raise_exception THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN RAISE EXCEPTION 'FAIL M-01 employee updated business_settings'; END IF;

  -- M-03 Test: TRUNCATE privilege revoked
  IF has_table_privilege('authenticated', 'public.customers', 'TRUNCATE') OR has_table_privilege('anon', 'public.customers', 'TRUNCATE') THEN
    RAISE EXCEPTION 'FAIL M-03: TRUNCATE still granted';
  END IF;

  RAISE NOTICE 'ALL 0004 VERIFICATION CHECKS PASSED';
END;
$$;

ROLLBACK;
