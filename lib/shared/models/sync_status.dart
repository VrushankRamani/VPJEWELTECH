/// Synchronization state stored on locally persisted records.
///
/// Rule 14: A record must never be marked [synced] until the server explicitly
/// acknowledges success.
enum SyncStatus {
  pending('pending', 'Pending'),
  syncing('syncing', 'Syncing'),
  synced('synced', 'Synced'),
  failed('failed', 'Failed'),
  conflict('conflict', 'Conflict');

  const SyncStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static SyncStatus fromDbValue(String? value) {
    return SyncStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => SyncStatus.pending,
    );
  }
}
