import 'package:sqflite/sqflite.dart';

import '../database_migration.dart';

/// Migration v3 — Phase 3 operational tables.
///
/// Adds `document_sequences`, `orders`, `order_items`, `production_batches`,
/// `production_inputs`, `production_outputs`, `stock_movements`, and
/// `packing_records`.
///
/// Phase 4+ tables (`silver_rates`, `rate_locks`, `fine_silver_*`, `invoices`,
/// `payments`, `ledger_entries`, `returns`, etc.) are intentionally deferred.
class MigrationV3 implements DatabaseMigration {
  const MigrationV3();

  @override
  int get version => 3;

  @override
  String get description =>
      'Add orders, manufacturing, stock movements, packing, and document sequences';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE document_sequences (
        business_id TEXT NOT NULL,
        doc_type TEXT NOT NULL CHECK (doc_type IN ('invoice', 'order', 'batch', 'payment', 'credit_note', 'return', 'fine_receipt', 'rate_lock')),
        series_prefix TEXT NOT NULL,
        last_number INTEGER NOT NULL DEFAULT 0 CHECK (last_number >= 0),
        PRIMARY KEY (business_id, doc_type, series_prefix),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    // Note: rate_lock_id is intentionally nullable TEXT without a SQL
    // REFERENCES rate_locks(id) FK in v3 because `rate_locks` is introduced in
    // Phase 4. Phase 4 must wire/enforce this reference safely.
    await db.execute('''
      CREATE TABLE orders (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        customer_id TEXT NOT NULL,
        order_number TEXT NOT NULL,
        order_date TEXT NOT NULL,
        expected_completion_date TEXT,
        status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'confirmed', 'in_manufacturing', 'partially_ready', 'ready_for_packing', 'packed', 'completed', 'cancelled')),
        rate_rule_type TEXT NOT NULL DEFAULT 'at_billing' CHECK (rate_rule_type IN ('at_order', 'at_billing', 'rate_lock')),
        rate_lock_id TEXT,
        agreed_base_rate_e4_per_g INTEGER CHECK (agreed_base_rate_e4_per_g IS NULL OR agreed_base_rate_e4_per_g > 0),
        agreed_markup_bps INTEGER CHECK (agreed_markup_bps IS NULL OR (agreed_markup_bps >= 0 AND agreed_markup_bps <= 10000)),
        agreed_selling_rate_e4_per_g INTEGER CHECK (agreed_selling_rate_e4_per_g IS NULL OR agreed_selling_rate_e4_per_g > 0),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, order_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_orders_business_status
        ON orders(business_id, status, order_date DESC);
    ''');
    await db.execute('''
      CREATE INDEX idx_orders_business_customer
        ON orders(business_id, customer_id, order_date DESC);
    ''');

    await db.execute('''
      CREATE TABLE order_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        target_piece_weight_mg INTEGER CHECK (target_piece_weight_mg IS NULL OR target_piece_weight_mg >= 0),
        target_gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (target_gross_weight_mg >= 0),
        touch_scaled INTEGER CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
        fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
        produced_quantity INTEGER NOT NULL DEFAULT 0 CHECK (produced_quantity >= 0),
        produced_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (produced_weight_mg >= 0),
        billed_quantity INTEGER NOT NULL DEFAULT 0 CHECK (billed_quantity >= 0),
        billed_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (billed_weight_mg >= 0),
        rate_basis TEXT NOT NULL DEFAULT 'per_gram' CHECK (rate_basis IN ('per_gram', 'per_kg', 'per_piece')),
        making_charge_mode TEXT NOT NULL DEFAULT 'per_gram' CHECK (making_charge_mode IN ('per_gram', 'per_piece', 'flat', 'percent')),
        making_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (making_charge_paise >= 0),
        making_charge_bps INTEGER NOT NULL DEFAULT 0 CHECK (making_charge_bps >= 0 AND making_charge_bps <= 10000),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_order_items_order
        ON order_items(business_id, order_id);
    ''');

    await db.execute('''
      CREATE TABLE production_batches (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        order_id TEXT,
        batch_number TEXT NOT NULL,
        production_date TEXT NOT NULL,
        responsible_person TEXT,
        status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'completed', 'cancelled')),
        total_input_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_input_mg >= 0),
        total_output_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_output_mg >= 0),
        recoverable_scrap_mg INTEGER NOT NULL DEFAULT 0 CHECK (recoverable_scrap_mg >= 0),
        process_loss_mg INTEGER NOT NULL DEFAULT 0 CHECK (process_loss_mg >= 0),
        other_adjustment_mg INTEGER NOT NULL DEFAULT 0,
        unexplained_diff_mg INTEGER NOT NULL DEFAULT 0,
        adjustment_reason TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, batch_number),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_production_batches_business_date
        ON production_batches(business_id, production_date DESC);
    ''');

    await db.execute('''
      CREATE TABLE production_inputs (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        batch_id TEXT NOT NULL,
        material_type TEXT NOT NULL CHECK (material_type IN ('raw_silver', 'scrap', 'wip', 'customer_fine_silver')),
        product_id TEXT,
        gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
        touch_scaled INTEGER CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
        fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
        quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (batch_id) REFERENCES production_batches(id) ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE production_outputs (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        batch_id TEXT NOT NULL,
        order_item_id TEXT,
        product_id TEXT,
        output_type TEXT NOT NULL CHECK (output_type IN ('finished_goods', 'recoverable_scrap', 'wip')),
        quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
        touch_scaled INTEGER CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
        fine_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (fine_weight_mg >= 0),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (batch_id) REFERENCES production_batches(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_item_id) REFERENCES order_items(id) ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT
      );
    ''');

    // Append-only inventory ledger. Current balances are ALWAYS derived by
    // summing quantity_delta / weight_delta_mg from this table.
    await db.execute('''
      CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        movement_date TEXT NOT NULL,
        stock_bucket TEXT NOT NULL CHECK (stock_bucket IN ('raw_silver', 'wip', 'finished_goods', 'recoverable_scrap', 'customer_fine_silver')),
        product_id TEXT,
        customer_id TEXT,
        order_id TEXT,
        movement_type TEXT NOT NULL CHECK (movement_type IN ('opening', 'purchase', 'mfg_consumption', 'mfg_output', 'sale', 'return_restock', 'scrap_recovery', 'adjustment', 'reversal', 'allocation')),
        direction TEXT NOT NULL CHECK (direction IN ('in', 'out')),
        quantity_delta INTEGER NOT NULL DEFAULT 0,
        weight_delta_mg INTEGER NOT NULL DEFAULT 0,
        touch_scaled INTEGER CHECK (touch_scaled IS NULL OR (touch_scaled >= 1 AND touch_scaled <= 100000)),
        fine_weight_delta_mg INTEGER NOT NULL DEFAULT 0,
        source_type TEXT,
        source_id TEXT,
        reversal_of_id TEXT,
        override_reason TEXT,
        notes TEXT,
        idempotency_key TEXT NOT NULL UNIQUE,
        created_by TEXT,
        created_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT,
        FOREIGN KEY (reversal_of_id) REFERENCES stock_movements(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_stock_movements_bucket_product
        ON stock_movements(business_id, stock_bucket, product_id, movement_date);
    ''');

    // Simple readiness/packing step only. Explicitly excludes transporter,
    // LR, courier, GPS, route, and delivery-tracking fields.
    await db.execute('''
      CREATE TABLE packing_records (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        order_id TEXT NOT NULL,
        order_item_id TEXT,
        packed_date TEXT NOT NULL,
        packed_quantity INTEGER NOT NULL DEFAULT 0 CHECK (packed_quantity >= 0),
        packed_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (packed_weight_mg >= 0),
        packet_count INTEGER CHECK (packet_count IS NULL OR packet_count >= 0),
        status TEXT NOT NULL DEFAULT 'ready' CHECK (status IN ('ready', 'packed')),
        notes TEXT,
        packed_by TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE RESTRICT,
        FOREIGN KEY (order_item_id) REFERENCES order_items(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_packing_records_order
        ON packing_records(business_id, order_id);
    ''');
  }
}
