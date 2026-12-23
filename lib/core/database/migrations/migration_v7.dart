import 'package:sqflite/sqflite.dart';

import '../database_migration.dart';

/// Migration v7 — Phase 7 local sync metadata.
///
/// Adds device-local `sync_cursors` (per-business pull cursor + server
/// timestamp) and `idx_sync_outbox_business_status` to keep push/pull strictly
/// scoped by `business_id` (`SEC-05`).
///
/// Preserves all Phase 1–6 tables and data untouched.
class MigrationV7 implements DatabaseMigration {
  const MigrationV7();

  @override
  int get version => 7;

  @override
  String get description =>
      'Add device-local sync_cursors table and business-scoped outbox index';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_cursors (
        business_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        last_server_updated_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (business_id, entity_type),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_sync_outbox_business_status
        ON sync_outbox(business_id, status, sequence_no ASC);
    ''');
  }
}
