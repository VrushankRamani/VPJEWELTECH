-- =============================================================================
-- Migration: 0004_sync_integrity_hardening.sql
-- STATUS:    PREPARED FOR REVIEW — DO NOT APPLY UNTIL REVIEWED AND BACKED UP.
--            Does NOT modify or replace 0001_initial_schema.sql or
--            0003_sync_rpc_tenant_guard.sql.
--
-- Fixes implemented:
--   * H-01: Pre-flight orphan/cross-tenant check + UNIQUE (business_id, id) on
--           all 15 parent tables + 45 single-column FKs upgraded to composite
--           (business_id, <col>) FKs + 3 typed unconstrained UUID columns
--           upgraded to composite FKs + RPC validation for rate_rules.scope_id.
--   * H-02: Non-final immutable snapshot updates (draft invoices, available /
--           partially_used rate locks, partially_used fine_silver_deposits) now
--           apply a real version-checked UPDATE instead of silently returning
--           {"status": "synced"}. Final statuses and status-less immutable
--           tables explicitly return conflict.
--   * M-01: business_settings mutations via apply_sync_mutation require
--           owner or manager role (matching BusinessRole.canManageSettings and
--           RLS policy bs_update_mgr).
--   * M-02: Revoke unused direct INSERT grant on public.customers from
--           authenticated.
--   * M-03: Revoke unnecessary REFERENCES, TRIGGER, TRUNCATE privileges on all
--           public tables from anon and authenticated.
--   * M-04: Prevent stale mutable 'insert' payloads (server_ver > local_ver)
--           from silently overwriting newer server rows.
--   * L-01: Add transaction-scoped advisory lock on p_idempotency_key for
--           concurrency-safe duplicate detection without leaking tenant data.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Pre-flight check: abort cleanly if any cross-business or orphaned
--    references exist. Never deletes or reassigns existing data.
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_cnt bigint;
  v_rec record;
