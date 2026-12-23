import 'dart:convert';
import 'dart:math';

import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../shared/repositories/app_settings_repository.dart';
import 'sync_models.dart';
import 'sync_transport.dart';

/// Serialized offline-first synchronization engine.
///
/// Key guarantees:
/// - Never runs two sync passes simultaneously.
/// - Uploads pending outbox events in parent-before-child dependency order.
/// - Never marks an event `synced` until the server returns explicit ACK.
/// - Exponential backoff for temporary failures; permanent errors stay visible.
/// - Downloaded changes apply WITHOUT creating new outbox events (no echo loops).
/// - Immutable financial/stock/ledger records are NEVER silently overwritten.
final class SyncEngine {
  SyncEngine(this._db, this._transport, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final SyncTransport _transport;
  final Uuid _uuid;

  static const int maxAutoRetries = 8;
  bool _isRunning = false;

  bool get isRunning => _isRunning;

  /// Exponential backoff: `min(2^attempt * 5s, 30m)`.
  static Duration backoffDuration(int attemptCount) {
    final seconds = min(pow(2, attemptCount).toInt() * 5, 1800);
    return Duration(seconds: seconds);
  }

  Future<SyncStatusSnapshot> getSnapshot(String businessId) async {
    final counts = await _db.rawQuery(
      '''
      SELECT
        SUM(CASE WHEN status IN ('pending', 'in_flight') THEN 1 ELSE 0 END) AS pending_cnt,
        SUM(CASE WHEN status = 'failed' THEN 1 ELSE 0 END) AS failed_cnt
      FROM sync_outbox
      WHERE business_id = ?
      ''',
      [businessId],
    );
    final conflictRows = await _db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM sync_conflicts WHERE business_id = ? AND status = 'open'",
      [businessId],
    );
    final lastSyncRows = await _db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [AppSettingsRepository.keyLastSuccessfulSyncAt],
      limit: 1,
    );

