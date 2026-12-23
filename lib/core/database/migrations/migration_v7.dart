import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Forward-only schema migration (`v7`):
/// Enables selecting **customer-owned fine silver deposit lots** directly as
/// inputs in manufacturing batches while strictly preserving ownership separation.
///
/// Never modifies `MigrationV1`–`MigrationV6`.
/// Database-layer CHECK constraint enforces that each `production_inputs` row
/// references EITHER a business-owned `stock_item_id` OR a `customer_owned`
/// `fine_silver_deposit_id` — never both and never mixed.
final class MigrationV7 implements DatabaseMigration {
  const MigrationV7();

  @override
  int get version => 7;

  @override
  String get name => 'phase6_customer_metal_batch_inputs';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE production_inputs_v7 (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        batch_id TEXT NOT NULL,
        ownership_source TEXT NOT NULL DEFAULT 'business_owned'
          CHECK (ownership_source IN ('business_owned', 'customer_owned')),
        stock_item_id TEXT,
        fine_silver_deposit_id TEXT,
        material_bucket TEXT NOT NULL
          CHECK (material_bucket IN ('raw_silver', 'wip', 'recoverable_scrap', 'customer_fine_silver')),
        gross_weight_mg INTEGER NOT NULL CHECK (gross_weight_mg > 0),
        touch_x100 INTEGER NOT NULL
          CHECK (touch_x100 >= 0 AND touch_x100 <= 100000),
        fine_weight_mg INTEGER NOT NULL CHECK (fine_weight_mg >= 0),
        stock_movement_id TEXT,
        fine_silver_movement_id TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        CHECK (
          (ownership_source = 'business_owned' AND stock_item_id IS NOT NULL AND fine_silver_deposit_id IS NULL)
          OR (ownership_source = 'customer_owned' AND fine_silver_deposit_id IS NOT NULL AND stock_item_id IS NULL)
        ),
        FOREIGN KEY (business_id, batch_id)
          REFERENCES production_batches(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, stock_item_id)
          REFERENCES stock_items(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, stock_movement_id)
          REFERENCES stock_movements(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, fine_silver_deposit_id)
          REFERENCES fine_silver_deposits(business_id, id) ON DELETE RESTRICT,
        FOREIGN KEY (business_id, fine_silver_movement_id)
          REFERENCES fine_silver_movements(business_id, id) ON DELETE RESTRICT
      );
    ''');

    // Preserve all existing business-owned batch inputs intact.
    await db.execute('''
      INSERT INTO production_inputs_v7 (
        id, business_id, batch_id, ownership_source, stock_item_id,
        fine_silver_deposit_id, material_bucket, gross_weight_mg,
        touch_x100, fine_weight_mg, stock_movement_id, fine_silver_movement_id,
        notes, created_at, updated_at, server_updated_at, created_by,
        updated_by, sync_status
      )
      SELECT
        id, business_id, batch_id, 'business_owned', stock_item_id,
        NULL, material_bucket, gross_weight_mg,
        touch_x100, fine_weight_mg, stock_movement_id, NULL,
        notes, created_at, updated_at, server_updated_at, created_by,
        updated_by, sync_status
      FROM production_inputs;
    ''');

    await db.execute('DROP TABLE production_inputs;');
    await db.execute(
      'ALTER TABLE production_inputs_v7 RENAME TO production_inputs;',
    );
    await db.execute(
      'CREATE INDEX idx_production_inputs_batch ON production_inputs (business_id, batch_id);',
    );
    await db.execute(
      'CREATE INDEX idx_production_inputs_fine_deposit ON production_inputs (business_id, fine_silver_deposit_id);',
    );
  }
}
