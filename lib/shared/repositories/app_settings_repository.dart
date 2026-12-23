/// Device-local key-value preferences stored in SQLite `app_settings`.
abstract interface class AppSettingsRepository {
  static const String keyDeviceId = 'device_id';
  static const String keyActiveBusinessId = 'active_business_id';
  static const String keyActiveProfileId = 'active_profile_id';
  static const String keyLastSuccessfulSyncAt = 'last_successful_sync_at';
  static const String keyAutoBackupEnabled = 'auto_backup_enabled';
  static const String keyAutoBackupFrequencyDays = 'auto_backup_frequency_days';
  static const String keyBackupRetentionCount = 'backup_retention_count';
  static const String keyLastAutoBackupAt = 'last_auto_backup_at';
  static const String keyLastAutoBackupStatus = 'last_auto_backup_status';

  Future<String?> getValue(String key);
  Future<void> setValue(String key, String value);
  Future<String> getOrCreateDeviceId();
}