BEGIN
  FOR v_rec IN
    SELECT * FROM (VALUES
      ('credit_notes', 'customer_id', 'customers'),
      ('credit_notes', 'invoice_id', 'invoices'),
      ('credit_notes', 'return_id', 'returns'),
      ('fine_silver_allocations', 'deposit_id', 'fine_silver_deposits'),
      ('fine_silver_allocations', 'order_id', 'orders'),
      ('fine_silver_allocations', 'invoice_id', 'invoices'),
      ('fine_silver_allocations', 'linked_payment_id', 'payments'),
      ('fine_silver_deposits', 'customer_id', 'customers'),
      ('fine_silver_deposits', 'rate_lock_id', 'rate_locks'),
      ('fine_silver_movements', 'customer_id', 'customers'),
      ('fine_silver_movements', 'deposit_id', 'fine_silver_deposits'),
      ('fine_silver_movements', 'reversal_of_id', 'fine_silver_movements'),
      ('invoice_items', 'invoice_id', 'invoices'),
      ('invoice_items', 'order_item_id', 'order_items'),
      ('invoice_items', 'product_id', 'products'),
      ('invoices', 'customer_id', 'customers'),
      ('invoices', 'order_id', 'orders'),
      ('ledger_entries', 'customer_id', 'customers'),
      ('ledger_entries', 'reversal_of_id', 'ledger_entries'),
      ('order_items', 'order_id', 'orders'),
      ('order_items', 'product_id', 'products'),
      ('orders', 'customer_id', 'customers'),
      ('orders', 'rate_lock_id', 'rate_locks'),
      ('packing_records', 'order_id', 'orders'),
      ('packing_records', 'order_item_id', 'order_items'),
      ('payment_allocations', 'invoice_id', 'invoices'),
      ('payment_allocations', 'payment_id', 'payments'),
      ('payments', 'customer_id', 'customers'),
      ('payments', 'reversal_of_id', 'payments'),
      ('production_batches', 'order_id', 'orders'),
      ('production_inputs', 'batch_id', 'production_batches'),
      ('production_inputs', 'product_id', 'products'),
      ('production_outputs', 'batch_id', 'production_batches'),
      ('production_outputs', 'order_item_id', 'order_items'),
      ('production_outputs', 'product_id', 'products'),
      ('products', 'category_id', 'product_categories'),
      ('rate_locks', 'customer_id', 'customers'),
      ('return_items', 'invoice_item_id', 'invoice_items'),
      ('return_items', 'product_id', 'products'),
      ('return_items', 'return_id', 'returns'),
      ('returns', 'customer_id', 'customers'),
      ('returns', 'invoice_id', 'invoices'),
      ('returns', 'order_id', 'orders'),
      ('returns', 'replacement_order_id', 'orders'),
      ('stock_movements', 'customer_id', 'customers'),
      ('stock_movements', 'order_id', 'orders'),
      ('stock_movements', 'product_id', 'products'),
      ('stock_movements', 'reversal_of_id', 'stock_movements')
    ) AS checks(child_tbl, child_col, parent_tbl)
  LOOP
    EXECUTE format(
      'SELECT count(*) FROM public.%I c
         LEFT JOIN public.%I p ON p.id = c.%I
       WHERE c.%I IS NOT NULL
         AND (p.id IS NULL OR p.business_id <> c.business_id)',
      v_rec.child_tbl, v_rec.parent_tbl, v_rec.child_col, v_rec.child_col
    ) INTO v_cnt;

    IF v_cnt > 0 THEN
      RAISE EXCEPTION
        'Pre-flight failed: % orphaned/cross-business row(s) in %.% -> %.id. Resolve manually before applying 0004.',
        v_cnt, v_rec.child_tbl, v_rec.child_col, v_rec.parent_tbl;
    END IF;
  END LOOP;
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. H-01: Add composite UNIQUE (business_id, id) constraints on 15 parents
-- -----------------------------------------------------------------------------
ALTER TABLE public.customers             ADD CONSTRAINT uq_customers_biz_id             UNIQUE (business_id, id);
ALTER TABLE public.product_categories    ADD CONSTRAINT uq_product_categories_biz_id    UNIQUE (business_id, id);
ALTER TABLE public.products              ADD CONSTRAINT uq_products_biz_id              UNIQUE (business_id, id);
ALTER TABLE public.orders                ADD CONSTRAINT uq_orders_biz_id                UNIQUE (business_id, id);
ALTER TABLE public.order_items           ADD CONSTRAINT uq_order_items_biz_id           UNIQUE (business_id, id);
ALTER TABLE public.production_batches    ADD CONSTRAINT uq_production_batches_biz_id    UNIQUE (business_id, id);
ALTER TABLE public.invoices              ADD CONSTRAINT uq_invoices_biz_id              UNIQUE (business_id, id);
ALTER TABLE public.invoice_items         ADD CONSTRAINT uq_invoice_items_biz_id         UNIQUE (business_id, id);
ALTER TABLE public.payments              ADD CONSTRAINT uq_payments_biz_id              UNIQUE (business_id, id);
ALTER TABLE public.returns               ADD CONSTRAINT uq_returns_biz_id               UNIQUE (business_id, id);
ALTER TABLE public.rate_locks            ADD CONSTRAINT uq_rate_locks_biz_id            UNIQUE (business_id, id);
ALTER TABLE public.fine_silver_deposits  ADD CONSTRAINT uq_fine_silver_deposits_biz_id  UNIQUE (business_id, id);
ALTER TABLE public.fine_silver_movements ADD CONSTRAINT uq_fine_silver_movements_biz_id UNIQUE (business_id, id);
ALTER TABLE public.ledger_entries        ADD CONSTRAINT uq_ledger_entries_biz_id        UNIQUE (business_id, id);
ALTER TABLE public.stock_movements       ADD CONSTRAINT uq_stock_movements_biz_id       UNIQUE (business_id, id);

-- -----------------------------------------------------------------------------
-- 3. H-01: Replace 45 single-column FKs + add 3 composite FKs (48 total)
--    Postgres default MATCH SIMPLE allows NULL for optional reference columns.
-- -----------------------------------------------------------------------------
ALTER TABLE public.credit_notes
  DROP CONSTRAINT credit_notes_customer_id_fkey,
  DROP CONSTRAINT credit_notes_invoice_id_fkey,
  DROP CONSTRAINT credit_notes_return_id_fkey,
  ADD CONSTRAINT credit_notes_biz_customer_fkey FOREIGN KEY (business_id, customer_id) REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT credit_notes_biz_invoice_fkey  FOREIGN KEY (business_id, invoice_id)  REFERENCES public.invoices(business_id, id),
  ADD CONSTRAINT credit_notes_biz_return_fkey   FOREIGN KEY (business_id, return_id)   REFERENCES public.returns(business_id, id);

