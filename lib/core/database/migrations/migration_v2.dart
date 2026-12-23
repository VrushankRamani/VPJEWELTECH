import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Phase 2 schema migration (`v2`):
/// - Adds `customers` (with normalized phone/GSTIN indexes for duplicate warnings)
/// - Adds `suppliers` table per approved schema roadmap (UI deferred per `OQ-TECH-04`)
/// - Adds `product_categories` (case-insensitive unique per business)
/// - Adds `products` (composite FK to `product_categories`, normalized SKU uniqueness)
/// - Adds append-only `ledger_entries` early so customer opening balances are
///   recorded transactionally without double counting in Phase 6
/// - Adds fine-silver, making-charge, wastage, and invoice-display default
///   columns to `business_settings` without modifying Migration v1
final class MigrationV2 implements DatabaseMigration {
  const MigrationV2();

  @override
  int get version => 2;

  @override
  String get name => 'phase2_customers_products_settings';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE customers (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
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
        opening_balance_paise INTEGER NOT NULL DEFAULT 0,
        credit_limit_paise INTEGER
          CHECK (credit_limit_paise IS NULL OR credit_limit_paise >= 0),
        payment_terms_days INTEGER
          CHECK (payment_terms_days IS NULL OR payment_terms_days >= 0),
        notes TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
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
        UNIQUE (business_id, id)
      );
    ''');

    await db.execute('''
      CREATE TABLE suppliers (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        name TEXT NOT NULL,
        contact_person TEXT,
        phone TEXT,
        alternate_phone TEXT,
        email TEXT,
        gstin TEXT,
        address TEXT,
        city TEXT,
        state TEXT,
        pin_code TEXT,
        notes TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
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
        UNIQUE (business_id, id)
      );
    ''');

    await db.execute('''
      CREATE TABLE product_categories (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        name TEXT NOT NULL,
        name_normalized TEXT NOT NULL,
        description TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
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
        UNIQUE (business_id, name_normalized)
      );
    ''');

    await db.execute('''
      CREATE TABLE products (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        category_id TEXT NOT NULL,
        sku TEXT NOT NULL,
        sku_normalized TEXT NOT NULL,
        name TEXT NOT NULL,
        description TEXT,
        image_path TEXT,
        default_touch_x100 INTEGER
          CHECK (default_touch_x100 IS NULL OR (default_touch_x100 >= 0 AND default_touch_x100 <= 100000)),
        weight_basis TEXT NOT NULL DEFAULT 'gross'
          CHECK (weight_basis IN ('gross', 'fine', 'per_piece', 'quantity_only')),
        default_unit TEXT NOT NULL DEFAULT 'g'
          CHECK (default_unit IN ('g', 'kg', 'pcs')),
        default_piece_weight_mg INTEGER
          CHECK (default_piece_weight_mg IS NULL OR default_piece_weight_mg >= 0),
        track_quantity INTEGER NOT NULL DEFAULT 1 CHECK (track_quantity IN (0, 1)),
        rate_basis TEXT NOT NULL DEFAULT 'per_gram'
          CHECK (rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
        default_making_charge_paise INTEGER NOT NULL DEFAULT 0
          CHECK (default_making_charge_paise >= 0),
        default_making_charge_basis TEXT NOT NULL DEFAULT 'per_gram'
          CHECK (default_making_charge_basis IN ('none', 'per_gram', 'per_kg', 'per_piece', 'flat')),
        default_wastage_pct_x10000 INTEGER NOT NULL DEFAULT 0
          CHECK (default_wastage_pct_x10000 >= 0),
        hsn_code TEXT,
        gst_rate_pct_x10000 INTEGER
          CHECK (gst_rate_pct_x10000 IS NULL OR gst_rate_pct_x10000 >= 0),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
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
        UNIQUE (business_id, sku_normalized),
        FOREIGN KEY (business_id, category_id)
          REFERENCES product_categories(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // Append-only customer financial ledger (introduced in v2 so customer
    // opening balances are recorded atomically without double counting in Phase 6).
    await db.execute('''
      CREATE TABLE ledger_entries (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        customer_id TEXT NOT NULL,
        entry_date TEXT NOT NULL,
        entry_type TEXT NOT NULL CHECK (entry_type IN (
          'opening_balance', 'invoice_debit', 'payment_credit',
          'credit_note', 'debit_note', 'fine_silver_settlement', 'adjustment', 'reversal'
        )),
        debit_paise INTEGER NOT NULL DEFAULT 0 CHECK (debit_paise >= 0),
        credit_paise INTEGER NOT NULL DEFAULT 0 CHECK (credit_paise >= 0),
        source_type TEXT NOT NULL,
        source_id TEXT,
        reversal_of_id TEXT,
        description TEXT,
        created_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, customer_id)
          REFERENCES customers(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, reversal_of_id)
          REFERENCES ledger_entries(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // Indexes
    await db.execute(
      'CREATE INDEX idx_customers_business_name ON customers (business_id, name);',
    );
    await db.execute(
      'CREATE INDEX idx_customers_business_phone ON customers (business_id, phone_normalized);',
    );
    await db.execute(
      'CREATE INDEX idx_customers_business_gstin ON customers (business_id, gstin_normalized);',
    );
    await db.execute(
      'CREATE INDEX idx_customers_business_active ON customers (business_id, is_active);',
    );
    await db.execute(
      'CREATE INDEX idx_suppliers_business_name ON suppliers (business_id, name);',
    );
    await db.execute(
      'CREATE INDEX idx_product_categories_business_active ON product_categories (business_id, is_active);',
    );
    await db.execute(
      'CREATE INDEX idx_products_business_sku ON products (business_id, sku_normalized);',
    );
    await db.execute(
      'CREATE INDEX idx_products_business_category ON products (business_id, category_id);',
    );
    await db.execute(
      'CREATE INDEX idx_products_business_active ON products (business_id, is_active);',
    );
    await db.execute(
      'CREATE INDEX idx_ledger_business_customer_date ON ledger_entries (business_id, customer_id, entry_date);',
    );

    // Append-only triggers for ledger_entries (sync metadata remains updatable)
    await db.execute('''
      CREATE TRIGGER trg_ledger_entries_no_delete
      BEFORE DELETE ON ledger_entries
      BEGIN
        SELECT RAISE(ABORT, 'ledger_entries is append-only; use reversal entries');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_ledger_entries_immutable
      BEFORE UPDATE ON ledger_entries
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.customer_id IS NOT OLD.customer_id
        OR NEW.entry_date IS NOT OLD.entry_date
        OR NEW.entry_type IS NOT OLD.entry_type
        OR NEW.debit_paise IS NOT OLD.debit_paise
        OR NEW.credit_paise IS NOT OLD.credit_paise
        OR NEW.source_type IS NOT OLD.source_type
        OR NEW.source_id IS NOT OLD.source_id
        OR NEW.reversal_of_id IS NOT OLD.reversal_of_id
        OR NEW.description IS NOT OLD.description
        OR NEW.created_at IS NOT OLD.created_at
        OR NEW.created_by IS NOT OLD.created_by
      BEGIN
        SELECT RAISE(ABORT, 'ledger_entries business columns are immutable; only sync metadata may change');
      END;
    ''');

    // Additive Phase 2 defaults on business_settings (preserves existing v1 rows)
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN default_fine_deduction_basis TEXT NOT NULL DEFAULT 'none'
        CHECK (default_fine_deduction_basis IN ('none', 'fine_weight', 'rate', 'final_value'));
    ''');
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN default_fine_valuation_mode TEXT NOT NULL DEFAULT 'formula'
        CHECK (default_fine_valuation_mode IN ('formula', 'direct_agreed', 'metal_only'));
    ''');
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN default_making_charge_paise INTEGER NOT NULL DEFAULT 0
        CHECK (default_making_charge_paise >= 0);
    ''');
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN default_wastage_pct_x10000 INTEGER NOT NULL DEFAULT 0
        CHECK (default_wastage_pct_x10000 >= 0);
    ''');
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN invoice_number_include_fy INTEGER NOT NULL DEFAULT 1
        CHECK (invoice_number_include_fy IN (0, 1));
    ''');
    await db.execute('''
      ALTER TABLE business_settings
      ADD COLUMN manual_rate_fallback_enabled INTEGER NOT NULL DEFAULT 1
        CHECK (manual_rate_fallback_enabled IN (0, 1));
    ''');
  }
}
