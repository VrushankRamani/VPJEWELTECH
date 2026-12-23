import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../shared/models/business_models.dart';
import '../../../shared/repositories/audit_repository.dart';
import '../../sync/sync_outbox_helper.dart';

final class SqliteAuditRepository implements AuditRepository {
  SqliteAuditRepository(this._db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<List<AuditLogEntry>> listForBusiness(
    String businessId, {
    int limit = 50,
  }) async {
    final rows = await _db.query(
      'audit_logs',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(AuditLogEntry.fromMap).toList();
  }

  @override
  Future<void> record({
    required String businessId,
    String? actorProfileId,
    String? deviceId,
    required String action,
    required String entityType,
    required String entityId,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
    String? reason,
  }) async {
    await _db.transaction((txn) async {
      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: action,
        entityType: entityType,
        entityId: entityId,
        before: before,
        after: after,
        reason: reason,
      );
    });
  }
}

/// Inserts an append-only audit log entry and corresponding outbox item inside
/// an existing SQLite transaction.
Future<void> insertAuditLog(
  DatabaseExecutor executor, {
  required String businessId,
  String? actorProfileId,
  String? deviceId,
  required String action,
  required String entityType,
  required String entityId,
  Map<String, Object?>? before,
  Map<String, Object?>? after,
  String? reason,
  Uuid uuid = const Uuid(),
}) async {
  final now = DateTime.now().toUtc().toIso8601String();
  final id = uuid.v4();
  final payload = <String, Object?>{
    'id': id,
    'business_id': businessId,
    'actor_profile_id': actorProfileId,
    'device_id': deviceId,
    'action': action,
    'entity_type': entityType,
    'entity_id': entityId,
    'before_json': before == null ? null : jsonEncode(before),
    'after_json': after == null ? null : jsonEncode(after),
    'reason': reason,
    'created_at': now,
    'sync_status': 'pending',
  };
  await executor.insert('audit_logs', payload);
  await enqueueOutboxEvent(
    executor,
    businessId: businessId,
    entityType: 'audit_logs',
    entityId: id,
    operation: 'insert',
    payload: payload,
    uuid: uuid,
  );
}