ALTER TABLE public.fine_silver_allocations
  DROP CONSTRAINT fine_silver_allocations_deposit_id_fkey,
  DROP CONSTRAINT fine_silver_allocations_order_id_fkey,
  ADD CONSTRAINT fsa_biz_deposit_fkey        FOREIGN KEY (business_id, deposit_id)        REFERENCES public.fine_silver_deposits(business_id, id),
  ADD CONSTRAINT fsa_biz_order_fkey          FOREIGN KEY (business_id, order_id)          REFERENCES public.orders(business_id, id),
  ADD CONSTRAINT fsa_biz_invoice_fkey        FOREIGN KEY (business_id, invoice_id)        REFERENCES public.invoices(business_id, id),
  ADD CONSTRAINT fsa_biz_linked_payment_fkey FOREIGN KEY (business_id, linked_payment_id) REFERENCES public.payments(business_id, id);

ALTER TABLE public.fine_silver_deposits
  DROP CONSTRAINT fine_silver_deposits_customer_id_fkey,
  DROP CONSTRAINT fine_silver_deposits_rate_lock_id_fkey,
  ADD CONSTRAINT fsd_biz_customer_fkey  FOREIGN KEY (business_id, customer_id)  REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT fsd_biz_rate_lock_fkey FOREIGN KEY (business_id, rate_lock_id) REFERENCES public.rate_locks(business_id, id);

ALTER TABLE public.fine_silver_movements
  DROP CONSTRAINT fine_silver_movements_customer_id_fkey,
  DROP CONSTRAINT fine_silver_movements_deposit_id_fkey,
  DROP CONSTRAINT fine_silver_movements_reversal_of_id_fkey,
  ADD CONSTRAINT fsm_biz_customer_fkey    FOREIGN KEY (business_id, customer_id)    REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT fsm_biz_deposit_fkey     FOREIGN KEY (business_id, deposit_id)     REFERENCES public.fine_silver_deposits(business_id, id),
  ADD CONSTRAINT fsm_biz_reversal_of_fkey FOREIGN KEY (business_id, reversal_of_id) REFERENCES public.fine_silver_movements(business_id, id);

ALTER TABLE public.invoice_items
  DROP CONSTRAINT invoice_items_invoice_id_fkey,
  DROP CONSTRAINT invoice_items_order_item_id_fkey,
  DROP CONSTRAINT invoice_items_product_id_fkey,
  ADD CONSTRAINT invoice_items_biz_invoice_fkey    FOREIGN KEY (business_id, invoice_id)    REFERENCES public.invoices(business_id, id),
  ADD CONSTRAINT invoice_items_biz_order_item_fkey FOREIGN KEY (business_id, order_item_id) REFERENCES public.order_items(business_id, id),
  ADD CONSTRAINT invoice_items_biz_product_fkey    FOREIGN KEY (business_id, product_id)    REFERENCES public.products(business_id, id);

ALTER TABLE public.invoices
  DROP CONSTRAINT invoices_customer_id_fkey,
  DROP CONSTRAINT invoices_order_id_fkey,
  ADD CONSTRAINT invoices_biz_customer_fkey FOREIGN KEY (business_id, customer_id) REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT invoices_biz_order_fkey    FOREIGN KEY (business_id, order_id)    REFERENCES public.orders(business_id, id);

ALTER TABLE public.ledger_entries
  DROP CONSTRAINT ledger_entries_customer_id_fkey,
  DROP CONSTRAINT ledger_entries_reversal_of_id_fkey,
  ADD CONSTRAINT ledger_entries_biz_customer_fkey    FOREIGN KEY (business_id, customer_id)    REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT ledger_entries_biz_reversal_of_fkey FOREIGN KEY (business_id, reversal_of_id) REFERENCES public.ledger_entries(business_id, id);

ALTER TABLE public.order_items
  DROP CONSTRAINT order_items_order_id_fkey,
  DROP CONSTRAINT order_items_product_id_fkey,
  ADD CONSTRAINT order_items_biz_order_fkey   FOREIGN KEY (business_id, order_id)   REFERENCES public.orders(business_id, id),
  ADD CONSTRAINT order_items_biz_product_fkey FOREIGN KEY (business_id, product_id) REFERENCES public.products(business_id, id);

