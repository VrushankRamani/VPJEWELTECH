-- ============================================================================
-- VP Silver Wholesale Management System — Phase 7 Row Level Security & RPCs
-- File: supabase/migrations/202612220002_phase7_rls_and_rpcs.sql
--
-- Security invariants:
--   1. RLS enabled on EVERY table (zero public access).
--   2. Safe SECURITY DEFINER helpers with locked `search_path = public` prevent
--      recursive RLS policy deadlocks.
--   3. Clients can NEVER substitute another `business_id` or promote themselves
--      to `owner`.
--   4. `viewer` role is strictly read-only on the server.
--   5. `employee` (Staff) cannot edit `business_settings` or `business_members`.
--   6. Immutable/append-only records reject silent overwrites via conflict status.
-- ============================================================================

-- Helper 1: returns true if the authenticated user is an active member of p_business_id
CREATE OR REPLACE FUNCTION public.is_business_member(p_business_id UUID)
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
    WHERE bm.business_id = p_business_id
      AND p.auth_user_id = auth.uid()
      AND bm.is_active = true
      AND bm.is_deleted = false
  );
$$;

-- Helper 2: returns true if authenticated user holds one of p_roles in p_business_id
CREATE OR REPLACE FUNCTION public.has_business_role(p_business_id UUID, p_roles TEXT[])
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
    WHERE bm.business_id = p_business_id
      AND p.auth_user_id = auth.uid()
      AND bm.role = ANY (p_roles)
      AND bm.is_active = true
      AND bm.is_deleted = false
  );
$$;

