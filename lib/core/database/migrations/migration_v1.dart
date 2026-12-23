import 'package:sqflite_common/sqlite_api.dart';

import 'migration.dart';

/// Phase 1 foundation schema (`v1`).
///
/// Implements the approved Phase 0 review corrections:
/// - Composite tenant-safe unique keys `(business_id, id)` and composite FKs.
/// - `document_sequences` as the sole source of truth for numbering (no `invoice_next_number`).
/// - Non-null `device_code` backed by `registered_devices` with stable device UUIDs.
/// - Append-only `audit_logs` triggers permitting ONLY `sync_status` and
///   `server_updated_at` updates.
/// - Confirmed defaults: `half_up` rounding, `invoice_total_rounding = 'none'`,
///   daily backup (`1` day) keeping last `7` successful backups.
final class MigrationV1 implements DatabaseMigration {
  const MigrationV1();

  @override
  int get version => 1;

  @override
  String get name => 'phase1_foundation';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS schema_migrations (
        version INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        applied_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE profiles (
        id TEXT PRIMARY KEY,
        auth_user_id TEXT UNIQUE,
        full_name TEXT NOT NULL,
        email TEXT,
        phone TEXT,
        is_local_only INTEGER NOT NULL DEFAULT 1 CHECK (is_local_only IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict'))
      );
    ''');

    await db.execute('''
      CREATE TABLE businesses (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        legal_name TEXT,
        address TEXT,
        city TEXT,
        state TEXT,
        pin_code TEXT,
        phone TEXT,
        alternate_phone TEXT,
        email TEXT,
        gstin TEXT,
        logo_path TEXT,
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
        deleted_at TEXT
      );
    ''');

    await db.execute('''
      CREATE TABLE business_members (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        profile_id TEXT NOT NULL REFERENCES profiles(id),
        role TEXT NOT NULL CHECK (role IN ('platform_admin', 'owner', 'manager', 'employee')),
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
        UNIQUE (business_id, profile_id)
      );
    ''');

    await db.execute('''
      CREATE TABLE business_settings (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL UNIQUE REFERENCES businesses(id),
        currency_code TEXT NOT NULL DEFAULT 'INR',
        default_weight_unit TEXT NOT NULL DEFAULT 'g' CHECK (default_weight_unit IN ('g', 'kg')),
        gst_enabled INTEGER NOT NULL DEFAULT 0 CHECK (gst_enabled IN (0, 1)),
        default_gst_rate_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_gst_rate_pct_x10000 >= 0),
        invoice_prefix TEXT NOT NULL DEFAULT 'INV',
        invoice_footer_terms TEXT,
        default_silver_markup_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_silver_markup_pct_x10000 >= 0),
        default_fine_deduction_pct_x10000 INTEGER NOT NULL DEFAULT 0 CHECK (default_fine_deduction_pct_x10000 >= 0),
        default_making_charge_method TEXT NOT NULL DEFAULT 'per_gram',
        default_wastage_method TEXT NOT NULL DEFAULT 'none',
        rounding_mode TEXT NOT NULL DEFAULT 'half_up'
          CHECK (rounding_mode IN ('half_up', 'half_even', 'floor', 'ceil')),
        invoice_total_rounding TEXT NOT NULL DEFAULT 'none'
          CHECK (invoice_total_rounding IN ('none', 'nearest_rupee')),
        default_payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (default_payment_terms_days >= 0),
        default_credit_limit_paise INTEGER CHECK (default_credit_limit_paise IS NULL OR default_credit_limit_paise >= 0),
        raw_material_tracking_enabled INTEGER NOT NULL DEFAULT 1 CHECK (raw_material_tracking_enabled IN (0, 1)),
        wip_tracking_enabled INTEGER NOT NULL DEFAULT 0 CHECK (wip_tracking_enabled IN (0, 1)),
        customer_specific_pricing_enabled INTEGER NOT NULL DEFAULT 0 CHECK (customer_specific_pricing_enabled IN (0, 1)),
        allow_negative_stock_override INTEGER NOT NULL DEFAULT 0 CHECK (allow_negative_stock_override IN (0, 1)),
        stale_rate_threshold_hours INTEGER NOT NULL DEFAULT 12 CHECK (stale_rate_threshold_hours > 0),
        auto_backup_enabled INTEGER NOT NULL DEFAULT 1 CHECK (auto_backup_enabled IN (0, 1)),
        auto_backup_frequency_days INTEGER NOT NULL DEFAULT 1 CHECK (auto_backup_frequency_days >= 1),
        backup_retention_count INTEGER NOT NULL DEFAULT 7 CHECK (backup_retention_count >= 1),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        row_version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id)
      );
    ''');

    await db.execute('''
      CREATE TABLE registered_devices (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        device_uuid TEXT NOT NULL,
        device_code TEXT NOT NULL
          CHECK (length(trim(device_code)) >= 1 AND device_code = upper(device_code)),
        device_name TEXT NOT NULL,
        platform TEXT NOT NULL CHECK (platform IN ('windows', 'android', 'other')),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        created_by TEXT REFERENCES profiles(id),
        updated_by TEXT REFERENCES profiles(id),
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, device_uuid),
        UNIQUE (business_id, device_code)
      );
    ''');

    await db.execute('''
      CREATE TABLE document_sequences (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        doc_type TEXT NOT NULL CHECK (doc_type IN (
          'invoice', 'order', 'batch', 'fine_receipt', 'payment', 'return', 'credit_note'
        )),
        fiscal_year TEXT NOT NULL DEFAULT '',
        device_code TEXT NOT NULL
          CHECK (length(trim(device_code)) >= 1 AND device_code = upper(device_code)),
        prefix TEXT NOT NULL,
        next_number INTEGER NOT NULL DEFAULT 1 CHECK (next_number >= 1),
        updated_at TEXT NOT NULL,
        server_updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id),
        UNIQUE (business_id, doc_type, fiscal_year, device_code),
        FOREIGN KEY (business_id, device_code)
          REFERENCES registered_devices(business_id, device_code)
      );
    ''');

    await db.execute('''
      CREATE TABLE sync_outbox (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL CHECK (operation IN ('insert', 'update', 'soft_delete', 'rpc')),
        payload_json TEXT NOT NULL,
        idempotency_key TEXT NOT NULL UNIQUE,
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending', 'in_flight', 'synced', 'failed', 'conflict')),
        attempt_count INTEGER NOT NULL DEFAULT 0,
        next_retry_at TEXT,
        last_error TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE sync_conflicts (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        local_payload_json TEXT NOT NULL,
        remote_payload_json TEXT NOT NULL,
        conflict_reason TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'open'
          CHECK (status IN ('open', 'resolved_local', 'resolved_remote', 'resolved_manual')),
        resolution_note TEXT,
        resolved_by TEXT REFERENCES profiles(id),
        resolved_at TEXT,
        created_at TEXT NOT NULL,
        UNIQUE (business_id, id)
      );
    ''');

    await db.execute('''
      CREATE TABLE audit_logs (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL REFERENCES businesses(id),
        actor_profile_id TEXT REFERENCES profiles(id),
        device_id TEXT,
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        before_json TEXT,
        after_json TEXT,
        reason TEXT,
        created_at TEXT NOT NULL,
        server_updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
          CHECK (sync_status IN ('pending', 'syncing', 'synced', 'failed', 'conflict')),
        UNIQUE (business_id, id)
      );
    ''');

    // Indexes
    await db.execute(
      'CREATE INDEX idx_business_members_business_profile ON business_members (business_id, profile_id);',
    );
    await db.execute(
      'CREATE INDEX idx_business_members_profile ON business_members (profile_id);',
    );
    await db.execute(
      'CREATE INDEX idx_registered_devices_business ON registered_devices (business_id, is_active);',
    );
    await db.execute(
      'CREATE INDEX idx_document_sequences_business ON document_sequences (business_id, doc_type);',
    );
    await db.execute(
      'CREATE INDEX idx_sync_outbox_business_status_retry ON sync_outbox (business_id, status, next_retry_at);',
    );
    await db.execute(
      'CREATE INDEX idx_sync_conflicts_business_status ON sync_conflicts (business_id, status);',
    );
    await db.execute(
      'CREATE INDEX idx_audit_logs_business_entity ON audit_logs (business_id, entity_type, entity_id);',
    );

    // Append-only triggers for audit_logs (sync metadata remains updatable)
    await db.execute('''
      CREATE TRIGGER trg_audit_logs_no_delete
      BEFORE DELETE ON audit_logs
      BEGIN
        SELECT RAISE(ABORT, 'audit_logs is append-only');
      END;
    ''');

    await db.execute('''
      CREATE TRIGGER trg_audit_logs_immutable
      BEFORE UPDATE ON audit_logs
      WHEN NEW.id IS NOT OLD.id
        OR NEW.business_id IS NOT OLD.business_id
        OR NEW.actor_profile_id IS NOT OLD.actor_profile_id
        OR NEW.device_id IS NOT OLD.device_id
        OR NEW.action IS NOT OLD.action
        OR NEW.entity_type IS NOT OLD.entity_type
        OR NEW.entity_id IS NOT OLD.entity_id
        OR NEW.before_json IS NOT OLD.before_json
        OR NEW.after_json IS NOT OLD.after_json
        OR NEW.reason IS NOT OLD.reason
        OR NEW.created_at IS NOT OLD.created_at
      BEGIN
        SELECT RAISE(ABORT, 'audit_logs business columns are immutable; only sync metadata may change');
      END;
    ''');
  }
}
