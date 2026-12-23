-- =============================================================================
-- Migration: 0003_sync_rpc_tenant_guard.sql
-- Purpose:   Replace public.apply_sync_mutation(...) in place with strict
--            server-side tenant isolation, ownership, payload, PK-hijack, and
--            idempotency-key guards while preserving exact RPC signature,
--            entity allowlist, and response contract.
--
-- Security fixes closed:
--   1. Cross-tenant INSERT/UPDATE via mismatched p_payload.business_id.
--   2. Cross-tenant ON CONFLICT (id) hijack / overwrite of an existing row
--      belonging to another business.
--   3. Reassigning business_id via ON CONFLICT DO UPDATE.
--   4. Cross-tenant businesses modification (now owner-only and id = p_business_id).
--   5. Cross-tenant idempotency_key collision / response disclosure.
--   6. Unvalidated p_operation, p_payload JSON type, entity_id UUID, and
--      p_entity_type prior to dynamic SQL execution.
--
-- Note: Does NOT rename or retain any unguarded legacy RPC function.
-- =============================================================================

BEGIN;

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
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_entity_uuid uuid;
  v_payload_id_uuid uuid;
  v_payload_biz_uuid uuid;
  v_existing_idem_biz uuid;
  v_existing_resp jsonb;
  v_existing_owner_biz uuid;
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
  v_is_mutable boolean;
  v_is_append_only boolean;
  v_is_immutable boolean;