ALTER TABLE public.orders
  DROP CONSTRAINT orders_customer_id_fkey,
  ADD CONSTRAINT orders_biz_customer_fkey  FOREIGN KEY (business_id, customer_id)  REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT orders_biz_rate_lock_fkey FOREIGN KEY (business_id, rate_lock_id) REFERENCES public.rate_locks(business_id, id);

ALTER TABLE public.packing_records
  DROP CONSTRAINT packing_records_order_id_fkey,
  DROP CONSTRAINT packing_records_order_item_id_fkey,
  ADD CONSTRAINT packing_records_biz_order_fkey      FOREIGN KEY (business_id, order_id)      REFERENCES public.orders(business_id, id),
  ADD CONSTRAINT packing_records_biz_order_item_fkey FOREIGN KEY (business_id, order_item_id) REFERENCES public.order_items(business_id, id);

ALTER TABLE public.payment_allocations
  DROP CONSTRAINT payment_allocations_invoice_id_fkey,
  DROP CONSTRAINT payment_allocations_payment_id_fkey,
  ADD CONSTRAINT payment_allocations_biz_invoice_fkey FOREIGN KEY (business_id, invoice_id) REFERENCES public.invoices(business_id, id),
  ADD CONSTRAINT payment_allocations_biz_payment_fkey FOREIGN KEY (business_id, payment_id) REFERENCES public.payments(business_id, id);

ALTER TABLE public.payments
  DROP CONSTRAINT payments_customer_id_fkey,
  DROP CONSTRAINT payments_reversal_of_id_fkey,
  ADD CONSTRAINT payments_biz_customer_fkey    FOREIGN KEY (business_id, customer_id)    REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT payments_biz_reversal_of_fkey FOREIGN KEY (business_id, reversal_of_id) REFERENCES public.payments(business_id, id);

ALTER TABLE public.production_batches
  DROP CONSTRAINT production_batches_order_id_fkey,
  ADD CONSTRAINT production_batches_biz_order_fkey FOREIGN KEY (business_id, order_id) REFERENCES public.orders(business_id, id);

ALTER TABLE public.production_inputs
  DROP CONSTRAINT production_inputs_batch_id_fkey,
  DROP CONSTRAINT production_inputs_product_id_fkey,
  ADD CONSTRAINT production_inputs_biz_batch_fkey   FOREIGN KEY (business_id, batch_id)   REFERENCES public.production_batches(business_id, id),
  ADD CONSTRAINT production_inputs_biz_product_fkey FOREIGN KEY (business_id, product_id) REFERENCES public.products(business_id, id);

ALTER TABLE public.production_outputs
  DROP CONSTRAINT production_outputs_batch_id_fkey,
  DROP CONSTRAINT production_outputs_order_item_id_fkey,
  DROP CONSTRAINT production_outputs_product_id_fkey,
  ADD CONSTRAINT production_outputs_biz_batch_fkey      FOREIGN KEY (business_id, batch_id)      REFERENCES public.production_batches(business_id, id),
  ADD CONSTRAINT production_outputs_biz_order_item_fkey FOREIGN KEY (business_id, order_item_id) REFERENCES public.order_items(business_id, id),
  ADD CONSTRAINT production_outputs_biz_product_fkey    FOREIGN KEY (business_id, product_id)    REFERENCES public.products(business_id, id);

ALTER TABLE public.products
  DROP CONSTRAINT products_category_id_fkey,
  ADD CONSTRAINT products_biz_category_fkey FOREIGN KEY (business_id, category_id) REFERENCES public.product_categories(business_id, id);

ALTER TABLE public.rate_locks
  DROP CONSTRAINT rate_locks_customer_id_fkey,
  ADD CONSTRAINT rate_locks_biz_customer_fkey FOREIGN KEY (business_id, customer_id) REFERENCES public.customers(business_id, id);

ALTER TABLE public.return_items
  DROP CONSTRAINT return_items_invoice_item_id_fkey,
  DROP CONSTRAINT return_items_product_id_fkey,
  DROP CONSTRAINT return_items_return_id_fkey,
  ADD CONSTRAINT return_items_biz_invoice_item_fkey FOREIGN KEY (business_id, invoice_item_id) REFERENCES public.invoice_items(business_id, id),
  ADD CONSTRAINT return_items_biz_product_fkey      FOREIGN KEY (business_id, product_id)      REFERENCES public.products(business_id, id),
  ADD CONSTRAINT return_items_biz_return_fkey       FOREIGN KEY (business_id, return_id)       REFERENCES public.returns(business_id, id);

