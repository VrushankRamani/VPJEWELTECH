import 'dart:convert';

/// Outcome returned by a [SyncTransport] for a single outbox mutation.
enum SyncMutationOutcome { synced, duplicateIgnored, conflict, failed }

/// Typed representation of a row from the device-local `sync_outbox` table.
class SyncOutboxItem {
  const SyncOutboxItem({
    required this.id,
    required this.sequenceNo,
    required this.businessId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payloadJson,
    required this.idempotencyKey,
    required this.status,
    required this.retryCount,
    this.nextRetryAt,
    this.lastError,
    required this.createdAt,
    this.syncedAt,
  });

  final String id;
  final int sequenceNo;
  final String businessId;
  final String entityType;
  final String entityId;
  final String operation;
  final String payloadJson;
  final String idempotencyKey;
  final String status;
  final int retryCount;
  final String? nextRetryAt;
  final String? lastError;
  final String createdAt;
  final String? syncedAt;

  Map<String, Object?> get payload =>
      (jsonDecode(payloadJson) as Map<String, dynamic>).cast<String, Object?>();

  factory SyncOutboxItem.fromMap(Map<String, Object?> map) => SyncOutboxItem(
    id: map['id']! as String,
    sequenceNo: map['sequence_no'] as int? ?? 0,
    businessId: map['business_id']! as String,
    entityType: map['entity_type']! as String,
    entityId: map['entity_id']! as String,
    operation: map['operation']! as String,
    payloadJson: map['payload_json']! as String,
    idempotencyKey: map['idempotency_key']! as String,
    status: map['status']! as String,
    retryCount: map['retry_count'] as int? ?? 0,
    nextRetryAt: map['next_retry_at'] as String?,
    lastError: map['last_error'] as String?,
    createdAt: map['created_at']! as String,
    syncedAt: map['synced_at'] as String?,
  );
}

/// Result of pushing a single [SyncOutboxItem] to the remote backend.
class SyncPushResult {
  const SyncPushResult._({
    required this.outcome,
    this.errorMessage,
    this.conflictReason,
    this.serverPayload,
  });

  const SyncPushResult.synced() : this._(outcome: SyncMutationOutcome.synced);

  const SyncPushResult.duplicateIgnored()
    : this._(outcome: SyncMutationOutcome.duplicateIgnored);

  const SyncPushResult.conflict({
    required String reason,
    required Map<String, Object?> serverPayload,
  }) : this._(
         outcome: SyncMutationOutcome.conflict,
         conflictReason: reason,
         serverPayload: serverPayload,
       );

  const SyncPushResult.failed(String message)
    : this._(outcome: SyncMutationOutcome.failed, errorMessage: message);

  final SyncMutationOutcome outcome;
  final String? errorMessage;
  final String? conflictReason;
  final Map<String, Object?>? serverPayload;
}

/// A remote row fetched during the pull phase.
class SyncPullRecord {
  const SyncPullRecord({
    required this.entityType,
    required this.entityId,
    required this.payload,
    required this.serverUpdatedAt,
  });

  final String entityType;
  final String entityId;
  final Map<String, Object?> payload;
  final String serverUpdatedAt;
}

/// Typed representation of a row from `sync_conflicts`.
class SyncConflictRecord {
  const SyncConflictRecord({
    required this.id,
    required this.businessId,
    required this.entityType,
    required this.entityId,
    required this.localPayloadJson,
    required this.serverPayloadJson,
    required this.conflictReason,
    required this.status,
    this.resolvedBy,
    this.resolvedAt,
    this.resolutionNotes,
    required this.createdAt,
  });

  final String id;
  final String businessId;
  final String entityType;
  final String entityId;
  final String localPayloadJson;
  final String serverPayloadJson;
  final String conflictReason;
  final String status;
  final String? resolvedBy;
  final String? resolvedAt;
  final String? resolutionNotes;
  final String createdAt;

  bool get isOpen => status == 'open';

  Map<String, Object?> get localPayload =>
      (jsonDecode(localPayloadJson) as Map<String, dynamic>)
          .cast<String, Object?>();

  Map<String, Object?> get serverPayload =>
      (jsonDecode(serverPayloadJson) as Map<String, dynamic>)
          .cast<String, Object?>();

  factory SyncConflictRecord.fromMap(Map<String, Object?> map) =>
      SyncConflictRecord(
        id: map['id']! as String,
        businessId: map['business_id']! as String,
        entityType: map['entity_type']! as String,
        entityId: map['entity_id']! as String,
        localPayloadJson: map['local_payload_json']! as String,
        serverPayloadJson: map['server_payload_json']! as String,
        conflictReason: map['conflict_reason']! as String,
        status: map['status']! as String,
        resolvedBy: map['resolved_by'] as String?,
        resolvedAt: map['resolved_at'] as String?,
        resolutionNotes: map['resolution_notes'] as String?,
        createdAt: map['created_at']! as String,
      );
}

/// Summary returned after a single sync cycle.
class SyncRunReport {
  const SyncRunReport({
    required this.probed,
    this.pushedCount = 0,
    this.duplicateCount = 0,
    this.pulledCount = 0,
    this.conflictCount = 0,
    this.failedCount = 0,
    this.errorMessage,
    required this.completedAt,
  });

  final bool probed;
  final int pushedCount;
  final int duplicateCount;
  final int pulledCount;
  final int conflictCount;
  final int failedCount;
  final String? errorMessage;
  final String completedAt;

  bool get hasErrors => !probed || failedCount > 0 || errorMessage != null;
}

/// Abstract transport used by [SyncEngine] so cloud sync stays testable
/// without a live Supabase server.
abstract class SyncTransport {
  /// Executes a real lightweight backend health probe. Never rely on
  /// `connectivity_plus` alone (`OFF-05`).
  Future<bool> probeBackend();

  /// Pushes a single outbox mutation with its `idempotencyKey`.
  Future<SyncPushResult> pushMutation(SyncOutboxItem item);

  /// Pulls records for [businessId] and [entityType] updated strictly after
  /// [sinceIso] (or all records when [sinceIso] is null).
  Future<List<SyncPullRecord>> pullChanges({
    required String businessId,
    required String entityType,
    String? sinceIso,
  });
}