REVOKE ALL ON FUNCTION public.is_business_member(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.has_business_role(UUID, TEXT[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_business_member(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.has_business_role(UUID, TEXT[]) TO authenticated;

-- ----------------------------------------------------------------------------
-- Enable RLS on ALL tables
-- ----------------------------------------------------------------------------
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.businesses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.business_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.business_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.registered_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.synced_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.processed_sync_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- profiles
CREATE POLICY profiles_select_self_or_teammate ON public.profiles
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

-- businesses
CREATE POLICY businesses_select_member ON public.businesses
  FOR SELECT USING (public.is_business_member(id));
CREATE POLICY businesses_insert_authenticated ON public.businesses
  FOR INSERT WITH CHECK (auth.uid() IS NOT NULL);
CREATE POLICY businesses_update_owner ON public.businesses
  FOR UPDATE USING (public.has_business_role(id, ARRAY['owner']))
  WITH CHECK (public.has_business_role(id, ARRAY['owner']));

-- business_members (prevents self-promotion to owner!)
CREATE POLICY business_members_select_member ON public.business_members
  FOR SELECT USING (public.is_business_member(business_id));
CREATE POLICY business_members_insert_owner ON public.business_members
  FOR INSERT WITH CHECK (public.has_business_role(business_id, ARRAY['owner']));
CREATE POLICY business_members_update_owner ON public.business_members
  FOR UPDATE USING (public.has_business_role(business_id, ARRAY['owner']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner']));

-- business_settings (owner writes; all active members read)
CREATE POLICY settings_select_member ON public.business_settings
  FOR SELECT USING (public.is_business_member(business_id));
CREATE POLICY settings_insert_owner ON public.business_settings
  FOR INSERT WITH CHECK (public.has_business_role(business_id, ARRAY['owner']));
CREATE POLICY settings_update_owner ON public.business_settings
  FOR UPDATE USING (public.has_business_role(business_id, ARRAY['owner']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner']));

-- registered_devices
CREATE POLICY devices_select_member ON public.registered_devices
  FOR SELECT USING (public.is_business_member(business_id));
CREATE POLICY devices_write_owner_mgr ON public.registered_devices
  FOR ALL USING (public.has_business_role(business_id, ARRAY['owner', 'manager']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner', 'manager']));

-- customers (viewer = read-only; employee/manager/owner can write)
CREATE POLICY customers_select_member ON public.customers
  FOR SELECT USING (public.is_business_member(business_id));
CREATE POLICY customers_insert_writer ON public.customers
  FOR INSERT WITH CHECK (public.has_business_role(business_id, ARRAY['owner', 'manager', 'employee']));
CREATE POLICY customers_update_writer ON public.customers
  FOR UPDATE USING (public.has_business_role(business_id, ARRAY['owner', 'manager', 'employee']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner', 'manager', 'employee']));

-- product_categories & products
CREATE POLICY categories_select_member ON public.product_categories
  FOR SELECT USING (public.is_business_member(business_id));
CREATE POLICY categories_write_mgr ON public.product_categories
  FOR ALL USING (public.has_business_role(business_id, ARRAY['owner', 'manager']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner', 'manager']));

CREATE POLICY products_select_member ON public.products
  FOR SELECT USING (public.is_business_member(business_id));
CREATE POLICY products_write_mgr ON public.products
  FOR ALL USING (public.has_business_role(business_id, ARRAY['owner', 'manager']))
  WITH CHECK (public.has_business_role(business_id, ARRAY['owner', 'manager']));

-- synced_records (read by members; written via RPC or authorized writers)
CREATE POLICY synced_records_select_member ON public.synced_records
  FOR SELECT USING (public.is_business_member(business_id));

-- processed_sync_operations (read by members; written via RPC only)
CREATE POLICY processed_ops_select_member ON public.processed_sync_operations
  FOR SELECT USING (public.is_business_member(business_id));

-- audit_logs (append-only: SELECT + INSERT only; NEVER UPDATE or DELETE)
CREATE POLICY audit_logs_select_member ON public.audit_logs
  FOR SELECT USING (public.is_business_member(business_id));
CREATE POLICY audit_logs_insert_writer ON public.audit_logs
  FOR INSERT WITH CHECK (public.has_business_role(business_id, ARRAY['owner', 'manager', 'employee']));

-- ----------------------------------------------------------------------------
-- Secure Idempotent Upload RPC (`apply_sync_operation`)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.apply_sync_operation(
  p_idempotency_key UUID,
  p_business_id UUID,
  p_entity_type TEXT,
  p_entity_id UUID,
  p_operation TEXT,
  p_payload JSONB,
  p_base_row_version INTEGER DEFAULT 1
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing public.synced_records%ROWTYPE;
  v_is_immutable BOOLEAN;
  v_existing_op TEXT;
  v_now TIMESTAMPTZ := clock_timestamp();
BEGIN
  -- 1. Enforce server-side authorization (never trust client business_id or role!).
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: authentication required' USING ERRCODE = '42501';
  END IF;

  IF p_entity_type IN ('business_settings', 'business_members') THEN
    IF NOT public.has_business_role(p_business_id, ARRAY['owner']) THEN
      RAISE EXCEPTION 'Forbidden: owner role required for %', p_entity_type USING ERRCODE = '42501';
    END IF;
  ELSE
    IF NOT public.has_business_role(p_business_id, ARRAY['owner', 'manager', 'employee']) THEN
      RAISE EXCEPTION 'Forbidden: write access denied for business' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- 2. Server-side idempotency check (duplicate uploads return ACK without re-writing).
  SELECT result_status INTO v_existing_op
  FROM public.processed_sync_operations
  WHERE idempotency_key = p_idempotency_key;

  IF v_existing_op IS NOT NULL THEN
    RETURN jsonb_build_object(
      'status', 'duplicate_ack',
      'server_updated_at', v_now
    );
  END IF;

  v_is_immutable := p_entity_type = ANY (ARRAY[
    'ledger_entries', 'stock_movements', 'fine_silver_movements',
    'payment_allocations', 'audit_logs', 'order_status_history',
    'credit_notes', 'silver_rates', 'rate_locks'
  ]);

  SELECT * INTO v_existing
  FROM public.synced_records
  WHERE business_id = p_business_id
    AND entity_type = p_entity_type
    AND entity_id = p_entity_id
  FOR UPDATE;

  -- 3. Immutable / append-only protection: NEVER silently overwrite!
  IF FOUND AND (v_is_immutable OR v_existing.is_immutable) THEN
    IF v_existing.payload_json IS DISTINCT FROM p_payload THEN
      RETURN jsonb_build_object(
        'status', 'conflict',
        'conflict_reason', 'Immutable financial or ledger record cannot be overwritten.',
        'remote_payload', v_existing.payload_json,
        'server_updated_at', v_existing.server_updated_at
      );
    END IF;
  END IF;

  -- 4. Optimistic version check on mutable records.
  IF FOUND AND NOT v_is_immutable THEN
    IF p_operation = 'update' AND v_existing.row_version > COALESCE(p_base_row_version, 1) THEN
      RETURN jsonb_build_object(
        'status', 'conflict',
        'conflict_reason', format('Remote version (%s) is newer than local base version (%s).', v_existing.row_version, p_base_row_version),
        'remote_payload', v_existing.payload_json,
        'server_updated_at', v_existing.server_updated_at
      );
    END IF;
  END IF;

  -- 5. Apply record safely.
  INSERT INTO public.synced_records (
    business_id, entity_type, entity_id, payload_json,
    row_version, is_immutable, updated_by_auth_uid, server_updated_at
  )
  VALUES (
    p_business_id, p_entity_type, p_entity_id, p_payload,
    COALESCE((p_payload->>'row_version')::INTEGER, 1),
    v_is_immutable, auth.uid(), v_now
  )
  ON CONFLICT (business_id, entity_type, entity_id)
  DO UPDATE SET
    payload_json = EXCLUDED.payload_json,
    row_version = GREATEST(public.synced_records.row_version + 1, EXCLUDED.row_version),
    updated_by_auth_uid = auth.uid(),
    server_updated_at = v_now;

  INSERT INTO public.processed_sync_operations (
    idempotency_key, business_id, entity_type, entity_id,
    operation, processed_by_auth_uid, result_status
  )
  VALUES (
    p_idempotency_key, p_business_id, p_entity_type, p_entity_id,
    p_operation, auth.uid(), 'synced'
  );

  RETURN jsonb_build_object(
    'status', 'synced',
    'server_updated_at', v_now
  );
END;
$$;

REVOKE ALL ON FUNCTION public.apply_sync_operation(UUID, UUID, TEXT, UUID, TEXT, JSONB, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.apply_sync_operation(UUID, UUID, TEXT, UUID, TEXT, JSONB, INTEGER) TO authenticated;

-- ----------------------------------------------------------------------------
-- Incremental Cloud-to-Local Download RPC (`pull_sync_changes`)
-- Uses composite cursor (server_updated_at, entity_id) so ties never skip rows.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pull_sync_changes(
  p_business_id UUID,
  p_entity_type TEXT,
  p_after_ts TIMESTAMPTZ DEFAULT '1970-01-01T00:00:00Z'::TIMESTAMPTZ,
  p_after_id UUID DEFAULT '00000000-0000-0000-0000-000000000000'::UUID,
  p_limit INTEGER DEFAULT 100
)
RETURNS TABLE (
  entity_id UUID,
  payload_json JSONB,
  row_version INTEGER,
  server_updated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_business_member(p_business_id) THEN
    RAISE EXCEPTION 'Forbidden: not a member of requested business' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT sr.entity_id, sr.payload_json, sr.row_version, sr.server_updated_at
  FROM public.synced_records sr
  WHERE sr.business_id = p_business_id
    AND sr.entity_type = p_entity_type
    AND (
      sr.server_updated_at > p_after_ts
      OR (sr.server_updated_at = p_after_ts AND sr.entity_id > p_after_id)
    )
  ORDER BY sr.server_updated_at ASC, sr.entity_id ASC
  LIMIT LEAST(GREATEST(p_limit, 1), 500);
END;
$$;

REVOKE ALL ON FUNCTION public.pull_sync_changes(UUID, TEXT, TIMESTAMPTZ, UUID, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.pull_sync_changes(UUID, TEXT, TIMESTAMPTZ, UUID, INTEGER) TO authenticated;