ALTER TABLE public.returns
  DROP CONSTRAINT returns_customer_id_fkey,
  DROP CONSTRAINT returns_invoice_id_fkey,
  DROP CONSTRAINT returns_order_id_fkey,
  DROP CONSTRAINT returns_replacement_order_id_fkey,
  ADD CONSTRAINT returns_biz_customer_fkey          FOREIGN KEY (business_id, customer_id)          REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT returns_biz_invoice_fkey           FOREIGN KEY (business_id, invoice_id)           REFERENCES public.invoices(business_id, id),
  ADD CONSTRAINT returns_biz_order_fkey             FOREIGN KEY (business_id, order_id)             REFERENCES public.orders(business_id, id),
  ADD CONSTRAINT returns_biz_replacement_order_fkey FOREIGN KEY (business_id, replacement_order_id) REFERENCES public.orders(business_id, id);

ALTER TABLE public.stock_movements
  DROP CONSTRAINT stock_movements_customer_id_fkey,
  DROP CONSTRAINT stock_movements_order_id_fkey,
  DROP CONSTRAINT stock_movements_product_id_fkey,
  DROP CONSTRAINT stock_movements_reversal_of_id_fkey,
  ADD CONSTRAINT stock_movements_biz_customer_fkey    FOREIGN KEY (business_id, customer_id)    REFERENCES public.customers(business_id, id),
  ADD CONSTRAINT stock_movements_biz_order_fkey       FOREIGN KEY (business_id, order_id)       REFERENCES public.orders(business_id, id),
  ADD CONSTRAINT stock_movements_biz_product_fkey     FOREIGN KEY (business_id, product_id)     REFERENCES public.products(business_id, id),
  ADD CONSTRAINT stock_movements_biz_reversal_of_fkey FOREIGN KEY (business_id, reversal_of_id) REFERENCES public.stock_movements(business_id, id);

