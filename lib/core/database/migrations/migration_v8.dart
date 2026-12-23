import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Forward-only schema migration (`v8`): Phase 7 Cloud Sync Reliability.
///
/// Extends the existing `sync_outbox` (from `MigrationV1`) without creating
/// a competing outbox, and adds `sync_cursors` for tie-breaker incremental
/// cloud-to-local downloads. Never modifies `MigrationV1`–`MigrationV7`.
final class MigrationV8 implements DatabaseMigration {
  const MigrationV8();

  @override
  int get version => 8;

  @override
  String get name => 'phase7_sync_metadata_and_cursors';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      ALTER TABLE sync_outbox
      ADD COLUMN schema_version INTEGER NOT NULL DEFAULT 8;
    ''');
    await db.execute('''
      ALTER TABLE sync_outbox
      ADD COLUMN error_kind TEXT
        CHECK (error_kind IS NULL OR error_kind IN ('temporary', 'permanent', 'conflict'));
    ''');
    await db.execute('''
      ALTER TABLE sync_outbox
      ADD COLUMN base_row_version INTEGER NOT NULL DEFAULT 1;
    ''');

    await db.execute('''
      CREATE TABLE sync_cursors (
        business_id TEXT NOT NULL REFERENCES businesses(id),
        entity_type TEXT NOT NULL,
        last_server_updated_at TEXT NOT NULL,
        last_entity_id TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (business_id, entity_type)
      );
    ''');

    await db.execute(
      'CREATE INDEX idx_sync_outbox_status_kind ON sync_outbox (business_id, status, error_kind);',
    );
  }
}
