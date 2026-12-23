import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../services/app_clock.dart';
import '../services/id_generator.dart';

/// Appends idempotent mutation records to `sync_outbox` and immutable entries
/// to `audit_logs` within the caller's existing SQLite transaction.
class LocalMutationRecorder {
  LocalMutationRecorder({required this._idGenerator, required this._clock});

  final IdGenerator _idGenerator;
  final AppClock _clock;

  Future<void> enqueueOutbox(
    Transaction txn, {
    required String businessId,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, Object?> payload,
    String? idempotencyKey,
  }) async {
    final result = await txn.rawQuery(
      'SELECT COALESCE(MAX(sequence_no), 0) + 1 AS next_seq FROM sync_outbox',
    );
    final nextSeq = (result.first['next_seq'] as int?) ?? 1;

    await txn.insert('sync_outbox', {
      'id': _idGenerator.newId(),
      'sequence_no': nextSeq,
      'business_id': businessId,
      'entity_type': entityType,
      'entity_id': entityId,
      'operation': operation,
      'payload_json': jsonEncode(payload),
      'idempotency_key': idempotencyKey ?? _idGenerator.newId(),
      'status': 'pending',
      'retry_count': 0,
      'next_retry_at': null,
      'last_error': null,
      'created_at': _clock.nowIsoUtc(),
      'synced_at': null,
    });
  }

  Future<void> writeAuditLog(
    Transaction txn, {
    required String businessId,
    required String action,
    required String entityType,
    required String entityId,
    String? actorProfileId,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
    String? reason,
    String? deviceCode,
  }) async {
    final auditId = _idGenerator.newId();
    final auditRow = <String, Object?>{
      'id': auditId,
      'business_id': businessId,
      'actor_profile_id': actorProfileId,
      'action': action,
      'entity_type': entityType,
      'entity_id': entityId,
      'before_json': before == null ? null : jsonEncode(before),
      'after_json': after == null ? null : jsonEncode(after),
      'reason': reason,
      'device_code': deviceCode,
      'created_at': _clock.nowIsoUtc(),
      'sync_status': 'pending',
    };
    await txn.insert('audit_logs', auditRow);
    await enqueueOutbox(
      txn,
      businessId: businessId,
      entityType: 'audit_logs',
      entityId: auditId,
      operation: 'insert',
      payload: auditRow,
      idempotencyKey: 'audit_$auditId',
    );
  }
}
