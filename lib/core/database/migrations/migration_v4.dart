import 'package:sqflite/sqflite.dart';

import '../database_migration.dart';

/// Migration v4 — Phase 4 Silver Rates, Markup Rules, Rate Locks & Fine Silver.
///
/// Adds `silver_rates`, `rate_rules`, `rate_locks`, `fine_silver_deposits`,
/// `fine_silver_allocations`, and `fine_silver_movements`, plus an index on
/// `orders(business_id, rate_lock_id)`.
///
/// Phase 5+ tables (`invoices`, `payments`, `ledger_entries`, `returns`,
/// `credit_notes`) are intentionally deferred.
class MigrationV4 implements DatabaseMigration {
  const MigrationV4();

  @override
  int get version => 4;

  @override
  String get description =>
      'Add silver_rates, rate_rules, rate_locks, and fine_silver account tables';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE silver_rates (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        source_type TEXT NOT NULL CHECK (source_type IN ('manual', 'provider')),
        source_name TEXT NOT NULL,
        purity_benchmark TEXT NOT NULL DEFAULT '999',
        unit TEXT NOT NULL DEFAULT 'kg' CHECK (unit IN ('kg', 'g')),
        base_rate_paise_per_kg INTEGER NOT NULL CHECK (base_rate_paise_per_kg > 0),
        base_rate_e4_per_g INTEGER NOT NULL CHECK (base_rate_e4_per_g > 0),
        markup_bps_applied INTEGER NOT NULL DEFAULT 0 CHECK (markup_bps_applied >= 0 AND markup_bps_applied <= 10000),
        effective_selling_e4_per_g INTEGER NOT NULL CHECK (effective_selling_e4_per_g > 0),
        fetched_at TEXT NOT NULL,
        effective_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'superseded', 'invalid')),
        override_reason TEXT,
        created_by TEXT,
        created_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_silver_rates_business_fetched
        ON silver_rates(business_id, status, fetched_at DESC);
    ''');

    await db.execute('''
      CREATE TABLE rate_rules (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        scope_type TEXT NOT NULL CHECK (scope_type IN ('default', 'category', 'product', 'customer', 'customer_product')),
        scope_id TEXT,
        markup_bps INTEGER NOT NULL CHECK (markup_bps >= 0 AND markup_bps <= 10000),
        effective_from TEXT NOT NULL,
        effective_to TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_rate_rules_business_scope
        ON rate_rules(business_id, scope_type, is_active);
    ''');

    await db.execute('''
      CREATE TABLE rate_locks (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        lock_number TEXT NOT NULL,
        metal TEXT NOT NULL DEFAULT 'silver',
        purity_basis TEXT NOT NULL DEFAULT '999',
        locked_rate_paise_per_kg INTEGER NOT NULL CHECK (locked_rate_paise_per_kg > 0),
        locked_rate_e4_per_g INTEGER NOT NULL CHECK (locked_rate_e4_per_g > 0),
        rate_source_ref TEXT,
        locked_at TEXT NOT NULL,
        total_weight_mg INTEGER CHECK (total_weight_mg IS NULL OR total_weight_mg > 0),
        total_value_paise INTEGER CHECK (total_value_paise IS NULL OR total_value_paise > 0),
        adjustment_bps INTEGER NOT NULL DEFAULT 0 CHECK (adjustment_bps >= -10000 AND adjustment_bps <= 10000),
        status TEXT NOT NULL DEFAULT 'available' CHECK (status IN ('available', 'partially_used', 'fully_used', 'cancelled')),
        cancellation_reason TEXT,
        notes TEXT,
        created_by TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, lock_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_rate_locks_business_customer
        ON rate_locks(business_id, customer_id, status);
    ''');

    // Index existing orders.rate_lock_id column added in v3 (validated inside
    // repository transactions rather than rebuilding `orders` for a SQL FK).
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_orders_rate_lock
        ON orders(business_id, rate_lock_id);
    ''');

    await db.execute('''
      CREATE TABLE fine_silver_deposits (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        receipt_number TEXT NOT NULL,
        received_at TEXT NOT NULL,
        holding_type TEXT NOT NULL DEFAULT 'customer_owned' CHECK (holding_type IN ('customer_owned', 'purchased_outright', 'unspecified')),
        gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
        touch_scaled INTEGER NOT NULL CHECK (touch_scaled >= 1 AND touch_scaled <= 100000),
        assay_note TEXT,
        verified_touch_scaled INTEGER CHECK (verified_touch_scaled IS NULL OR (verified_touch_scaled >= 1 AND verified_touch_scaled <= 100000)),
        fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
        rate_lock_id TEXT,
        agreed_rate_e4_per_g INTEGER CHECK (agreed_rate_e4_per_g IS NULL OR agreed_rate_e4_per_g > 0),
        rate_basis TEXT NOT NULL DEFAULT 'per_gram',
        deduction_bps INTEGER NOT NULL DEFAULT 0 CHECK (deduction_bps >= 0 AND deduction_bps <= 10000),
        deduction_paise INTEGER NOT NULL DEFAULT 0 CHECK (deduction_paise >= 0),
        gross_fine_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (gross_fine_value_paise >= 0),
        accepted_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (accepted_value_paise >= 0),
        manual_override_reason TEXT,
        notes TEXT,
        status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'partially_used', 'fully_used', 'cancelled')),
        idempotency_key TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, receipt_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (rate_lock_id) REFERENCES rate_locks(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_fine_silver_deposits_business_customer
        ON fine_silver_deposits(business_id, customer_id, status);
    ''');

    // Note: invoice_id (Phase 5) and linked_payment_id (Phase 6) are kept as
    // nullable TEXT without SQL REFERENCES constraints in v4 because those
    // tables do not exist yet.
    await db.execute('''
      CREATE TABLE fine_silver_allocations (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        deposit_id TEXT NOT NULL,
        order_id TEXT,
        invoice_id TEXT,
        consumed_fine_weight_mg INTEGER NOT NULL CHECK (consumed_fine_weight_mg > 0),
        consumed_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (consumed_value_paise >= 0),
        settlement_type TEXT NOT NULL DEFAULT 'metal_against_order' CHECK (settlement_type IN ('metal_against_order', 'explicit_cash_settlement')),
        linked_payment_id TEXT,
        allocated_at TEXT NOT NULL,
        notes TEXT,
        idempotency_key TEXT NOT NULL UNIQUE,
        created_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (deposit_id) REFERENCES fine_silver_deposits(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_fine_silver_allocations_deposit
        ON fine_silver_allocations(business_id, deposit_id);
    ''');

    await db.execute('''
      CREATE TABLE fine_silver_movements (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        deposit_id TEXT NOT NULL,
        movement_date TEXT NOT NULL,
        movement_type TEXT NOT NULL CHECK (movement_type IN ('deposit', 'allocation', 'return', 'adjustment', 'reversal')),
        fine_weight_delta_mg INTEGER NOT NULL,
        value_delta_paise INTEGER NOT NULL DEFAULT 0,
        source_type TEXT,
        source_id TEXT,
        reversal_of_id TEXT,
        notes TEXT,
        idempotency_key TEXT NOT NULL UNIQUE,
        created_by TEXT,
        created_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (deposit_id) REFERENCES fine_silver_deposits(id) ON DELETE RESTRICT,
        FOREIGN KEY (reversal_of_id) REFERENCES fine_silver_movements(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_fine_silver_movements_customer
        ON fine_silver_movements(business_id, customer_id, movement_date DESC);
    ''');
  }
}
