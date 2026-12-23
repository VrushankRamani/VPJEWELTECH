import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Phase 3 schema migration (`v3`): Silver Rate Management & Wholesale Orders.
///
/// Design rules:
/// - Forward-only; never modifies `MigrationV1` or `MigrationV2`.
/// - Composite tenant-safe foreign keys `(business_id, id)`.
/// - Immutable rate history: market base rate, selling markup snapshot, and
///   fine-silver valuation snapshot are stored separately on every rate row.
/// - Rate locks preserve the exact agreed rate for an order even if market
///   rates or markup settings change later.
/// - Orders in Phase 3 use only `draft`, `confirmed`, and `cancelled` statuses.
///   Manufacturing, packing, and billing belong to later phases.
final class MigrationV3 implements DatabaseMigration {
  const MigrationV3();

  @override
  int get version => 3;

  @override
  String get name => 'phase3_silver_rates_and_orders';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE silver_rates (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        source TEXT NOT NULL,
        entry_type TEXT NOT NULL DEFAULT 'manual'
          CHECK (entry_type IN ('manual', 'provider', 'correction')),
        source_reference TEXT,
        purity_benchmark TEXT NOT NULL DEFAULT '999',
        input_unit TEXT NOT NULL DEFAULT 'kg'
          CHECK (input_unit IN ('kg', 'g')),
        -- Base market rate (integer fixed-precision)
        base_rate_paise_per_kg INTEGER NOT NULL CHECK (base_rate_paise_per_kg > 0),
        base_rate_micro_inr_per_g INTEGER NOT NULL CHECK (base_rate_micro_inr_per_g > 0),
        -- Selling rate snapshot with business markup (kept separate from fine deduction)
        markup_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (markup_pct_x10000 >= 0),
        selling_rate_paise_per_kg INTEGER NOT NULL CHECK (selling_rate_paise_per_kg > 0),
        selling_rate_micro_inr_per_g INTEGER NOT NULL CHECK (selling_rate_micro_inr_per_g > 0),
        -- Fine silver valuation snapshot (separate from selling markup)
        fine_deduction_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (fine_deduction_pct_x10000 >= 0),
        fine_deduction_basis TEXT NOT NULL DEFAULT 'none'
          CHECK (fine_deduction_basis IN ('none', 'fine_weight', 'rate', 'final_value')),
        fine_rate_paise_per_kg INTEGER NOT NULL CHECK (fine_rate_paise_per_kg > 0),
        fine_rate_micro_inr_per_g INTEGER NOT NULL CHECK (fine_rate_micro_inr_per_g > 0),
        rounding_mode TEXT NOT NULL DEFAULT 'half_up'
          CHECK (rounding_mode IN ('half_up', 'half_even', 'floor', 'ceil')),
        effective_at TEXT NOT NULL,
        fetched_at TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active'
          CHECK (status IN ('active', 'superseded', 'manual_override')),
        replaces_rate_id TEXT,
        override_reason TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, replaces_rate_id)
          REFERENCES silver_rates(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE rate_locks (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        lock_number TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        metal TEXT NOT NULL DEFAULT 'silver',
        purity_benchmark TEXT NOT NULL DEFAULT '999',
        silver_rate_id TEXT,
        base_rate_paise_per_kg INTEGER NOT NULL CHECK (base_rate_paise_per_kg > 0),
        markup_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (markup_pct_x10000 >= 0),
        locked_rate_paise_per_kg INTEGER NOT NULL CHECK (locked_rate_paise_per_kg > 0),
        locked_rate_micro_inr_per_g INTEGER NOT NULL CHECK (locked_rate_micro_inr_per_g > 0),
        fine_rate_micro_inr_per_g INTEGER,
        rate_source TEXT NOT NULL,
        rate_effective_at TEXT NOT NULL,
        locked_at TEXT NOT NULL,
        rounding_mode TEXT NOT NULL DEFAULT 'half_up'
          CHECK (rounding_mode IN ('half_up', 'half_even', 'floor', 'ceil')),
        calculation_version TEXT NOT NULL DEFAULT 'v1',
        entry_source TEXT NOT NULL DEFAULT 'order_confirmation'
          CHECK (entry_source IN ('order_confirmation', 'manual_override')),
        override_reason TEXT,
        covered_weight_mg INTEGER CHECK (covered_weight_mg IS NULL OR covered_weight_mg >= 0),
        covered_value_paise INTEGER CHECK (covered_value_paise IS NULL OR covered_value_paise >= 0),
        remaining_weight_mg INTEGER CHECK (remaining_weight_mg IS NULL OR remaining_weight_mg >= 0),
        remaining_value_paise INTEGER CHECK (remaining_value_paise IS NULL OR remaining_value_paise >= 0),
        status TEXT NOT NULL DEFAULT 'available'
          CHECK (status IN ('available', 'partially_used', 'fully_used', 'cancelled')),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, lock_number),
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, silver_rate_id)
          REFERENCES silver_rates(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE orders (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        order_number TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        customer_snapshot_json TEXT NOT NULL,
        order_date TEXT NOT NULL,
        expected_completion_date TEXT,
        status TEXT NOT NULL DEFAULT 'draft'
          CHECK (status IN ('draft', 'confirmed', 'cancelled')),
        rate_policy TEXT NOT NULL DEFAULT 'at_order_confirmation'
          CHECK (rate_policy IN ('at_order_confirmation', 'manual_lock', 'at_billing')),
        silver_rate_id TEXT,
        rate_lock_id TEXT,
        -- Rate snapshot captured for the order (frozen permanently when confirmed)
        applied_base_rate_paise_per_kg INTEGER,
        applied_markup_pct_x10000 INTEGER,
        applied_selling_rate_paise_per_kg INTEGER,
        applied_selling_rate_micro_inr_per_g INTEGER,
        applied_fine_rate_micro_inr_per_g INTEGER,
        rate_source TEXT,
        rate_effective_at TEXT,
        rate_locked_at TEXT,
        rounding_mode TEXT NOT NULL DEFAULT 'half_up'
          CHECK (rounding_mode IN ('half_up', 'half_even', 'floor', 'ceil')),
        is_manual_rate_override INTEGER NOT NULL DEFAULT 0
          CHECK (is_manual_rate_override IN (0, 1)),
        rate_override_reason TEXT,
        -- Derived integer totals stored as snapshot
        total_quantity INTEGER NOT NULL DEFAULT 0 CHECK (total_quantity >= 0),
        total_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_weight_mg >= 0),
        subtotal_paise INTEGER NOT NULL DEFAULT 0 CHECK (subtotal_paise >= 0),
        order_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (order_total_paise >= 0),
        customer_instructions TEXT,
        internal_notes TEXT,
        confirmed_at TEXT,
        confirmed_by TEXT REFERENCES profiles(id),
        cancelled_at TEXT,
        cancelled_by TEXT REFERENCES profiles(id),
        cancellation_reason TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
        deleted_at TEXT,
        UNIQUE (business_id, id),
        UNIQUE (business_id, order_number),
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, silver_rate_id)
          REFERENCES silver_rates(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, rate_lock_id)
          REFERENCES rate_locks(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE order_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        product_name_snapshot TEXT NOT NULL,
        sku_snapshot TEXT NOT NULL,
        category_name_snapshot TEXT NOT NULL,
        quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (gross_weight_mg >= 0),
        touch_x100 INTEGER
          CHECK (touch_x100 IS NULL OR (touch_x100 >= 0 AND touch_x100 <= 100000)),
        fine_weight_mg INTEGER,
        pricing_basis TEXT NOT NULL DEFAULT 'per_gram'
          CHECK (pricing_basis IN ('per_gram', 'per_kg', 'per_piece')),
        applied_rate_micro_inr_per_g INTEGER NOT NULL DEFAULT 0
          CHECK (applied_rate_micro_inr_per_g >= 0),
        unit_price_paise INTEGER CHECK (unit_price_paise IS NULL OR unit_price_paise >= 0),
        line_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (line_total_paise >= 0),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, order_id)
          REFERENCES orders(business_id, id) ON DELETE CASCADE,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE order_status_history (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        order_id TEXT NOT NULL,
        from_status TEXT,
        to_status TEXT NOT NULL CHECK (to_status IN ('draft', 'confirmed', 'cancelled')),
        reason TEXT,
        changed_by TEXT REFERENCES profiles(id),
        device_id TEXT,
        changed_at TEXT NOT NULL,
        server_updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, order_id)
          REFERENCES orders(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // Indexes
    await db.execute(
      'CREATE INDEX idx_silver_rates_business_eff ON silver_rates (business_id, effective_at DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_silver_rates_business_status ON silver_rates (business_id, status);',
    );
    await db.execute(
      'CREATE INDEX idx_rate_locks_business_customer ON rate_locks (business_id, customer_id, status);',
    );
    await db.execute(
      'CREATE INDEX idx_orders_business_customer ON orders (business_id, customer_id, order_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_orders_business_status ON orders (business_id, status);',
    );
    await db.execute(
      'CREATE INDEX idx_orders_business_date ON orders (business_id, order_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_order_items_business_order ON order_items (business_id, order_id);',
    );
    await db.execute(
      'CREATE INDEX idx_order_status_history_order ON order_status_history (business_id, order_id, changed_at ASC);',
    );

    // -------------------------------------------------------------------------
    // Immutability triggers protecting historical rates, locks, and orders
    // -------------------------------------------------------------------------

    // silver_rates: never DELETE; only status (active -> superseded), updated_at,
    // updated_by, sync_status, and server_updated_at may change.
    await db.execute('''
      CREATE TRIGGER trg_silver_rates_no_delete
      BEFORE DELETE ON silver_rates
      BEGIN
        SELECT RAISE(ABORT, 'silver_rates history is immutable; add a replacement rate instead');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_silver_rates_immutable
      BEFORE UPDATE ON silver_rates
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.source IS NOT OLD.source
        OR NEW.entry_type IS NOT OLD.entry_type
        OR NEW.base_rate_paise_per_kg IS NOT OLD.base_rate_paise_per_kg
        OR NEW.base_rate_micro_inr_per_g IS NOT OLD.base_rate_micro_inr_per_g
        OR NEW.markup_pct_x10000 IS NOT OLD.markup_pct_x10000
        OR NEW.selling_rate_paise_per_kg IS NOT OLD.selling_rate_paise_per_kg
        OR NEW.selling_rate_micro_inr_per_g IS NOT OLD.selling_rate_micro_inr_per_g
        OR NEW.fine_deduction_pct_x10000 IS NOT OLD.fine_deduction_pct_x10000
        OR NEW.fine_rate_paise_per_kg IS NOT OLD.fine_rate_paise_per_kg
        OR NEW.fine_rate_micro_inr_per_g IS NOT OLD.fine_rate_micro_inr_per_g
        OR NEW.effective_at IS NOT OLD.effective_at
        OR NEW.created_at IS NOT OLD.created_at
      BEGIN
        SELECT RAISE(ABORT, 'silver_rates values are immutable; create a new rate or correction');
      END;
    ''');

    // rate_locks: never DELETE; rate snapshot columns are permanently locked.
    await db.execute('''
      CREATE TRIGGER trg_rate_locks_no_delete
      BEFORE DELETE ON rate_locks
      BEGIN
        SELECT RAISE(ABORT, 'rate_locks cannot be deleted');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_rate_locks_immutable
      BEFORE UPDATE ON rate_locks
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.lock_number IS NOT OLD.lock_number
        OR NEW.customer_id IS NOT OLD.customer_id
        OR NEW.base_rate_paise_per_kg IS NOT OLD.base_rate_paise_per_kg
        OR NEW.markup_pct_x10000 IS NOT OLD.markup_pct_x10000
        OR NEW.locked_rate_paise_per_kg IS NOT OLD.locked_rate_paise_per_kg
        OR NEW.locked_rate_micro_inr_per_g IS NOT OLD.locked_rate_micro_inr_per_g
        OR NEW.fine_rate_micro_inr_per_g IS NOT OLD.fine_rate_micro_inr_per_g
        OR NEW.rate_source IS NOT OLD.rate_source
        OR NEW.rate_effective_at IS NOT OLD.rate_effective_at
        OR NEW.locked_at IS NOT OLD.locked_at
      BEGIN
        SELECT RAISE(ABORT, 'Locked rate snapshot fields are immutable');
      END;
    ''');

    // orders: confirmed/cancelled orders cannot be deleted or have commercial snapshot altered.
    await db.execute('''
      CREATE TRIGGER trg_confirmed_orders_no_delete
      BEFORE DELETE ON orders
      WHEN OLD.status IN ('confirmed', 'cancelled')
      BEGIN
        SELECT RAISE(ABORT, 'Confirmed or cancelled orders cannot be deleted');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_confirmed_orders_immutable
      BEFORE UPDATE ON orders
      WHEN OLD.status IN ('confirmed', 'cancelled')
        AND (
          NEW.id IS NOT OLD.id
          OR NEW.business_id IS NOT OLD.business_id
          OR NEW.order_number IS NOT OLD.order_number
          OR NEW.customer_id IS NOT OLD.customer_id
          OR NEW.customer_snapshot_json IS NOT OLD.customer_snapshot_json
          OR NEW.order_date IS NOT OLD.order_date
          OR NEW.silver_rate_id IS NOT OLD.silver_rate_id
          OR NEW.rate_lock_id IS NOT OLD.rate_lock_id
          OR NEW.applied_base_rate_paise_per_kg IS NOT OLD.applied_base_rate_paise_per_kg
          OR NEW.applied_markup_pct_x10000 IS NOT OLD.applied_markup_pct_x10000
          OR NEW.applied_selling_rate_paise_per_kg IS NOT OLD.applied_selling_rate_paise_per_kg
          OR NEW.applied_selling_rate_micro_inr_per_g IS NOT OLD.applied_selling_rate_micro_inr_per_g
          OR NEW.applied_fine_rate_micro_inr_per_g IS NOT OLD.applied_fine_rate_micro_inr_per_g
          OR NEW.total_quantity IS NOT OLD.total_quantity
          OR NEW.total_weight_mg IS NOT OLD.total_weight_mg
          OR NEW.subtotal_paise IS NOT OLD.subtotal_paise
          OR NEW.order_total_paise IS NOT OLD.order_total_paise
          OR NEW.confirmed_at IS NOT OLD.confirmed_at
          OR (OLD.status = 'cancelled' AND NEW.status IS NOT OLD.status)
          OR (OLD.status = 'confirmed' AND NEW.status NOT IN ('confirmed', 'cancelled'))
        )
      BEGIN
        SELECT RAISE(ABORT, 'Confirmed order agreement snapshot is immutable');
      END;
    ''');

    // order_items: lines belonging to confirmed/cancelled orders are permanently frozen.
    await db.execute('''
      CREATE TRIGGER trg_confirmed_order_items_no_delete
      BEFORE DELETE ON order_items
      WHEN EXISTS (
        SELECT 1 FROM orders o
        WHERE o.id = OLD.order_id
          AND o.business_id = OLD.business_id
          AND o.status IN ('confirmed', 'cancelled')
      )
      BEGIN
        SELECT RAISE(ABORT, 'Line items of confirmed orders cannot be deleted');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_confirmed_order_items_immutable
      BEFORE UPDATE ON order_items
      WHEN EXISTS (
        SELECT 1 FROM orders o
        WHERE o.id = OLD.order_id
          AND o.business_id = OLD.business_id
          AND o.status IN ('confirmed', 'cancelled')
      )
      AND (
        NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.order_id IS NOT OLD.order_id
        OR NEW.product_id IS NOT OLD.product_id
        OR NEW.quantity IS NOT OLD.quantity
        OR NEW.gross_weight_mg IS NOT OLD.gross_weight_mg
        OR NEW.touch_x100 IS NOT OLD.touch_x100
        OR NEW.pricing_basis IS NOT OLD.pricing_basis
        OR NEW.applied_rate_micro_inr_per_g IS NOT OLD.applied_rate_micro_inr_per_g
        OR NEW.unit_price_paise IS NOT OLD.unit_price_paise
        OR NEW.line_total_paise IS NOT OLD.line_total_paise
      )
      BEGIN
        SELECT RAISE(ABORT, 'Line items of confirmed orders are immutable');
      END;
    ''');

    // order_status_history: strictly append-only (sync metadata updatable).
    await db.execute('''
      CREATE TRIGGER trg_order_status_history_no_delete
      BEFORE DELETE ON order_status_history
      BEGIN
        SELECT RAISE(ABORT, 'order_status_history is append-only');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_order_status_history_immutable
      BEFORE UPDATE ON order_status_history
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.order_id IS NOT OLD.order_id
        OR NEW.from_status IS NOT OLD.from_status
        OR NEW.to_status IS NOT OLD.to_status
        OR NEW.reason IS NOT OLD.reason
        OR NEW.changed_at IS NOT OLD.changed_at
      BEGIN
        SELECT RAISE(ABORT, 'order_status_history business columns are immutable');
      END;
    ''');
  }
}
