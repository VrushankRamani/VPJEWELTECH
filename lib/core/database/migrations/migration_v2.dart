import 'package:sqflite/sqflite.dart';

import '../database_migration.dart';

/// Migration v2 — Phase 2 master tables.
///
/// Adds `customers`, `suppliers` (schema-only per TQ-02),
/// `product_categories`, and `products`. Phase 3+ domain tables (`orders`,
/// `invoices`, `ledger_entries`, etc.) are intentionally deferred.
class MigrationV2 implements DatabaseMigration {
  const MigrationV2();

  @override
  int get version => 2;

  @override
  String get description =>
      'Add customers, suppliers (schema-only), product_categories, and products';

  @override
  Future<void> up(DatabaseExecutor db) async {
    // Note on opening_balance_paise: signed integer minor currency units
    // (+ = customer owes business, - = customer advance/credit).
    // Phase 6 must reconcile this value against `ledger_entries` without
    // double-counting it.
    await db.execute('''
      CREATE TABLE customers (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_code TEXT,
        business_name TEXT NOT NULL,
        contact_person TEXT,
        phone TEXT,
        alt_phone TEXT,
        email TEXT,
        gstin TEXT,
        billing_address TEXT,
        shipping_address TEXT,
        city TEXT,
        state TEXT,
        pin_code TEXT,
        opening_balance_paise INTEGER NOT NULL DEFAULT 0,
        credit_limit_paise INTEGER CHECK (credit_limit_paise IS NULL OR credit_limit_paise >= 0),
        payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (payment_terms_days >= 0),
        notes TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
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
      CREATE INDEX idx_customers_business_name
        ON customers(business_id, business_name);
    ''');
    await db.execute('''
      CREATE INDEX idx_customers_business_phone
        ON customers(business_id, phone);
    ''');
    await db.execute('''
      CREATE INDEX idx_customers_business_active
        ON customers(business_id, is_active);
    ''');

    // Schema-only per TQ-02; no top-level navigation item added.
    await db.execute('''
      CREATE TABLE suppliers (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        name TEXT NOT NULL,
        contact_person TEXT,
        phone TEXT,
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
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_suppliers_business_name
        ON suppliers(business_id, name);
    ''');

    await db.execute('''
      CREATE TABLE product_categories (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        name TEXT NOT NULL,
        description TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, name),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_product_categories_business_active
        ON product_categories(business_id, is_active);
    ''');

    // SQLite UNIQUE(business_id, sku) permits multiple NULL sku values while
    // preventing duplicate non-null SKUs within the same business.
    await db.execute('''
      CREATE TABLE products (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        category_id TEXT,
        sku TEXT,
        name TEXT NOT NULL,
        description TEXT,
        image_path TEXT,
        default_touch_scaled INTEGER CHECK (default_touch_scaled IS NULL OR (default_touch_scaled >= 1 AND default_touch_scaled <= 100000)),
        weight_basis TEXT NOT NULL DEFAULT 'gross' CHECK (weight_basis IN ('gross', 'net', 'fine')),
        default_unit TEXT NOT NULL DEFAULT 'g' CHECK (default_unit IN ('g', 'kg', 'pcs')),
        track_quantity INTEGER NOT NULL DEFAULT 1 CHECK (track_quantity IN (0, 1)),
        default_piece_weight_mg INTEGER CHECK (default_piece_weight_mg IS NULL OR default_piece_weight_mg >= 0),
        default_rate_basis TEXT NOT NULL DEFAULT 'per_gram' CHECK (default_rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
        default_making_charge_mode TEXT NOT NULL DEFAULT 'per_gram' CHECK (default_making_charge_mode IN ('per_gram', 'per_piece', 'flat', 'percent')),
        default_making_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (default_making_charge_paise >= 0),
        default_making_charge_bps INTEGER NOT NULL DEFAULT 0 CHECK (default_making_charge_bps >= 0 AND default_making_charge_bps <= 10000),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, sku),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (category_id) REFERENCES product_categories(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_products_business_name
        ON products(business_id, name);
    ''');
    await db.execute('''
      CREATE INDEX idx_products_business_category
        ON products(business_id, category_id, is_active);
    ''');
  }
}
