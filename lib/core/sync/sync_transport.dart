import 'package:supabase_flutter/supabase_flutter.dart';

import 'sync_models.dart';

/// Abstract cloud transport so automated tests can inject a deterministic mock
/// without connecting to the internet or claiming real cloud testing.
abstract interface class SyncTransport {
  bool get isAvailable;

  Future<SyncPushResult> pushOperation({
    required OutboxEventRecord event,
    required Map<String, Object?> payload,
  });

  Future<List<SyncPulledRecord>> pullChanges({
    required String businessId,
    required String entityType,
    required String afterServerUpdatedAt,
    required String afterEntityId,
    int limit = 100,
  });
}

/// Safe offline-only fallback transport when Supabase is not configured.
final class NoopSyncTransport implements SyncTransport {
  const NoopSyncTransport();

  @override
  bool get isAvailable => false;

  @override
  Future<SyncPushResult> pushOperation({
    required OutboxEventRecord event,
    required Map<String, Object?> payload,
  }) async {
    return const SyncPushResult(
      outcome: 'failed',
      errorKind: SyncErrorKind.temporary,
      errorMessage: 'Cloud sync is not configured (Local-Only Mode).',
    );
  }

  @override
  Future<List<SyncPulledRecord>> pullChanges({
    required String businessId,
    required String entityType,
    required String afterServerUpdatedAt,
    required String afterEntityId,
    int limit = 100,
  }) async => const [];
}

/// Production Supabase RPC transport calling `apply_sync_operation` &
/// `pull_sync_changes` (enforced server-side by RLS + idempotency table).
final class SupabaseSyncTransport implements SyncTransport {
  SupabaseSyncTransport(this._client);
  final SupabaseClient _client;

  @override
  bool get isAvailable => _client.auth.currentUser != null;

  @override
  Future<SyncPushResult> pushOperation({
    required OutboxEventRecord event,
    required Map<String, Object?> payload,
  }) async {
    try {
      final raw = await _client.rpc(
        'apply_sync_operation',
        params: {
          'p_idempotency_key': event.idempotencyKey,
          'p_business_id': event.businessId,
          'p_entity_type': event.entityType,
          'p_entity_id': event.entityId,
          'p_operation': event.operation,
          'p_payload': payload,
          'p_base_row_version': event.baseRowVersion,
        },
      );
      final map = Map<String, Object?>.from(raw as Map);
      final status = map['status'] as String? ?? 'failed';
      if (status == 'conflict') {
        final remote = map['remote_payload'];
        return SyncPushResult(
          outcome: 'conflict',
          conflictReason:
              map['conflict_reason'] as String? ?? 'Version conflict detected.',
          remotePayload: remote is Map
              ? Map<String, Object?>.from(remote)
              : null,
          serverUpdatedAt: map['server_updated_at'] as String?,
          errorKind: SyncErrorKind.conflict,
        );
      }
      return SyncPushResult(
        outcome: status,
        serverUpdatedAt: map['server_updated_at'] as String?,
      );
    } on PostgrestException catch (e) {
      final isAuthOrValidation =
          e.code == '42501' || e.code == '22P02' || e.code == '23503';
      return SyncPushResult(
        outcome: 'failed',
        errorKind: isAuthOrValidation
            ? SyncErrorKind.permanent
            : SyncErrorKind.temporary,
        errorMessage: e.message,
      );
    } catch (e) {
      return SyncPushResult(
        outcome: 'failed',
        errorKind: SyncErrorKind.temporary,
        errorMessage: 'Network or server temporarily unavailable: $e',
      );
    }
  }

  @override
  Future<List<SyncPulledRecord>> pullChanges({
    required String businessId,
    required String entityType,
    required String afterServerUpdatedAt,
    required String afterEntityId,
    int limit = 100,
  }) async {
    final rows = await _client.rpc(
      'pull_sync_changes',
      params: {
        'p_business_id': businessId,
        'p_entity_type': entityType,
        'p_after_ts': afterServerUpdatedAt,
        'p_after_id': afterEntityId,
        'p_limit': limit,
      },
    );
    final list = rows as List<dynamic>;
    return list.map((item) {
      final m = Map<String, Object?>.from(item as Map);
      return SyncPulledRecord(
        entityId: m['entity_id']! as String,
        payload: Map<String, Object?>.from(m['payload_json']! as Map),
        rowVersion: (m['row_version'] as int?) ?? 1,
        serverUpdatedAt: m['server_updated_at']! as String,
      );
    }).toList();
  }
}
