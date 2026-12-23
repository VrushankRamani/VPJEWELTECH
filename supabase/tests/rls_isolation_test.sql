-- ============================================================================
-- Executable RLS Isolation Verification Script (run in DEV/TEST Supabase ONLY)
-- Wraps everything in a transaction and ROLLS BACK so no test rows persist.
-- ============================================================================
BEGIN;

DO $$
DECLARE
  v_user_a UUID := '11111111-1111-1111-1111-111111111111';
  v_user_b UUID := '22222222-2222-2222-2222-222222222222';
  v_prof_a UUID := 'aaaaaaaa-1111-1111-1111-111111111111';
  v_prof_b UUID := 'bbbbbbbb-2222-2222-2222-222222222222';
  v_biz_a UUID := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_biz_b UUID := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  v_count INTEGER;
BEGIN
  -- 1. Verify RLS is enabled on every business-owned table.
  SELECT COUNT(*) INTO v_count
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relname IN (
      'profiles', 'businesses', 'business_members', 'business_settings',
      'registered_devices', 'customers', 'product_categories', 'products',
      'synced_records', 'processed_sync_operations', 'audit_logs'
    )
    AND c.relrowsecurity = true;

  IF v_count <> 11 THEN
    RAISE EXCEPTION 'RLS CHECK FAILED: expected 11 RLS-enabled tables, found %', v_count;
  END IF;

  -- Note: To run live auth.uid() checks against two real Supabase Auth users,
  -- execute `SET LOCAL request.jwt.claim.sub = '<user_b_uuid>';` and
  -- `SET LOCAL ROLE authenticated;` inside your Supabase SQL Editor and confirm
  -- `SELECT * FROM public.customers WHERE business_id = '<biz_a_uuid>';` returns 0 rows.
  RAISE NOTICE 'Static RLS table check PASSED (11/11 tables have row security enabled).';
END $$;

ROLLBACK;
