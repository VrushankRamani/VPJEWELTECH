/// Well-known keys for the device-local (unsynced) `app_settings` table.
class AppSettingsKeys {
  AppSettingsKeys._();

  static const String activeBusinessId = 'active_business_id';
  static const String localOwnerProfileId = 'local_owner_profile_id';

  /// Device-scoped series code used for collision-free offline numbering
  /// (e.g., `D1`, `D2`). Intentionally stored here instead of synced
  /// `business_settings` (`BILL-08`).
  static const String deviceSeriesCode = 'device_series_code';

  static const String lastSuccessfulSyncAt = 'last_successful_sync_at';
  static const String pullCursor = 'pull_cursor';

  // Phase 8 device-local automatic backup settings (unsynced).
  static const String autoBackupEnabled = 'auto_backup_enabled';
  static const String autoBackupIntervalDays = 'auto_backup_interval_days';
  static const String autoBackupRetentionCount = 'auto_backup_retention_count';
  static const String lastAutoBackupAt = 'last_auto_backup_at';

  // Device-local offline PIN lock (unsynced, salted iterated SHA-256 hash).
  static const String localPinEnabled = 'local_pin_enabled';
  static const String localPinHash = 'local_pin_hash';
  static const String localPinSalt = 'local_pin_salt';
}
