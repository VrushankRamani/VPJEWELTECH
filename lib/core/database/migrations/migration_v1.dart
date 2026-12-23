import 'package:sqflite/sqflite.dart';

import '../database_migration.dart';

/// Migration v1 — Phase 1 foundation tables.
///
/// Includes multi-business isolation, local owner/role membership, synced
/// business settings (intentionally excluding device-local
/// `device_series_code`), unsynced device-local `app_settings`, append-only
/// `audit_logs`, `sync_outbox`, and `sync_conflicts`.
class MigrationV1 implements DatabaseMigration {
  const MigrationV1();

  @override
  int get version => 1;

  @override
  String get description => 'Create Phase 1 foundation tables';

  @override
  Future<void> up(DatabaseExecutor db) async {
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
        email TEXT,
        gstin TEXT,
        logo_path TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1)
      );
    ''');

    await db.execute('''
      CREATE TABLE profiles (
        id TEXT PRIMARY KEY,
        full_name TEXT NOT NULL,
        email TEXT,
        phone TEXT,
        is_local_only INTEGER NOT NULL DEFAULT 1 CHECK (is_local_only IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'local_only',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1)
      );
    ''');

    await db.execute('''
      CREATE TABLE business_members (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        profile_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('owner', 'manager', 'employee')),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        UNIQUE (business_id, profile_id),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT,
        FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_business_members_business
        ON business_members(business_id, is_active);
    ''');

    await db.execute('''
      CREATE INDEX idx_business_members_profile
        ON business_members(profile_id, is_active);
    ''');

    // Synced business settings. Note: device_series_code is intentionally
    // stored in device-local app_settings (unsynced) so syncing settings
    // across devices cannot overwrite another device's invoice prefix.
    await db.execute('''
      CREATE TABLE business_settings (
        business_id TEXT PRIMARY KEY,
        currency_code TEXT NOT NULL DEFAULT 'INR',
        default_weight_unit TEXT NOT NULL DEFAULT 'g' CHECK (default_weight_unit IN ('g', 'kg')),
        enable_gst INTEGER NOT NULL DEFAULT 1 CHECK (enable_gst IN (0, 1)),
        default_gst_bps INTEGER NOT NULL DEFAULT 300 CHECK (default_gst_bps >= 0 AND default_gst_bps <= 10000),
        gst_mode TEXT NOT NULL DEFAULT 'configurable' CHECK (gst_mode IN ('intra_state', 'inter_state', 'configurable')),
        invoice_prefix TEXT NOT NULL DEFAULT 'INV',
        order_prefix TEXT NOT NULL DEFAULT 'ORD',
        batch_prefix TEXT NOT NULL DEFAULT 'BAT',
        receipt_prefix TEXT NOT NULL DEFAULT 'FSD',
        default_markup_bps INTEGER NOT NULL DEFAULT 0 CHECK (default_markup_bps >= 0 AND default_markup_bps <= 10000),
        default_deduction_bps INTEGER NOT NULL DEFAULT 0 CHECK (default_deduction_bps >= 0 AND default_deduction_bps <= 10000),
        default_making_charge_mode TEXT NOT NULL DEFAULT 'per_gram',
        default_making_charge_paise INTEGER NOT NULL DEFAULT 0 CHECK (default_making_charge_paise >= 0),
        default_wastage_bps INTEGER NOT NULL DEFAULT 0 CHECK (default_wastage_bps >= 0 AND default_wastage_bps <= 10000),
        rounding_policy TEXT NOT NULL DEFAULT 'half_up' CHECK (rounding_policy IN ('half_up', 'half_even', 'floor', 'ceil')),
        default_payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (default_payment_terms_days >= 0),
        enable_raw_material_tracking INTEGER NOT NULL DEFAULT 1 CHECK (enable_raw_material_tracking IN (0, 1)),
        enable_wip_tracking INTEGER NOT NULL DEFAULT 0 CHECK (enable_wip_tracking IN (0, 1)),
        allow_negative_stock_override INTEGER NOT NULL DEFAULT 0 CHECK (allow_negative_stock_override IN (0, 1)),
        enable_customer_specific_rates INTEGER NOT NULL DEFAULT 0 CHECK (enable_customer_specific_rates IN (0, 1)),
        bill_footer_terms TEXT,
        stale_rate_threshold_minutes INTEGER NOT NULL DEFAULT 1440 CHECK (stale_rate_threshold_minutes > 0),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        created_by TEXT,
        updated_by TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    // Device-local, unsynced configuration (active_business_id,
    // device_series_code, last_successful_sync_at, pull_cursor, theme_mode).
    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE audit_logs (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        actor_profile_id TEXT,
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        before_json TEXT,
        after_json TEXT,
        reason TEXT,
        device_code TEXT,
        created_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_audit_logs_business_created
        ON audit_logs(business_id, created_at DESC);
    ''');

    await db.execute('''
      CREATE TABLE sync_outbox (
        id TEXT PRIMARY KEY,
        sequence_no INTEGER NOT NULL,
        business_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL CHECK (operation IN ('insert', 'update', 'rpc')),
        payload_json TEXT NOT NULL,
        idempotency_key TEXT NOT NULL UNIQUE,
        status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'in_flight', 'synced', 'failed', 'conflict')),
        retry_count INTEGER NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
        next_retry_at TEXT,
        last_error TEXT,
        created_at TEXT NOT NULL,
        synced_at TEXT,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_sync_outbox_pending
        ON sync_outbox(status, sequence_no ASC);
    ''');

    await db.execute('''
      CREATE TABLE sync_conflicts (
        id TEXT PRIMARY KEY,
        business_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        local_payload_json TEXT NOT NULL,
        server_payload_json TEXT NOT NULL,
        conflict_reason TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved_local', 'resolved_server', 'resolved_manual')),
        resolved_by TEXT,
        resolved_at TEXT,
        resolution_notes TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE RESTRICT
      );
    ''');

    await db.execute('''
      CREATE INDEX idx_sync_conflicts_business_status
        ON sync_conflicts(business_id, status);
    ''');
  }
}
