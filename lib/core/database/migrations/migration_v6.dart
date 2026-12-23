import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Phase 6 schema migration (`v6`):
/// Sales Returns & Inspection, Customer Fine Silver Lots & Metal Ledger.
///
/// Key invariants:
/// - Forward-only; never modifies `MigrationV1`–`MigrationV5`.
/// - All business-owned tables include `business_id`, `UNIQUE (business_id, id)`,
///   and composite tenant-safe foreign keys.
/// - Physical sales returns are strictly separated from financial credit notes;
///   stock movements happen ONLY after an inspection decision (`restock` / `scrap`).
/// - Customer-owned fine silver lives in `fine_silver_deposits` + append-only
///   `fine_silver_movements` and is NEVER mixed with cash `ledger_entries` or
///   business-owned `stock_items` unless explicitly purchased (`outright_purchase`).
/// - Backup/restore reuses SQLite schema metadata (`schema_migrations`).
final class MigrationV6 implements DatabaseMigration {
  const MigrationV6();

  @override
  int get version => 6;

  @override
  String get name => 'phase6_returns_and_fine_silver';

  @override
  Future<void> up(DatabaseExecutor db) async {
    // Explicit ownership default ('ask' forces user to choose on every deposit).
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN default_fine_ownership_mode TEXT NOT NULL DEFAULT 'ask'
        CHECK (default_fine_ownership_mode IN ('ask', 'customer_owned', 'outright_purchase'));
    ''');

    // -------------------------------------------------------------------------
    // 1. Sales Returns & Inspection Items
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE sales_returns (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        return_number TEXT NOT NULL,
        invoice_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        return_date TEXT NOT NULL,
        customer_reason TEXT NOT NULL,
        internal_notes TEXT,
        status TEXT NOT NULL DEFAULT 'requested'
          CHECK (status IN (
            'requested', 'received', 'under_inspection',
            'approved', 'partially_approved', 'rejected', 'completed'
          )),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, return_number),
        FOREIGN KEY (business_id, invoice_id)
          REFERENCES invoices(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE sales_return_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        return_id TEXT NOT NULL,
        invoice_item_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        product_name_snapshot TEXT NOT NULL,
        sku_snapshot TEXT NOT NULL,
        returned_qty INTEGER NOT NULL DEFAULT 0 CHECK (returned_qty >= 0),
        returned_gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (returned_gross_weight_mg >= 0),
        touch_x100 INTEGER
          CHECK (touch_x100 IS NULL OR (touch_x100 >= 0 AND touch_x100 <= 100000)),
        -- Inspection decision (stock moves ONLY after confirmation)
        outcome TEXT NOT NULL DEFAULT 'pending'
          CHECK (outcome IN (
            'pending', 'restock', 'repair', 'rework',
            'scrap', 'reject', 'replace', 'credit_only'
          )),
        inspected_qty INTEGER CHECK (inspected_qty IS NULL OR inspected_qty >= 0),
        inspected_gross_weight_mg INTEGER CHECK (inspected_gross_weight_mg IS NULL OR inspected_gross_weight_mg >= 0),
        inspected_touch_x100 INTEGER
          CHECK (inspected_touch_x100 IS NULL OR (inspected_touch_x100 >= 0 AND inspected_touch_x100 <= 100000)),
        inspection_notes TEXT,
        decision_reason TEXT,
        stock_movement_id TEXT,
        inspected_at TEXT,
        inspected_by TEXT REFERENCES profiles(id),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, return_id)
          REFERENCES sales_returns(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, invoice_item_id)
          REFERENCES invoice_items(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, stock_movement_id)
          REFERENCES stock_movements(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // -------------------------------------------------------------------------
    // 2. Fine Silver Deposit Lots (customer metal vs outright purchase)
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE fine_silver_deposits (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        deposit_number TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        deposit_date TEXT NOT NULL,
        ownership_mode TEXT NOT NULL
          CHECK (ownership_mode IN ('customer_owned', 'outright_purchase')),
        gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
        declared_touch_x100 INTEGER NOT NULL
          CHECK (declared_touch_x100 >= 0 AND declared_touch_x100 <= 100000),
        tested_touch_x100 INTEGER
          CHECK (tested_touch_x100 IS NULL OR (tested_touch_x100 >= 0 AND tested_touch_x100 <= 100000)),
        applied_touch_x100 INTEGER NOT NULL
          CHECK (applied_touch_x100 >= 0 AND applied_touch_x100 <= 100000),
        applied_touch_basis TEXT NOT NULL DEFAULT 'declared'
          CHECK (applied_touch_basis IN ('declared', 'tested', 'manual_override')),
        touch_verification_status TEXT NOT NULL DEFAULT 'declared_only'
          CHECK (touch_verification_status IN ('declared_only', 'verified', 'overridden')),
        override_reason TEXT,
        -- Calculated fine weight (gross * applied_touch / 100000)
        fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
        -- Locked fine silver rate snapshot
        rate_lock_id TEXT,
        applied_rate_micro_inr_per_g INTEGER NOT NULL CHECK (applied_rate_micro_inr_per_g > 0),
        rate_source TEXT NOT NULL,
        rate_effective_at TEXT NOT NULL,
        -- Valuation & deduction (strictly separate from selling markup)
        valuation_mode TEXT NOT NULL DEFAULT 'formula'
          CHECK (valuation_mode IN ('formula', 'direct_agreed', 'metal_only')),
        deduction_basis TEXT NOT NULL DEFAULT 'none'
          CHECK (deduction_basis IN ('none', 'fine_weight', 'rate', 'final_value')),
        deduction_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (deduction_pct_x10000 >= 0),
        gross_fine_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (gross_fine_value_paise >= 0),
        deduction_amount_paise INTEGER NOT NULL DEFAULT 0 CHECK (deduction_amount_paise >= 0),
        accepted_fine_weight_mg INTEGER NOT NULL CHECK (accepted_fine_weight_mg >= 0),
        accepted_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (accepted_value_paise >= 0),
        -- Optional explicit links ONLY for outright_purchase mode
        ledger_entry_id TEXT,
        stock_movement_id TEXT,
        status TEXT NOT NULL DEFAULT 'available'
          CHECK (status IN ('available', 'partially_used', 'fully_used', 'returned', 'reversed')),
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
        UNIQUE (business_id, deposit_number),
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, rate_lock_id)
          REFERENCES rate_locks(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, ledger_entry_id)
          REFERENCES ledger_entries(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, stock_movement_id)
          REFERENCES stock_movements(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // -------------------------------------------------------------------------
    // 3. Append-Only Customer Fine Silver Metal Ledger
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TABLE fine_silver_movements (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        customer_id TEXT NOT NULL,
        deposit_id TEXT NOT NULL,
        movement_date TEXT NOT NULL,
        movement_type TEXT NOT NULL CHECK (movement_type IN (
          'deposit', 'partial_usage', 'full_usage', 'manufacturing_consumption',
          'returned_to_customer', 'adjustment', 'reversal'
        )),
        gross_weight_delta_mg INTEGER NOT NULL DEFAULT 0,
        fine_weight_delta_mg INTEGER NOT NULL DEFAULT 0,
        source_type TEXT NOT NULL,
        source_id TEXT,
        reversal_of_id TEXT,
        reason TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, deposit_id)
          REFERENCES fine_silver_deposits(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, reversal_of_id)
          REFERENCES fine_silver_movements(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // Indexes
    await db.execute(
      'CREATE INDEX idx_sales_returns_biz_invoice ON sales_returns (business_id, invoice_id);',
    );
    await db.execute(
      'CREATE INDEX idx_sales_returns_biz_customer ON sales_returns (business_id, customer_id, return_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_sales_return_items_return ON sales_return_items (business_id, return_id);',
    );
    await db.execute(
      'CREATE INDEX idx_sales_return_items_inv_item ON sales_return_items (business_id, invoice_item_id);',
    );
    await db.execute(
      'CREATE INDEX idx_fine_deposits_biz_customer ON fine_silver_deposits (business_id, customer_id, deposit_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_fine_deposits_biz_mode ON fine_silver_deposits (business_id, ownership_mode);',
    );
    await db.execute(
      'CREATE INDEX idx_fine_movements_deposit ON fine_silver_movements (business_id, deposit_id, movement_date ASC);',
    );
    await db.execute(
      'CREATE INDEX idx_fine_movements_customer ON fine_silver_movements (business_id, customer_id, movement_date DESC);',
    );

    // -------------------------------------------------------------------------
    // Immutability & append-only triggers
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TRIGGER trg_sales_returns_no_delete
      BEFORE DELETE ON sales_returns
      BEGIN
        SELECT RAISE(ABORT, 'sales_returns cannot be deleted; keep audit history');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_fine_deposits_no_delete
      BEFORE DELETE ON fine_silver_deposits
      BEGIN
        SELECT RAISE(ABORT, 'fine_silver_deposits cannot be deleted; use reversal');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_fine_deposits_immutable
      BEFORE UPDATE ON fine_silver_deposits
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.deposit_number IS NOT OLD.deposit_number
        OR NEW.customer_id IS NOT OLD.customer_id
        OR NEW.ownership_mode IS NOT OLD.ownership_mode
        OR NEW.gross_weight_mg IS NOT OLD.gross_weight_mg
        OR NEW.declared_touch_x100 IS NOT OLD.declared_touch_x100
        OR NEW.tested_touch_x100 IS NOT OLD.tested_touch_x100
        OR NEW.applied_touch_x100 IS NOT OLD.applied_touch_x100
        OR NEW.fine_weight_mg IS NOT OLD.fine_weight_mg
        OR NEW.applied_rate_micro_inr_per_g IS NOT OLD.applied_rate_micro_inr_per_g
        OR NEW.deduction_basis IS NOT OLD.deduction_basis
        OR NEW.deduction_pct_x10000 IS NOT OLD.deduction_pct_x10000
        OR NEW.gross_fine_value_paise IS NOT OLD.gross_fine_value_paise
        OR NEW.deduction_amount_paise IS NOT OLD.deduction_amount_paise
        OR NEW.accepted_fine_weight_mg IS NOT OLD.accepted_fine_weight_mg
        OR NEW.accepted_value_paise IS NOT OLD.accepted_value_paise
        OR NEW.created_at IS NOT OLD.created_at
      BEGIN
        SELECT RAISE(ABORT, 'fine_silver_deposits valuation snapshot is immutable');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_fine_movements_no_delete
      BEFORE DELETE ON fine_silver_movements
      BEGIN
        SELECT RAISE(ABORT, 'fine_silver_movements is append-only; use reversal entries');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_fine_movements_immutable
      BEFORE UPDATE ON fine_silver_movements
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.customer_id IS NOT OLD.customer_id
        OR NEW.deposit_id IS NOT OLD.deposit_id
        OR NEW.movement_date IS NOT OLD.movement_date
        OR NEW.movement_type IS NOT OLD.movement_type
        OR NEW.gross_weight_delta_mg IS NOT OLD.gross_weight_delta_mg
        OR NEW.fine_weight_delta_mg IS NOT OLD.fine_weight_delta_mg
        OR NEW.source_type IS NOT OLD.source_type
        OR NEW.source_id IS NOT OLD.source_id
        OR NEW.reversal_of_id IS NOT OLD.reversal_of_id
        OR NEW.reason IS NOT OLD.reason
        OR NEW.created_at IS NOT OLD.created_at
      BEGIN
        SELECT RAISE(ABORT, 'fine_silver_movements business columns are immutable');
      END;
    ''');
  }
}
