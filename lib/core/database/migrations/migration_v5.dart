import 'package:sqflite/sqflite.dart';

import '../database_migration.dart';

/// Migration v5 — Phase 5 Billing & Immutable Invoice Snapshots.
///
/// Adds `invoices` and `invoice_items` (with optional nullable `hsn_code`,
/// NO mutable `amount_paid` / `balance_due` columns — derived in Phase 6).
/// Also adds `idx_fine_silver_allocations_invoice` without rebuilding
/// `fine_silver_allocations`.
///
/// Phase 6+ tables (`payments`, `payment_allocations`, `ledger_entries`,
/// `returns`, `return_items`, `credit_notes`) are intentionally deferred.
class MigrationV5 implements DatabaseMigration {
  const MigrationV5();

  @override
  int get version => 5;

  @override
  String get description =>
      'Add invoices, invoice_items, and fine_silver_allocations invoice index';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE invoices (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        order_id TEXT,
        invoice_number TEXT NOT NULL,
        invoice_date TEXT NOT NULL,
        due_date TEXT,
        is_gst_invoice INTEGER NOT NULL DEFAULT 1 CHECK (is_gst_invoice IN (0, 1)),
        gst_mode TEXT NOT NULL DEFAULT 'intra_state' CHECK (gst_mode IN ('intra_state', 'inter_state', 'none')),
        status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'issued', 'cancelled')),
        business_snapshot_json TEXT NOT NULL,
        customer_snapshot_json TEXT NOT NULL,
        rate_snapshot_json TEXT NOT NULL,
        subtotal_paise INTEGER NOT NULL DEFAULT 0 CHECK (subtotal_paise >= 0),
        discount_paise INTEGER NOT NULL DEFAULT 0 CHECK (discount_paise >= 0),
        taxable_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (taxable_value_paise >= 0),
        cgst_paise INTEGER NOT NULL DEFAULT 0 CHECK (cgst_paise >= 0),
        sgst_paise INTEGER NOT NULL DEFAULT 0 CHECK (sgst_paise >= 0),
        igst_paise INTEGER NOT NULL DEFAULT 0 CHECK (igst_paise >= 0),
        round_off_paise INTEGER NOT NULL DEFAULT 0,
        total_paise INTEGER NOT NULL DEFAULT 0 CHECK (total_paise >= 0),
        payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (payment_terms_days >= 0),
        notes TEXT,
        terms_snapshot TEXT,
        cancellation_reason TEXT,
        cancelled_at TEXT,
        cancelled_by TEXT,
        idempotency_key TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, invoice_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_invoices_business_date
        ON invoices(business_id, status, invoice_date DESC);
    ''');
    await db.execute('''
      CREATE INDEX idx_invoices_business_customer
        ON invoices(business_id, customer_id, invoice_date DESC);
    ''');

    await db.execute('''
      CREATE TABLE invoice_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        invoice_id TEXT NOT NULL,
        order_item_id TEXT,
        product_id TEXT NOT NULL,
        product_name_snapshot TEXT NOT NULL,
        sku_snapshot TEXT,
        hsn_code TEXT,
        quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (gross_weight_mg >= 0),
        touch_scaled INTEGER CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
        fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
        rate_basis TEXT NOT NULL DEFAULT 'per_gram' CHECK (rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
        base_rate_e4_per_g INTEGER NOT NULL DEFAULT 0 CHECK (base_rate_e4_per_g >= 0),
        markup_bps INTEGER NOT NULL DEFAULT 0 CHECK (markup_bps >= 0 AND markup_bps <= 10000),
        applied_rate_e4_per_g INTEGER NOT NULL DEFAULT 0 CHECK (applied_rate_e4_per_g >= 0),
        rate_rule_snapshot_json TEXT NOT NULL,
        metal_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (metal_value_paise >= 0),
        making_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (making_charge_paise >= 0),
        wastage_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (wastage_charge_paise >= 0),
        other_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (other_charge_paise >= 0),
        discount_paise INTEGER NOT NULL DEFAULT 0 CHECK (discount_paise >= 0),
        taxable_value_paise INTEGER NOT NULL DEFAULT 0 CHECK (taxable_value_paise >= 0),
        gst_bps INTEGER NOT NULL DEFAULT 0 CHECK (gst_bps >= 0 AND gst_bps <= 10000),
        gst_paise INTEGER NOT NULL DEFAULT 0 CHECK (gst_paise >= 0),
        line_total_paise INTEGER NOT NULL DEFAULT 0 CHECK (line_total_paise >= 0),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_item_id) REFERENCES order_items(id) ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_invoice_items_invoice
        ON invoice_items(business_id, invoice_id);
    ''');

    // Index existing fine_silver_allocations.invoice_id added in v4 without
    // rebuilding the table.
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_fine_silver_allocations_invoice
        ON fine_silver_allocations(business_id, invoice_id);
    ''');
  }
}
