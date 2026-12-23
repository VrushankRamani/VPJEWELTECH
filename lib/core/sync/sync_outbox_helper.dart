import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

/// Writes an outbox record inside an active SQLite transaction so domain writes
/// and pending-sync events commit or roll back atomically.
Future<void> enqueueOutboxEvent(
  DatabaseExecutor executor, {
  required String businessId,
  required String entityType,
  required String entityId,
  required String operation,
  required Map<String, Object?> payload,
  Uuid uuid = const Uuid(),
}) async {
  final now = DateTime.now().toUtc().toIso8601String();
  await executor.insert('sync_outbox', {
    'id': uuid.v4(),
    'business_id': businessId,
    'entity_type': entityType,
    'entity_id': entityId,
    'operation': operation,
    'payload_json': jsonEncode(payload),
    'idempotency_key': uuid.v4(),
    'status': 'pending',
    'attempt_count': 0,
    'next_retry_at': null,
    'last_error': null,
    'created_at': now,
    'updated_at': now,
  });
}
