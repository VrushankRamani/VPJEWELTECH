/// Tracks local persistence and optional cloud synchronization state.
///
/// A record must never be marked [synced] until the cloud server explicitly
/// confirms persistence.
enum SyncStatus {
  localOnly('local_only', 'Local only'),
  pending('pending', 'Pending sync'),
  synced('synced', 'Synced'),
  failed('failed', 'Sync failed'),
  conflict('conflict', 'Conflict');

  const SyncStatus(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static SyncStatus fromDb(String? raw) {
    return SyncStatus.values.firstWhere(
      (s) => s.dbValue == raw,
      orElse: () => SyncStatus.pending,
    );
  }
}
