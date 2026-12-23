-- =============================================================================
-- Supabase RLS Isolation Verification Script (`SEC-01` – `SEC-04`)
--
-- STATUS: Ready to execute once a free-tier Supabase project is connected.
-- Has NOT been executed against a live server in this local session.
--
-- Run inside the Supabase SQL Editor after applying `0001_initial_schema.sql`.
-- Runs inside a transaction and finishes with `ROLLBACK` so no test rows remain.
-- =============================================================================

BEGIN;

-- Create two synthetic auth users
INSERT INTO auth.users (id, email)
VALUES
  ('00000000-0000-4000-a000-000000000001', 'owner-a@test.local'),
  ('00000000-0000-4000-a000-000000000002', 'owner-b@test.local')
ON CONFLICT (id) DO NOTHING;

-- Bootstrap Business A as User A
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-4000-a000-000000000001", "role": "authenticated"}';
SELECT public.bootstrap_business(
  '11111111-1111-4111-a111-111111111111',
  'Alpha Silver Works',
  'Owner A'
);
INSERT INTO public.customers (id, business_id, business_name)
VALUES (
  'aaaa1111-1111-4111-a111-111111111111',
  '11111111-1111-4111-a111-111111111111',
  'Alpha Buyer'
);

-- Bootstrap Business B as User B
SET LOCAL request.jwt.claims = '{"sub": "00000000-0000-4000-a000-000000000002", "role": "authenticated"}';
SELECT public.bootstrap_business(
  '22222222-2222-4222-a222-222222222222',
  'Beta Silver Works',
  'Owner B'
);

-- SEC-01: User B MUST see zero customers from Business A
DO $$
DECLARE
  v_cnt integer;
BEGIN
  SELECT count(*) INTO v_cnt
  FROM public.customers
  WHERE business_id = '11111111-1111-4111-a111-111111111111';
  IF v_cnt <> 0 THEN
    RAISE EXCEPTION 'SEC-01 FAILED: User B read % rows from Business A', v_cnt;
  END IF;
END;
$$;

-- SEC-02: User B MUST NOT insert a customer into Business A
DO $$
BEGIN
  INSERT INTO public.customers (id, business_id, business_name)
  VALUES (
    'bbbb2222-2222-4222-a222-222222222222',
    '11111111-1111-4111-a111-111111111111',
    'Injected Buyer'
  );
  RAISE EXCEPTION 'SEC-02 FAILED: User B inserted into Business A';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'SEC-02 PASSED: Cross-tenant insert blocked by RLS';
END;
$$;

-- SEC-03: User B MUST NOT add themselves to Business A's `business_members`
DO $$
BEGIN
  INSERT INTO public.business_members (id, business_id, profile_id, role, is_active)
  VALUES (
    gen_random_uuid(),
    '11111111-1111-4111-a111-111111111111',
    '00000000-0000-4000-a000-000000000002',
    'owner',
    true
  );
  RAISE EXCEPTION 'SEC-03 FAILED: User B joined Business A without owner invite';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'SEC-03 PASSED: Self-join to another business blocked by RLS';
END;
$$;

-- SEC-04: User B MUST NOT delete audit/ledger/invoice rows
DO $$
BEGIN
  DELETE FROM public.customers WHERE business_id = '11111111-1111-4111-a111-111111111111';
  IF FOUND THEN
    RAISE EXCEPTION 'SEC-04 FAILED: DELETE succeeded on customers';
  END IF;
  RAISE NOTICE 'SEC-04 PASSED: Cross-tenant delete affected 0 rows';
END;
$$;

ROLLBACK;
