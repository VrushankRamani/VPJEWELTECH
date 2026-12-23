import 'sync_status.dart';

/// User profile (local owner profile in offline mode; linked to `auth.users`
/// in Phase 7 cloud mode).
class UserProfile {
  const UserProfile({
    required this.id,
    required this.fullName,
    this.email,
    this.phone,
    this.isLocalOnly = true,
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = SyncStatus.localOnly,
    this.version = 1,
  });

  final String id;
  final String fullName;
  final String? email;
  final String? phone;
  final bool isLocalOnly;
  final String createdAt;
  final String updatedAt;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> toMap() => {
    'id': id,
    'full_name': fullName,
    'email': email,
    'phone': phone,
    'is_local_only': isLocalOnly ? 1 : 0,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory UserProfile.fromMap(Map<String, Object?> map) => UserProfile(
    id: map['id']! as String,
    fullName: map['full_name']! as String,
    email: map['email'] as String?,
    phone: map['phone'] as String?,
    isLocalOnly: (map['is_local_only'] as int? ?? 1) == 1,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

/// Summary of local cloud-sync queue health (used by the shell status bar).
class SyncHealthSummary {
  const SyncHealthSummary({
    this.pendingCount = 0,
    this.failedCount = 0,
    this.conflictCount = 0,
    this.lastSuccessfulSyncAt,
  });

  final int pendingCount;
  final int failedCount;
  final int conflictCount;
  final String? lastSuccessfulSyncAt;

  bool get hasIssues => failedCount > 0 || conflictCount > 0;
}