BEGIN
  -- 1. Authentication & active membership checks
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_business_id IS NULL THEN
    RAISE EXCEPTION 'Business ID is required';
  END IF;
  IF NOT public.is_business_member(p_business_id) THEN
    RAISE EXCEPTION 'Not authorized for business %', p_business_id;
  END IF;

  -- 2. Validate operation, idempotency key, and JSON payload shape
  IF p_operation IS NULL OR p_operation NOT IN ('insert', 'update') THEN
    RAISE EXCEPTION 'Unsupported sync operation: %', COALESCE(p_operation, '<null>');
  END IF;
  IF p_idempotency_key IS NULL OR trim(p_idempotency_key) = '' THEN
    RAISE EXCEPTION 'Idempotency key is required';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
    RAISE EXCEPTION 'Payload must be a JSON object';
  END IF;

  -- 3. Strict entity-type allowlist BEFORE any dynamic SQL
  v_is_mutable := (p_entity_type = ANY(v_mutable_tables));
  v_is_append_only := (p_entity_type = ANY(v_append_only_tables));
  v_is_immutable := (p_entity_type = ANY(v_immutable_snapshot_tables));
  IF p_entity_type IS NULL OR NOT (v_is_mutable OR v_is_append_only OR v_is_immutable) THEN
    RAISE EXCEPTION 'Unsupported sync entity type: %', COALESCE(p_entity_type, '<null>');
  END IF;

  -- 4. Validate p_entity_id as a UUID
  BEGIN
    v_entity_uuid := p_entity_id::uuid;
  EXCEPTION WHEN invalid_text_representation THEN
    RAISE EXCEPTION 'Invalid UUID for entity_id: %', COALESCE(p_entity_id, '<null>');
  END;

  -- 5. Enforce tenant & entity ID invariants per table category
  IF p_entity_type = 'businesses' THEN
    -- Only owners may mutate their own business row.
    IF NOT public.is_business_owner(p_business_id) THEN
      RAISE EXCEPTION 'Owner role required to modify business %', p_business_id;
    END IF;
    IF v_entity_uuid <> p_business_id THEN
      RAISE EXCEPTION 'Cross-business mutation denied: entity_id does not match authorized business';
    END IF;
    IF NOT (p_payload ? 'id') OR p_payload->>'id' IS NULL THEN
      RAISE EXCEPTION 'Payload id is required for businesses';
    END IF;
    BEGIN
      v_payload_id_uuid := (p_payload->>'id')::uuid;
    EXCEPTION WHEN invalid_text_representation THEN
      RAISE EXCEPTION 'Invalid UUID for payload id';
    END;
    IF v_payload_id_uuid <> v_entity_uuid THEN
      RAISE EXCEPTION 'Payload id does not match entity_id';
    END IF;
  ELSIF p_entity_type = 'business_settings' THEN
    v_pk_col := 'business_id';
    IF v_entity_uuid <> p_business_id THEN
      RAISE EXCEPTION 'Cross-business mutation denied: entity_id does not match authorized business';
    END IF;
    IF NOT (p_payload ? 'business_id') OR p_payload->>'business_id' IS NULL THEN
      RAISE EXCEPTION 'Payload business_id is required for business_settings';
    END IF;
    BEGIN
      v_payload_biz_uuid := (p_payload->>'business_id')::uuid;
    EXCEPTION WHEN invalid_text_representation THEN
      RAISE EXCEPTION 'Invalid UUID for payload business_id';
    END;
    IF v_payload_biz_uuid <> p_business_id THEN
      RAISE EXCEPTION 'Payload business_id does not match authorized business';
    END IF;
  ELSE
    IF NOT (p_payload ? 'business_id') OR p_payload->>'business_id' IS NULL THEN
      RAISE EXCEPTION 'Payload business_id is required for %', p_entity_type;
    END IF;
    IF NOT (p_payload ? 'id') OR p_payload->>'id' IS NULL THEN
      RAISE EXCEPTION 'Payload id is required for %', p_entity_type;
    END IF;
    BEGIN
      v_payload_biz_uuid := (p_payload->>'business_id')::uuid;
      v_payload_id_uuid := (p_payload->>'id')::uuid;
    EXCEPTION WHEN invalid_text_representation THEN
      RAISE EXCEPTION 'Invalid UUID in payload id or business_id';
    END;
    IF v_payload_biz_uuid <> p_business_id THEN
      RAISE EXCEPTION 'Payload business_id does not match authorized business';
    END IF;
    IF v_payload_id_uuid <> v_entity_uuid THEN
      RAISE EXCEPTION 'Payload id does not match entity_id';
    END IF;
  END IF;

  -- 6. Tenant-scoped idempotency check (`OFF-06`)
  SELECT pik.business_id, pik.response_json
  INTO v_existing_idem_biz, v_existing_resp
  FROM public.processed_idempotency_keys pik
  WHERE pik.idempotency_key = p_idempotency_key;

  IF FOUND THEN
    IF v_existing_idem_biz <> p_business_id THEN
      RAISE EXCEPTION 'Idempotency key conflict across tenants';
    END IF;
    RETURN jsonb_build_object(
      'status', 'duplicate_ignored',
      'idempotency_key', p_idempotency_key,
      'previous', v_existing_resp
    );
  END IF;

  -- 7. Reject cross-tenant primary-key hijack before any write or conflict payload
  IF p_entity_type NOT IN ('businesses', 'business_settings') THEN
    EXECUTE format(
      'SELECT t.business_id FROM public.%I t WHERE t.%I = $1',
      p_entity_type, v_pk_col
    ) INTO v_existing_owner_biz USING v_entity_uuid;

    IF v_existing_owner_biz IS NOT NULL AND v_existing_owner_biz <> p_business_id THEN
      RAISE EXCEPTION 'Entity % in % belongs to another business', p_entity_id, p_entity_type;
    END IF;
  END IF;

  -- 8. Execute validated mutation preserving existing sync semantics
  IF v_is_append_only THEN
    EXECUTE format(
      'SELECT to_jsonb(t) FROM public.%I t WHERE t.%I = $1 AND t.business_id = $2',
      p_entity_type, v_pk_col
    ) INTO v_server_row USING v_entity_uuid, p_business_id;

    IF v_server_row IS NOT NULL THEN
      v_response := jsonb_build_object('status', 'synced', 'note', 'already_exists_append_only');
    ELSE
      EXECUTE format(
        'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO NOTHING',
        p_entity_type, p_entity_type, v_pk_col
      ) USING p_payload;
      v_response := jsonb_build_object('status', 'synced', 'entity_type', p_entity_type, 'entity_id', p_entity_id);
    END IF;

  ELSIF v_is_immutable THEN
    EXECUTE format(
      'SELECT to_jsonb(t) FROM public.%I t WHERE t.%I = $1 AND t.business_id = $2',
      p_entity_type, v_pk_col
    ) INTO v_server_row USING v_entity_uuid, p_business_id;

    IF v_server_row IS NOT NULL
       AND (v_server_row->>'status') IN ('issued', 'confirmed', 'active', 'fully_used')
       AND p_operation = 'update' THEN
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

  ELSE
    -- Mutable tables (15)
    IF p_entity_type = 'businesses' THEN
      SELECT to_jsonb(b) INTO v_server_row
      FROM public.businesses b
      WHERE b.id = p_business_id;
    ELSE
      EXECUTE format(
        'SELECT to_jsonb(t) FROM public.%I t WHERE t.%I = $1 AND t.business_id = $2',
        p_entity_type, v_pk_col
      ) INTO v_server_row USING v_entity_uuid, p_business_id;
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
      -- Never allow primary key, business_id, or server_updated_at to be reassigned.
      SELECT string_agg(format('%I = EXCLUDED.%I', c.column_name, c.column_name), ', ')
      INTO v_update_set
      FROM information_schema.columns c
      WHERE c.table_schema = 'public'
        AND c.table_name = p_entity_type
        AND c.column_name <> v_pk_col
        AND c.column_name <> 'business_id'
        AND c.column_name <> 'server_updated_at'
        AND p_payload ? c.column_name;

      IF v_update_set IS NULL THEN
        EXECUTE format(
          'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO NOTHING',
          p_entity_type, p_entity_type, v_pk_col
        ) USING p_payload;
      ELSE
        EXECUTE format(
          'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO UPDATE SET %s',
          p_entity_type, p_entity_type, v_pk_col, v_update_set
        ) USING p_payload;
      END IF;

      v_response := jsonb_build_object('status', 'synced', 'entity_type', p_entity_type, 'entity_id', p_entity_id);
    END IF;
  END IF;

  -- 9. Persist idempotency outcome scoped to the authorized business
  INSERT INTO public.processed_idempotency_keys (
    idempotency_key, business_id, entity_type, entity_id, operation, actor_profile_id, response_json
  ) VALUES (
    p_idempotency_key, p_business_id, p_entity_type, p_entity_id, p_operation, v_uid, v_response
  );

  RETURN v_response;
END;
$$;

-- Enforce strict client EXECUTE privileges
REVOKE EXECUTE ON FUNCTION public.apply_sync_mutation(uuid, text, text, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_sync_mutation(uuid, text, text, text, text, jsonb) TO authenticated;

COMMIT;