    return SyncStatusSnapshot(
      isCloudConfigured: _transport.isAvailable,
      pendingCount: (counts.first['pending_cnt'] as int?) ?? 0,
      failedCount: (counts.first['failed_cnt'] as int?) ?? 0,
      conflictCount: (conflictRows.first['cnt'] as int?) ?? 0,
      lastSuccessfulSyncAt: lastSyncRows.isEmpty
          ? null
          : lastSyncRows.first['value'] as String?,
    );
  }

  Future<List<OutboxEventRecord>> listFailedEvents(String businessId) async {
    final rows = await _db.query(
      'sync_outbox',
      where: "business_id = ? AND status IN ('failed', 'conflict')",
      whereArgs: [businessId],
      orderBy: 'updated_at DESC',
    );
    return rows.map(OutboxEventRecord.fromMap).toList();
  }

  Future<List<SyncConflictRecord>> listOpenConflicts(String businessId) async {
    final rows = await _db.query(
      'sync_conflicts',
      where: "business_id = ? AND status = 'open'",
      whereArgs: [businessId],
      orderBy: 'created_at DESC',
    );
    return rows.map(SyncConflictRecord.fromMap).toList();
  }

  /// Runs one complete push + pull cycle safely for `businessId`.
  Future<SyncRunSummary> syncNow({
    required String businessId,
    DateTime? now,
    int pullPageSize = 100,
  }) async {
    if (_isRunning) {
      return const SyncRunSummary(
        uploadedCount: 0,
        downloadedCount: 0,
        conflictCount: 0,
        failedCount: 0,
        message: 'A sync cycle is already running.',
      );
    }
    if (!_transport.isAvailable) {
      return const SyncRunSummary(
        uploadedCount: 0,
        downloadedCount: 0,
        conflictCount: 0,
        failedCount: 0,
        message: 'Offline or cloud not configured. Local work remains safe.',
      );
    }

    _isRunning = true;
    final clock = (now ?? DateTime.now()).toUtc();
    var uploaded = 0;
    var downloaded = 0;
    var conflicts = 0;
    var failed = 0;

    try {
      // Phase 1: Push eligible outbox events in dependency order.
      final pushRes = await _pushPending(businessId: businessId, now: clock);
      uploaded = pushRes.uploaded;
      conflicts = pushRes.conflicts;
      failed = pushRes.failed;

      // Phase 2: Incremental cursor-based pull (no echo back into sync_outbox!).
      final pullRes = await _pullAllEntities(
        businessId: businessId,
        pageSize: pullPageSize,
      );
      downloaded = pullRes.downloaded;
      conflicts += pullRes.conflicts;

      // Stamp last successful sync time only when no temporary failures occurred.
      if (failed == 0) {
        await _db.insert('app_settings', {
          'key': AppSettingsRepository.keyLastSuccessfulSyncAt,
          'value': clock.toIso8601String(),
          'updated_at': clock.toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }

      return SyncRunSummary(
        uploadedCount: uploaded,
        downloadedCount: downloaded,
        conflictCount: conflicts,
        failedCount: failed,
        message:
            'Sync complete: $uploaded uploaded, $downloaded downloaded, $conflicts conflict(s), $failed failed.',
      );
    } catch (e) {
      return SyncRunSummary(
        uploadedCount: uploaded,
        downloadedCount: downloaded,
        conflictCount: conflicts,
        failedCount: failed + 1,
        message: 'Sync paused safely (local data untouched): $e',
      );
    } finally {
      _isRunning = false;
    }
  }

  Future<({int uploaded, int conflicts, int failed})> _pushPending({
    required String businessId,
    required DateTime now,
  }) async {
    final nowIso = now.toIso8601String();
    final rows = await _db.query(
      'sync_outbox',
      where:
          "business_id = ? AND status = 'pending' AND (next_retry_at IS NULL OR next_retry_at <= ?)",
      whereArgs: [businessId, nowIso],
      orderBy: 'created_at ASC',
    );
    final events = rows.map(OutboxEventRecord.fromMap).toList();

    // Sort by parent-before-child table dependency order.
    events.sort((a, b) {
      final ia = syncEntityOrder.indexOf(a.entityType);
      final ib = syncEntityOrder.indexOf(b.entityType);
      final pa = ia == -1 ? 999 : ia;
      final pb = ib == -1 ? 999 : ib;
      if (pa != pb) return pa.compareTo(pb);
      return a.createdAt.compareTo(b.createdAt);
    });

    var uploaded = 0;
    var conflicts = 0;
    var failed = 0;

    for (final ev in events) {
      await _db.update(
        'sync_outbox',
        {'status': 'in_flight', 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: [ev.id],
      );

      final payload = Map<String, Object?>.from(
        jsonDecode(ev.payloadJson) as Map,
      );
      final result = await _transport.pushOperation(
        event: ev,
        payload: payload,
      );

      if (result.outcome == 'synced' || result.outcome == 'duplicate_ack') {
        await _db.transaction((txn) async {
          await txn.update(
            'sync_outbox',
            {
              'status': 'synced',
              'error_kind': null,
              'last_error': null,
              'updated_at': nowIso,
            },
            where: 'id = ?',
            whereArgs: [ev.id],
          );
          await _markLocalSyncMetadata(
            txn,
            entityType: ev.entityType,
            businessId: ev.businessId,
            entityId: ev.entityId,
            syncStatus: 'synced',
            serverUpdatedAt: result.serverUpdatedAt ?? nowIso,
          );
        });
        uploaded += 1;
      } else if (result.outcome == 'conflict') {
        await _db.transaction((txn) async {
          await txn.update(
            'sync_outbox',
            {
              'status': 'conflict',
              'error_kind': SyncErrorKind.conflict.dbValue,
              'last_error': result.conflictReason ?? 'Conflict detected.',
              'updated_at': nowIso,
            },
            where: 'id = ?',
            whereArgs: [ev.id],
          );
          await txn.insert('sync_conflicts', {
            'id': _uuid.v4(),
            'business_id': ev.businessId,
            'entity_type': ev.entityType,
            'entity_id': ev.entityId,
            'local_payload_json': ev.payloadJson,
            'remote_payload_json': jsonEncode(result.remotePayload ?? {}),
            'conflict_reason': result.conflictReason ?? 'Conflict detected.',
            'status': 'open',
            'created_at': nowIso,
          });
        });
        conflicts += 1;
      } else {
        final nextAttempts = ev.attemptCount + 1;
        final isPermanent =
            result.errorKind == SyncErrorKind.permanent ||
            nextAttempts >= maxAutoRetries;
        final retryAt = isPermanent
            ? null
            : now.add(backoffDuration(nextAttempts)).toIso8601String();
        await _db.update(
          'sync_outbox',
          {
            'status': isPermanent ? 'failed' : 'pending',
            'error_kind': (result.errorKind ?? SyncErrorKind.temporary).dbValue,
            'attempt_count': nextAttempts,
            'next_retry_at': retryAt,
            'last_error': result.errorMessage ?? 'Sync upload failed.',
            'updated_at': nowIso,
          },
          where: 'id = ?',
          whereArgs: [ev.id],
        );
        failed += 1;
      }
    }

    return (uploaded: uploaded, conflicts: conflicts, failed: failed);
  }

  Future<({int downloaded, int conflicts})> _pullAllEntities({
    required String businessId,
    required int pageSize,
  }) async {
    var downloaded = 0;
    var conflicts = 0;

    for (final entityType in syncEntityOrder) {
      var cursorRows = await _db.query(
        'sync_cursors',
        where: 'business_id = ? AND entity_type = ?',
        whereArgs: [businessId, entityType],
        limit: 1,
      );
      var afterTs = cursorRows.isEmpty
          ? '1970-01-01T00:00:00.000Z'
          : cursorRows.first['last_server_updated_at']! as String;
      var afterId = cursorRows.isEmpty
          ? '00000000-0000-0000-0000-000000000000'
          : cursorRows.first['last_entity_id']! as String;

      while (true) {
        final page = await _transport.pullChanges(
          businessId: businessId,
          entityType: entityType,
          afterServerUpdatedAt: afterTs,
          afterEntityId: afterId,
          limit: pageSize,
        );
        if (page.isEmpty) break;

        for (final remote in page) {
          final outcome = await _applyRemoteRecord(
            businessId: businessId,
            entityType: entityType,
            remote: remote,
          );
          if (outcome == 'applied') downloaded += 1;
          if (outcome == 'conflict') conflicts += 1;
          afterTs = remote.serverUpdatedAt;
          afterId = remote.entityId;
        }

        await _db.insert('sync_cursors', {
          'business_id': businessId,
          'entity_type': entityType,
          'last_server_updated_at': afterTs,
          'last_entity_id': afterId,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);

        if (page.length < pageSize) break;
      }
    }

    return (downloaded: downloaded, conflicts: conflicts);
  }

  /// Applies a single downloaded cloud record inside a transaction WITHOUT
  /// inserting into `sync_outbox` (prevents infinite echo loops!).
  Future<String> _applyRemoteRecord({
    required String businessId,
    required String entityType,
    required SyncPulledRecord remote,
  }) async {
    return _db.transaction((txn) async {
      final existsRows = await txn.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
        [entityType],
      );
      if (existsRows.isEmpty) return 'skipped';

      final localRows = await txn.query(
        entityType,
        where: 'id = ?',
        whereArgs: [remote.entityId],
        limit: 1,
      );

      // Protect against cross-business substitution.
      if (remote.payload['business_id'] != null &&
          remote.payload['business_id'] != businessId) {
        return 'skipped';
      }

      if (localRows.isEmpty) {
        final safePayload = Map<String, Object?>.from(remote.payload)
          ..['sync_status'] = 'synced'
          ..['server_updated_at'] = remote.serverUpdatedAt;
        await txn.insert(
          entityType,
          safePayload,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        return 'applied';
      }

      final local = localRows.first;
      // Immutable records: NEVER overwrite silently.
      if (immutableSyncEntities.contains(entityType)) {
        return 'skipped';
      }

      // Mutable record with pending local changes -> record explicit conflict.
      if (local['sync_status'] == 'pending' &&
          local['updated_at'] != remote.payload['updated_at']) {
        await txn.insert('sync_conflicts', {
          'id': _uuid.v4(),
          'business_id': businessId,
          'entity_type': entityType,
          'entity_id': remote.entityId,
          'local_payload_json': jsonEncode(local),
          'remote_payload_json': jsonEncode(remote.payload),
          'conflict_reason':
              'Local pending edit conflicts with newer cloud version.',
          'status': 'open',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        return 'conflict';
      }

      final safeUpdate = Map<String, Object?>.from(remote.payload)
        ..['sync_status'] = 'synced'
        ..['server_updated_at'] = remote.serverUpdatedAt;
      await txn.update(
        entityType,
        safeUpdate,
        where: 'id = ? AND business_id = ?',
        whereArgs: [remote.entityId, businessId],
      );
      return 'applied';
    });
  }

  Future<void> _markLocalSyncMetadata(
    DatabaseExecutor txn, {
    required String entityType,
    required String businessId,
    required String entityId,
    required String syncStatus,
    required String serverUpdatedAt,
  }) async {
    final tableExists = await txn.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      [entityType],
    );
    if (tableExists.isEmpty) return;

    final cols = await txn.rawQuery('PRAGMA table_info($entityType)');
    final colNames = cols.map((c) => c['name'] as String).toSet();
    if (!colNames.contains('sync_status') ||
        !colNames.contains('server_updated_at')) {
      return;
    }

    final whereClause = colNames.contains('business_id')
        ? 'id = ? AND business_id = ?'
        : 'id = ?';
    final whereArgs = colNames.contains('business_id')
        ? [entityId, businessId]
        : [entityId];
    await txn.update(
      entityType,
      {'sync_status': syncStatus, 'server_updated_at': serverUpdatedAt},
      where: whereClause,
      whereArgs: whereArgs,
    );
  }

  /// Manual retry for a failed outbox event (preserves original payload & idempotency key).
  Future<void> retryFailedEvent(String outboxId) async {
    await _db.update(
      'sync_outbox',
      {
        'status': 'pending',
        'next_retry_at': null,
        'error_kind': null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: "id = ? AND status = 'failed'",
      whereArgs: [outboxId],
    );
  }

  /// Safe conflict resolution. Blocks destructive overwrite on immutable entities.
  Future<void> resolveConflict({
    required String businessId,
    required String conflictId,
    required String
    resolution, // 'resolved_local' | 'resolved_remote' | 'resolved_manual'
    required String note,
    String? resolvedByProfileId,
  }) async {
    if (note.trim().isEmpty) {
      throw ArgumentError('A resolution note is required.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'sync_conflicts',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, conflictId],
        limit: 1,
      );
      if (rows.isEmpty) throw ArgumentError('Conflict not found.');
      final c = SyncConflictRecord.fromMap(rows.first);
      if (c.isImmutableEntity && resolution != 'resolved_manual') {
        throw StateError(
          'Immutable financial/ledger records cannot be overwritten. Use reversal/replacement and mark resolved_manual.',
        );
      }

      if (resolution == 'resolved_remote' &&
          mutableSyncEntities.contains(c.entityType)) {
        final remote = Map<String, Object?>.from(
          jsonDecode(c.remotePayloadJson) as Map,
        )..['sync_status'] = 'synced';
        await txn.update(
          c.entityType,
          remote,
          where: 'id = ? AND business_id = ?',
          whereArgs: [c.entityId, businessId],
        );
      }

      await txn.update(
        'sync_conflicts',
        {
          'status': resolution,
          'resolution_note': note.trim(),
          'resolved_by': resolvedByProfileId,
          'resolved_at': now,
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, conflictId],
      );
    });
  }
}