-- -----------------------------------------------------------------------------
-- 4. Replace public.apply_sync_mutation(...) with H-01 (rate_rules), H-02,
--    M-01, M-04, and L-01 hardening. Exact signature & contract preserved.
-- -----------------------------------------------------------------------------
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
  v_server_status text;
  v_server_ver integer;
  v_local_ver integer;
  v_update_set text;
  v_response jsonb;
  v_scope_type text;
  v_scope_id text;
  v_scope_part_a uuid;
  v_scope_part_b uuid;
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

  -- 5. Enforce tenant, role, and entity ID invariants per table category
  IF p_entity_type = 'businesses' THEN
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
    -- M-01: Match BusinessRole.canManageSettings and RLS policy bs_update_mgr
    IF NOT public.has_business_role(p_business_id, ARRAY['owner', 'manager']) THEN
      RAISE EXCEPTION 'Owner or manager role required to modify business settings for %', p_business_id;
    END IF;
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

  -- 5b. H-01: RPC-level tenant check for polymorphic rate_rules.scope_id
  IF p_entity_type = 'rate_rules' THEN
    v_scope_type := p_payload->>'scope_type';
    v_scope_id := NULLIF(trim(COALESCE(p_payload->>'scope_id', '')), '');
    IF v_scope_type = 'category' AND v_scope_id IS NOT NULL THEN
      v_scope_part_a := v_scope_id::uuid;
      IF NOT EXISTS (
        SELECT 1 FROM public.product_categories
        WHERE id = v_scope_part_a AND business_id = p_business_id
      ) THEN
        RAISE EXCEPTION 'rate_rules.scope_id category does not belong to business %', p_business_id;
      END IF;
    ELSIF v_scope_type = 'product' AND v_scope_id IS NOT NULL THEN
      v_scope_part_a := v_scope_id::uuid;
      IF NOT EXISTS (
        SELECT 1 FROM public.products
        WHERE id = v_scope_part_a AND business_id = p_business_id
      ) THEN
        RAISE EXCEPTION 'rate_rules.scope_id product does not belong to business %', p_business_id;
      END IF;
    ELSIF v_scope_type = 'customer' AND v_scope_id IS NOT NULL THEN
      v_scope_part_a := v_scope_id::uuid;
      IF NOT EXISTS (
        SELECT 1 FROM public.customers
        WHERE id = v_scope_part_a AND business_id = p_business_id
      ) THEN
        RAISE EXCEPTION 'rate_rules.scope_id customer does not belong to business %', p_business_id;
      END IF;
    ELSIF v_scope_type = 'customer_product' AND v_scope_id IS NOT NULL THEN
      v_scope_part_a := split_part(v_scope_id, ':', 1)::uuid;
      v_scope_part_b := split_part(v_scope_id, ':', 2)::uuid;
      IF NOT EXISTS (
        SELECT 1 FROM public.customers
        WHERE id = v_scope_part_a AND business_id = p_business_id
      ) OR NOT EXISTS (
        SELECT 1 FROM public.products
        WHERE id = v_scope_part_b AND business_id = p_business_id
      ) THEN
        RAISE EXCEPTION 'rate_rules.scope_id customer_product does not belong to business %', p_business_id;
      END IF;
    END IF;
  END IF;

  -- 6. L-01: Concurrency-safe tenant-scoped idempotency check
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_idempotency_key, 0));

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

  -- 8. Execute validated mutation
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
    -- H-02: Never return 'synced' for an update that did not mutate the row.
    EXECUTE format(
      'SELECT to_jsonb(t) FROM public.%I t WHERE t.%I = $1 AND t.business_id = $2',
      p_entity_type, v_pk_col
    ) INTO v_server_row USING v_entity_uuid, p_business_id;

    IF v_server_row IS NULL THEN
      EXECUTE format(
        'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO NOTHING',
        p_entity_type, p_entity_type, v_pk_col
      ) USING p_payload;
      v_response := jsonb_build_object('status', 'synced', 'entity_type', p_entity_type, 'entity_id', p_entity_id);

    ELSIF p_operation = 'insert' THEN
      v_response := jsonb_build_object('status', 'synced', 'note', 'already_exists_immutable');

    ELSE
      -- p_operation = 'update' on an existing immutable-snapshot row
      v_server_status := v_server_row->>'status';
      IF p_entity_type IN ('invoice_items', 'fine_silver_allocations')
         OR v_server_status IN ('issued', 'confirmed', 'active', 'fully_used', 'cancelled') THEN
        v_response := jsonb_build_object(
          'status', 'conflict',
          'reason', 'immutable_snapshot_cannot_be_overwritten',
          'server_payload', v_server_row
        );
      ELSE
        -- Non-final status (e.g., draft invoice, available/partially_used rate_lock,
        -- partially_used fine_silver_deposit): apply version-checked UPDATE.
        v_local_ver := COALESCE((p_payload->>'version')::integer, 1);
        v_server_ver := COALESCE((v_server_row->>'version')::integer, 0);

        IF v_server_ver >= v_local_ver THEN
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
            AND c.column_name <> 'business_id'
            AND c.column_name <> 'server_updated_at'
            AND p_payload ? c.column_name;

          IF v_update_set IS NULL THEN
            v_response := jsonb_build_object(
              'status', 'conflict',
              'reason', 'no_updatable_fields_supplied',
              'server_payload', v_server_row
            );
          ELSE
            EXECUTE format(
              'INSERT INTO public.%I SELECT * FROM jsonb_populate_record(NULL::public.%I, $1) ON CONFLICT (%I) DO UPDATE SET %s',
              p_entity_type, p_entity_type, v_pk_col, v_update_set
            ) USING p_payload;
            v_response := jsonb_build_object('status', 'synced', 'entity_type', p_entity_type, 'entity_id', p_entity_id);
          END IF;
        END IF;
      END IF;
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

    -- M-04: Also block stale 'insert' (v_server_ver > v_local_ver) while keeping
    -- same-version initial bootstrap upsert idempotent.
    IF v_server_row IS NOT NULL AND (
      (p_operation = 'update' AND v_server_ver >= v_local_ver)
      OR (p_operation = 'insert' AND v_server_ver > v_local_ver)
    ) THEN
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

-- -----------------------------------------------------------------------------
-- 5. M-02 & M-03: Remove unused direct table privileges
-- -----------------------------------------------------------------------------
REVOKE INSERT ON TABLE public.customers FROM authenticated;
REVOKE REFERENCES, TRIGGER, TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;

-- Re-assert strict client EXECUTE privileges on apply_sync_mutation
REVOKE EXECUTE ON FUNCTION public.apply_sync_mutation(uuid, text, text, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_sync_mutation(uuid, text, text, text, text, jsonb) TO authenticated;

COMMIT;
