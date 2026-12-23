import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Phase 4 schema migration (`v4`): Manufacturing, Inventory & Packing.
///
/// Key invariants:
/// - Forward-only; never modifies `MigrationV1`, `MigrationV2`, or `MigrationV3`.
/// - All business-owned tables use `business_id` and composite tenant-safe FKs.
/// - `stock_movements` is strictly append-only (no DELETE, no business UPDATE).
/// - Business-owned inventory buckets exclude customer-owned fine silver.
/// - Completed/cancelled `production_batches` are protected by SQLite triggers.
/// - Packing records reference finished `production_outputs` without altering stock.
final class MigrationV4 implements DatabaseMigration {
  const MigrationV4();

  @override
  int get version => 4;

  @override
  String get name => 'phase4_manufacturing_inventory_packing';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE stock_items (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        stock_bucket TEXT NOT NULL
          CHECK (stock_bucket IN ('raw_silver', 'wip', 'finished_goods', 'recoverable_scrap')),
        product_id TEXT,
        item_code TEXT NOT NULL,
        item_name TEXT NOT NULL,
        default_touch_x100 INTEGER
          CHECK (default_touch_x100 IS NULL OR (default_touch_x100 >= 0 AND default_touch_x100 <= 100000)),
        low_stock_threshold_mg INTEGER
          CHECK (low_stock_threshold_mg IS NULL OR low_stock_threshold_mg >= 0),
        source_batch_id TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, item_code),
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        stock_item_id TEXT NOT NULL,
        movement_date TEXT NOT NULL,
        stock_bucket TEXT NOT NULL
          CHECK (stock_bucket IN ('raw_silver', 'wip', 'finished_goods', 'recoverable_scrap')),
        movement_type TEXT NOT NULL CHECK (movement_type IN (
          'opening_stock', 'stock_received', 'manufacturing_consumption',
          'manufacturing_output', 'scrap_generated', 'scrap_reused',
          'stock_adjustment', 'manufacturing_reversal'
        )),
        product_id TEXT,
        quantity_delta INTEGER NOT NULL DEFAULT 0,
        gross_weight_delta_mg INTEGER NOT NULL DEFAULT 0,
        touch_x100 INTEGER
          CHECK (touch_x100 IS NULL OR (touch_x100 >= 0 AND touch_x100 <= 100000)),
        fine_weight_delta_mg INTEGER NOT NULL DEFAULT 0,
        source_type TEXT NOT NULL,
        source_id TEXT,
        reversal_of_id TEXT,
        override_reason TEXT,
        reason TEXT,
        notes TEXT,
        device_id TEXT,
        created_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, stock_item_id)
          REFERENCES stock_items(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, reversal_of_id)
          REFERENCES stock_movements(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE production_batches (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        batch_number TEXT NOT NULL,
        order_id TEXT,
        order_item_id TEXT,
        product_id TEXT NOT NULL,
        planned_qty INTEGER NOT NULL DEFAULT 0 CHECK (planned_qty >= 0),
        planned_gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (planned_gross_weight_mg >= 0),
        planned_touch_x100 INTEGER
          CHECK (planned_touch_x100 IS NULL OR (planned_touch_x100 >= 0 AND planned_touch_x100 <= 100000)),
        raw_material_source TEXT,
        production_date TEXT NOT NULL,
        expected_completion_date TEXT,
        status TEXT NOT NULL DEFAULT 'planned'
          CHECK (status IN ('planned', 'in_progress', 'completed', 'cancelled')),
        reconciliation_basis TEXT NOT NULL DEFAULT 'fine_weight'
          CHECK (reconciliation_basis IN ('gross_weight', 'fine_weight')),
        total_input_gross_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_input_gross_mg >= 0),
        total_input_fine_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_input_fine_mg >= 0),
        total_output_gross_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_output_gross_mg >= 0),
        total_output_fine_mg INTEGER NOT NULL DEFAULT 0 CHECK (total_output_fine_mg >= 0),
        recoverable_scrap_gross_mg INTEGER NOT NULL DEFAULT 0 CHECK (recoverable_scrap_gross_mg >= 0),
        recoverable_scrap_fine_mg INTEGER NOT NULL DEFAULT 0 CHECK (recoverable_scrap_fine_mg >= 0),
        process_loss_gross_mg INTEGER NOT NULL DEFAULT 0 CHECK (process_loss_gross_mg >= 0),
        process_loss_fine_mg INTEGER NOT NULL DEFAULT 0 CHECK (process_loss_fine_mg >= 0),
        other_adjustment_gross_mg INTEGER NOT NULL DEFAULT 0,
        other_adjustment_fine_mg INTEGER NOT NULL DEFAULT 0,
        adjustment_reason TEXT,
        unexplained_gross_diff_mg INTEGER NOT NULL DEFAULT 0,
        unexplained_fine_diff_mg INTEGER NOT NULL DEFAULT 0,
        responsible_person TEXT,
        notes TEXT,
        completed_at TEXT,
        completed_by TEXT REFERENCES profiles(id),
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
        UNIQUE (business_id, id),
        UNIQUE (business_id, batch_number),
        FOREIGN KEY (business_id, order_id)
          REFERENCES orders(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, order_item_id)
          REFERENCES order_items(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE production_inputs (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        batch_id TEXT NOT NULL,
        stock_item_id TEXT NOT NULL,
        material_bucket TEXT NOT NULL
          CHECK (material_bucket IN ('raw_silver', 'wip', 'recoverable_scrap')),
        gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
        touch_x100 INTEGER NOT NULL
          CHECK (touch_x100 >= 0 AND touch_x100 <= 100000),
        fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
        stock_movement_id TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, batch_id)
          REFERENCES production_batches(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, stock_item_id)
          REFERENCES stock_items(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, stock_movement_id)
          REFERENCES stock_movements(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE production_outputs (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        batch_id TEXT NOT NULL,
        product_id TEXT,
        output_type TEXT NOT NULL
          CHECK (output_type IN ('finished_goods', 'recoverable_scrap')),
        quantity INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
        gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
        touch_x100 INTEGER NOT NULL
          CHECK (touch_x100 >= 0 AND touch_x100 <= 100000),
        fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
        stock_movement_id TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        FOREIGN KEY (business_id, batch_id)
          REFERENCES production_batches(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, stock_movement_id)
          REFERENCES stock_movements(business_id, id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE TABLE packing_records (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        packing_number TEXT NOT NULL,
        batch_id TEXT NOT NULL,
        production_output_id TEXT NOT NULL,
        order_id TEXT,
        product_id TEXT NOT NULL,
        packed_date TEXT NOT NULL,
        packed_qty INTEGER NOT NULL DEFAULT 0 CHECK (packed_qty >= 0),
        packed_gross_weight_mg INTEGER NOT NULL DEFAULT 0 CHECK (packed_gross_weight_mg >= 0),
        packet_count INTEGER CHECK (packet_count IS NULL OR packet_count >= 0),
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending', 'in_progress', 'completed')),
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
        UNIQUE (business_id, packing_number),
        FOREIGN KEY (business_id, batch_id)
          REFERENCES production_batches(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, production_output_id)
          REFERENCES production_outputs(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, order_id)
          REFERENCES orders(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, product_id)
          REFERENCES products(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // Indexes
    await db.execute(
      'CREATE INDEX idx_stock_items_business_bucket ON stock_items (business_id, stock_bucket);',
    );
    await db.execute(
      'CREATE INDEX idx_stock_items_business_product ON stock_items (business_id, product_id);',
    );
    await db.execute(
      'CREATE INDEX idx_stock_movements_item_date ON stock_movements (business_id, stock_item_id, movement_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_stock_movements_bucket ON stock_movements (business_id, stock_bucket, movement_date DESC);',
    );
    await db.execute(
      'CREATE INDEX idx_production_batches_business_status ON production_batches (business_id, status);',
    );
    await db.execute(
      'CREATE INDEX idx_production_batches_business_order ON production_batches (business_id, order_id);',
    );
    await db.execute(
      'CREATE INDEX idx_production_inputs_batch ON production_inputs (business_id, batch_id);',
    );
    await db.execute(
      'CREATE INDEX idx_production_outputs_batch ON production_outputs (business_id, batch_id);',
    );
    await db.execute(
      'CREATE INDEX idx_packing_records_output ON packing_records (business_id, production_output_id);',
    );
    await db.execute(
      'CREATE INDEX idx_packing_records_batch ON packing_records (business_id, batch_id);',
    );

    // -------------------------------------------------------------------------
    // Append-only & immutability triggers
    // -------------------------------------------------------------------------
    await db.execute('''
      CREATE TRIGGER trg_stock_movements_no_delete
      BEFORE DELETE ON stock_movements
      BEGIN
        SELECT RAISE(ABORT, 'stock_movements is append-only; use adjustment or reversal entries');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_stock_movements_immutable
      BEFORE UPDATE ON stock_movements
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.stock_item_id IS NOT OLD.stock_item_id
        OR NEW.movement_date IS NOT OLD.movement_date
        OR NEW.stock_bucket IS NOT OLD.stock_bucket
        OR NEW.movement_type IS NOT OLD.movement_type
        OR NEW.product_id IS NOT OLD.product_id
        OR NEW.quantity_delta IS NOT OLD.quantity_delta
        OR NEW.gross_weight_delta_mg IS NOT OLD.gross_weight_delta_mg
        OR NEW.touch_x100 IS NOT OLD.touch_x100
        OR NEW.fine_weight_delta_mg IS NOT OLD.fine_weight_delta_mg
        OR NEW.source_type IS NOT OLD.source_type
        OR NEW.source_id IS NOT OLD.source_id
        OR NEW.reversal_of_id IS NOT OLD.reversal_of_id
        OR NEW.override_reason IS NOT OLD.override_reason
        OR NEW.reason IS NOT OLD.reason
        OR NEW.created_at IS NOT OLD.created_at
      BEGIN
        SELECT RAISE(ABORT, 'stock_movements business columns are immutable; only sync metadata may change');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_production_batches_no_delete
      BEFORE DELETE ON production_batches
      WHEN OLD.status IN ('completed', 'cancelled')
      BEGIN
        SELECT RAISE(ABORT, 'Completed or cancelled production batches cannot be deleted');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_production_batches_completed_immutable
      BEFORE UPDATE ON production_batches
      WHEN OLD.status IN ('completed', 'cancelled')
        AND (
          NEW.id IS NOT OLD.id
          OR NEW.business_id IS NOT OLD.business_id
          OR NEW.batch_number IS NOT OLD.batch_number
          OR NEW.product_id IS NOT OLD.product_id
          OR NEW.status IS NOT OLD.status
          OR NEW.total_input_gross_mg IS NOT OLD.total_input_gross_mg
          OR NEW.total_input_fine_mg IS NOT OLD.total_input_fine_mg
          OR NEW.total_output_gross_mg IS NOT OLD.total_output_gross_mg
          OR NEW.total_output_fine_mg IS NOT OLD.total_output_fine_mg
          OR NEW.recoverable_scrap_gross_mg IS NOT OLD.recoverable_scrap_gross_mg
          OR NEW.recoverable_scrap_fine_mg IS NOT OLD.recoverable_scrap_fine_mg
          OR NEW.process_loss_gross_mg IS NOT OLD.process_loss_gross_mg
          OR NEW.process_loss_fine_mg IS NOT OLD.process_loss_fine_mg
          OR NEW.other_adjustment_gross_mg IS NOT OLD.other_adjustment_gross_mg
          OR NEW.other_adjustment_fine_mg IS NOT OLD.other_adjustment_fine_mg
          OR NEW.adjustment_reason IS NOT OLD.adjustment_reason
          OR NEW.unexplained_gross_diff_mg IS NOT OLD.unexplained_gross_diff_mg
          OR NEW.unexplained_fine_diff_mg IS NOT OLD.unexplained_fine_diff_mg
          OR NEW.notes IS NOT OLD.notes
          OR NEW.completed_at IS NOT OLD.completed_at
        )
      BEGIN
        SELECT RAISE(ABORT, 'Completed production batch core records are immutable');
      END;
    ''');
  }
}
