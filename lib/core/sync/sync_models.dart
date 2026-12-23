import 'package:flutter/foundation.dart';

enum SyncErrorKind {
  temporary('temporary'),
  permanent('permanent'),
  conflict('conflict');

  const SyncErrorKind(this.dbValue);
  final String dbValue;

  static SyncErrorKind? fromDbValue(String? value) {
    if (value == null) return null;
    for (final k in SyncErrorKind.values) {
      if (k.dbValue == value) return k;
    }
    return null;
  }
}

/// Entity types eligible for safe conflict-aware overwrite on pull.
const Set<String> mutableSyncEntities = {
  'customers',
  'product_categories',
  'products',
  'business_settings',
};

/// Immutable financial/ledger/audit records — NEVER silently overwritten.
const Set<String> immutableSyncEntities = {
  'ledger_entries',
  'stock_movements',
  'fine_silver_movements',
  'payment_allocations',
  'audit_logs',
  'order_status_history',
  'credit_notes',
  'credit_note_items',
  'silver_rates',
  'rate_locks',
  'fine_silver_deposits',
  'invoices',
  'invoice_items',
  'payments',
};

/// Parent-before-child upload ordering so dependencies arrive before children.
const List<String> syncEntityOrder = [
  'businesses',
  'business_settings',
  'customers',
  'product_categories',
  'products',
  'silver_rates',
  'rate_locks',
  'orders',
  'order_items',
  'stock_items',
  'production_batches',
  'packing_records',
  'invoices',
  'payments',
  'credit_notes',
  'sales_returns',
  'fine_silver_deposits',
  'fine_silver_movements',
  'ledger_entries',
  'stock_movements',
  'audit_logs',
];

@immutable
final class OutboxEventRecord {
  const OutboxEventRecord({
    required this.id,
    required this.businessId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payloadJson,
    required this.idempotencyKey,
    required this.status,
    required this.attemptCount,
    this.nextRetryAt,
    this.lastError,
    this.errorKind,
    this.baseRowVersion = 1,
    required this.createdAt,
  });

  final String id;
  final String businessId;
  final String entityType;
  final String entityId;
  final String operation;
  final String payloadJson;
  final String idempotencyKey;
  final String status;
  final int attemptCount;
  final String? nextRetryAt;
  final String? lastError;
  final SyncErrorKind? errorKind;
  final int baseRowVersion;
  final String createdAt;

  factory OutboxEventRecord.fromMap(Map<String, Object?> map) {
    return OutboxEventRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      entityType: map['entity_type']! as String,
      entityId: map['entity_id']! as String,
      operation: map['operation']! as String,
      payloadJson: map['payload_json']! as String,
      idempotencyKey: map['idempotency_key']! as String,
      status: map['status']! as String,
      attemptCount: (map['attempt_count'] as int?) ?? 0,
      nextRetryAt: map['next_retry_at'] as String?,
      lastError: map['last_error'] as String?,
      errorKind: SyncErrorKind.fromDbValue(map['error_kind'] as String?),
      baseRowVersion: (map['base_row_version'] as int?) ?? 1,
      createdAt: map['created_at']! as String,
    );
  }
}

@immutable
final class SyncConflictRecord {
  const SyncConflictRecord({
    required this.id,
    required this.businessId,
    required this.entityType,
    required this.entityId,
    required this.localPayloadJson,
    required this.remotePayloadJson,
    required this.conflictReason,
    required this.status,
    this.resolutionNote,
    required this.createdAt,
  });

  final String id;
  final String businessId;
  final String entityType;
  final String entityId;
  final String localPayloadJson;
  final String remotePayloadJson;
  final String conflictReason;
  final String status;
  final String? resolutionNote;
  final String createdAt;

  bool get isImmutableEntity => immutableSyncEntities.contains(entityType);

  factory SyncConflictRecord.fromMap(Map<String, Object?> map) {
    return SyncConflictRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      entityType: map['entity_type']! as String,
      entityId: map['entity_id']! as String,
      localPayloadJson: map['local_payload_json']! as String,
      remotePayloadJson: map['remote_payload_json']! as String,
      conflictReason: map['conflict_reason']! as String,
      status: map['status']! as String,
      resolutionNote: map['resolution_note'] as String?,
      createdAt: map['created_at']! as String,
    );
  }
}

@immutable
final class SyncPushResult {
  const SyncPushResult({
    required this.outcome,
    this.serverUpdatedAt,
    this.conflictReason,
    this.remotePayload,
    this.errorMessage,
    this.errorKind,
  });

  /// `'synced' | 'duplicate_ack' | 'conflict' | 'failed'`
  final String outcome;
  final String? serverUpdatedAt;
  final String? conflictReason;
  final Map<String, Object?>? remotePayload;
  final String? errorMessage;
  final SyncErrorKind? errorKind;
}

@immutable
final class SyncPulledRecord {
  const SyncPulledRecord({
    required this.entityId,
    required this.payload,
    required this.rowVersion,
    required this.serverUpdatedAt,
  });

  final String entityId;
  final Map<String, Object?> payload;
  final int rowVersion;
  final String serverUpdatedAt;
}

@immutable
final class SyncRunSummary {
  const SyncRunSummary({
    required this.uploadedCount,
    required this.downloadedCount,
    required this.conflictCount,
    required this.failedCount,
    required this.message,
  });

  final int uploadedCount;
  final int downloadedCount;
  final int conflictCount;
  final int failedCount;
  final String message;
}

@immutable
final class SyncStatusSnapshot {
  const SyncStatusSnapshot({
    required this.isCloudConfigured,
    required this.pendingCount,
    required this.failedCount,
    required this.conflictCount,
    this.lastSuccessfulSyncAt,
  });

  final bool isCloudConfigured;
  final int pendingCount;
  final int failedCount;
  final int conflictCount;
  final String? lastSuccessfulSyncAt;
}
