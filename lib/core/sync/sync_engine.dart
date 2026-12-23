import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/app_settings_keys.dart';
import '../database/local_mutation_recorder.dart';
import '../services/app_clock.dart';
import '../services/id_generator.dart';
import 'sync_transport.dart';

/// Offline-first outbox push/pull sync engine (`OFF-02`–`OFF-07`, `SEC-05`).
///
/// Guarantees:
/// - Never trusts connectivity detection alone; always probes backend first.
/// - Drains `sync_outbox` in FIFO `sequence_no` order scoped to `businessId`.
/// - Marks `sync_outbox.status = 'synced'` and domain row `sync_status =
///   'synced'` **only after explicit server confirmation**.
/// - Applies exponential backoff (`retry_count`, `next_retry_at`, `last_error`)
///   on transient failures while leaving local SQLite fully usable.
/// - Never silently overwrites conflicting edits or immutable snapshots; writes
///   to `sync_conflicts` for explicit human review.
class SyncEngine {
  SyncEngine({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
    this._baseBackoffSeconds = 30,
    this._maxBackoffSeconds = 3600,
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;
  final int _baseBackoffSeconds;
  final int _maxBackoffSeconds;

  Database get _db => _database.raw;

  static const Set<String> appendOnlyEntities = {
    'stock_movements',
    'ledger_entries',
    'payments',
    'payment_allocations',
    'fine_silver_movements',
    'audit_logs',
    'silver_rates',
  };

  static const Set<String> immutableSnapshotEntities = {
    'invoices',
    'invoice_items',
    'rate_locks',
    'fine_silver_deposits',
    'fine_silver_allocations',
    'credit_notes',
  };

  static const Set<String> mutableEntities = {
    'businesses',
    'business_settings',
    'customers',
    'suppliers',
    'product_categories',
    'products',
    'orders',
    'order_items',
    'production_batches',
    'production_inputs',
    'production_outputs',
    'packing_records',
    'rate_rules',
    'returns',
    'return_items',
  };

  static const List<String> defaultPullOrder = [
    'businesses',
    'business_settings',
    'product_categories',
    'products',
    'customers',
    'suppliers',
    'orders',
    'order_items',
    'production_batches',
    'production_inputs',
    'production_outputs',
    'stock_movements',
    'packing_records',
    'silver_rates',
    'rate_rules',
    'rate_locks',
    'fine_silver_deposits',
    'fine_silver_allocations',
    'fine_silver_movements',
    'invoices',
    'invoice_items',
    'payments',
    'payment_allocations',
    'ledger_entries',
    'returns',
    'return_items',
    'credit_notes',
    'audit_logs',
  ];

  static String primaryKeyColumn(String entityType) =>
      entityType == 'business_settings' ? 'business_id' : 'id';

  static String businessColumn(String entityType) =>
      entityType == 'businesses' ? 'id' : 'business_id';

  /// Executes a full probe -> push -> pull cycle for [businessId] only.
  Future<SyncRunReport> syncBusiness({
    required String businessId,
    required SyncTransport transport,
    List<String> pullEntities = defaultPullOrder,
    bool ignoreBackoff = false,
  }) async {
    final probed = await _safeProbe(transport);
    if (!probed) {
      return SyncRunReport(
        probed: false,
        errorMessage: 'Cloud backend unreachable or paused. Running locally.',
        completedAt: _clock.nowIsoUtc(),
      );
    }

    final nowIso = _clock.nowIsoUtc();
    var pushed = 0;
    var duplicates = 0;
    var conflicts = 0;
    var failed = 0;
    String? lastError;

    // 0. Crash recovery (`M-05`): reset any mutations left 'in_flight' after
    // an interrupted run back to 'pending' without discarding payloads or
    // idempotency keys. Safe because server deduplicates via idempotency_key.
    await recoverStuckInFlightMutations(businessId);

    // 1. Push phase: FIFO sequence_no strictly scoped to businessId.
    final queueRows = await _db.query(
      'sync_outbox',
      where: ignoreBackoff
          ? "business_id = ? AND status IN ('pending', 'failed')"
          : "business_id = ? AND status IN ('pending', 'failed') AND (next_retry_at IS NULL OR next_retry_at <= ?)",
      whereArgs: ignoreBackoff ? [businessId] : [businessId, nowIso],
      orderBy: 'sequence_no ASC',
    );

    for (final row in queueRows) {
      final item = SyncOutboxItem.fromMap(row);

      // Cloud memberships are managed exclusively server-side via
      // `bootstrap_business` RPC (local `business_members.profile_id` points
      // to a local-only UUID not in `auth.users`). Mark legacy queued entries
      // cleanly instead of failing on push.
      if (item.entityType == 'business_members') {
        await _db.update(
          'sync_outbox',
          {
            'status': 'synced',
            'synced_at': _clock.nowIsoUtc(),
            'last_error': 'Managed server-side via bootstrap_business RPC',
          },
          where: 'id = ? AND business_id = ?',
          whereArgs: [item.id, businessId],
        );
        continue;
      }

      await _db.update(
        'sync_outbox',
        {'status': 'in_flight'},
        where: 'id = ? AND business_id = ?',
        whereArgs: [item.id, businessId],
      );

      SyncPushResult result;
      try {
        result = await transport.pushMutation(item);
      } catch (e) {
        result = SyncPushResult.failed(e.toString());
      }

      switch (result.outcome) {
        case SyncMutationOutcome.synced:
          await _markOutboxSynced(item);
          pushed++;
          break;
        case SyncMutationOutcome.duplicateIgnored:
          await _markOutboxSynced(item);
          duplicates++;
          break;
        case SyncMutationOutcome.conflict:
          await _recordPushConflict(
            item,
            reason: result.conflictReason ?? 'server_version_diverged',
            serverPayload: result.serverPayload ?? const {},
          );
          conflicts++;
          break;
        case SyncMutationOutcome.failed:
          await _markOutboxFailed(
            item,
            error: result.errorMessage ?? 'Unknown sync error',
          );
          failed++;
          lastError = result.errorMessage;
          break;
      }
    }

    // 2. Pull phase: strictly scoped to businessId using sync_cursors.
    var pulled = 0;
    for (final entityType in pullEntities) {
      final cursor = await _getCursor(businessId, entityType);
      List<SyncPullRecord> records;
      try {
        records = await transport.pullChanges(
          businessId: businessId,
          entityType: entityType,
          sinceIso: cursor,
        );
      } catch (e) {
        failed++;
        lastError = e.toString();
        continue;
      }

      String? maxCursor = cursor;
      for (final rec in records) {
        // Strict tenant isolation guard (`SEC-05`).
        final recBizId =
            rec.payload[businessColumn(entityType)] as String? ?? '';
        if (recBizId != businessId) continue;

        final outcome = await _applyPulledRecord(businessId, rec);
        if (outcome == _PullOutcome.applied) {
          pulled++;
        } else if (outcome == _PullOutcome.conflict) {
          conflicts++;
        }
        if (maxCursor == null || rec.serverUpdatedAt.compareTo(maxCursor) > 0) {
          maxCursor = rec.serverUpdatedAt;
        }
      }

      if (maxCursor != null && maxCursor != cursor) {
        await _setCursor(businessId, entityType, maxCursor);
      }
    }

    final completedAt = _clock.nowIsoUtc();
    if (failed == 0) {
      await _db.insert('app_settings', {
        'key': AppSettingsKeys.lastSuccessfulSyncAt,
        'value': completedAt,
        'updated_at': completedAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    return SyncRunReport(
      probed: true,
      pushedCount: pushed,
      duplicateCount: duplicates,
      pulledCount: pulled,
      conflictCount: conflicts,
      failedCount: failed,
      errorMessage: lastError,
      completedAt: completedAt,
    );
  }

  /// Resets outbox rows stuck in `'in_flight'` (e.g., after an app crash or
  /// killed process mid-request) back to `'pending'` for [businessId].
  ///
  /// Never discards mutations or alters `idempotency_key` / `payload_json`, so
  /// retrying an already-committed mutation safely resolves as
  /// `duplicate_ignored`.
  Future<int> recoverStuckInFlightMutations(String businessId) async {
    return _database.transaction((txn) async {
      return txn.update(
        'sync_outbox',
        {
          'status': 'pending',
          'last_error': 'Recovered from interrupted sync (in_flight)',
        },
        where: "business_id = ? AND status = 'in_flight'",
        whereArgs: [businessId],
      );
    });
  }

  /// Idempotently scans existing local records for [businessId] and queues any
  /// child or audit records (and missing parents if absent) that are not yet
  /// present in `sync_outbox`, using deterministic idempotency keys so repeat
  /// calls never duplicate outbox rows or cloud inserts.
  ///
  /// Order strictly follows parent-before-child foreign-key order.
  Future<Map<String, int>> backfillMissingChildRecords({
    required String businessId,
  }) async {
    const tablesInOrder = <String>[
      // Parents first (safe no-op if already queued).
      'orders',
      'production_batches',
      'fine_silver_deposits',
      'fine_silver_allocations',
      'invoices',
      'payments',
      'returns',
      // 8 child/audit tables requested for full cloud copy:
      'order_items',
      'production_inputs',
      'production_outputs',
      'fine_silver_movements',
      'invoice_items',
      'payment_allocations',
      'return_items',
      'audit_logs',
    ];

    final counts = <String, int>{};

    await _database.transaction((txn) async {
      for (final table in tablesInOrder) {
        final orderCol =
            (table == 'payment_allocations' ||
                table == 'fine_silver_allocations')
            ? 'allocated_at'
            : 'created_at';
        final rows = await txn.query(
          table,
          where: 'business_id = ?',
          whereArgs: [businessId],
          orderBy: '$orderCol ASC',
        );
        if (rows.isEmpty) continue;

        var queued = 0;
        for (final row in rows) {
          final id = row['id'] as String?;
          if (id == null || id.isEmpty) continue;
          final idemKey = 'backfill_${table}_$id';

          // Skip if already queued by entity or deterministic backfill key.
          final existing = await txn.query(
            'sync_outbox',
            columns: ['id'],
            where:
                'business_id = ? AND ((entity_type = ? AND entity_id = ?) OR idempotency_key = ?)',
            whereArgs: [businessId, table, id, idemKey],
            limit: 1,
          );
          if (existing.isNotEmpty) continue;

          await _mutationRecorder.enqueueOutbox(
            txn,
            businessId: businessId,
            entityType: table,
            entityId: id,
            operation: 'insert',
            payload: row,
            idempotencyKey: idemKey,
          );
          queued++;
        }
        if (queued > 0) {
          counts[table] = queued;
        }
      }
    });

    return counts;
  }

  /// Lists conflicts strictly scoped to [businessId].
  Future<List<SyncConflictRecord>> listConflicts(
    String businessId, {
    bool openOnly = false,
  }) async {
    final rows = await _db.query(
      'sync_conflicts',
      where: openOnly
          ? "business_id = ? AND status = 'open'"
          : 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'created_at DESC',
    );
    return rows.map(SyncConflictRecord.fromMap).toList();
  }

  /// Explicitly resolves an open sync conflict (`OFF-07`).
  ///
  /// - `resolution == 'local'`: keeps local payload, bumps version above
  ///   server, re-queues to `sync_outbox` as `'pending'`, and logs audit entry.
  /// - `resolution == 'server'`: accepts server payload, updates local domain
  ///   table with `sync_status = 'synced'`, resolves matching outbox rows, and
  ///   logs audit entry.
  Future<void> resolveConflict({
    required String businessId,
    required String conflictId,
    required String resolution,
    required String notes,
    String? actorProfileId,
  }) async {
    if (resolution != 'local' && resolution != 'server') {
      throw ArgumentError('Resolution must be "local" or "server".');
    }
    final trimmedNotes = notes.trim();
    if (trimmedNotes.isEmpty) {
      throw ArgumentError('Resolution notes are required for audit trail.');
    }

    await _database.transaction((txn) async {
      final rows = await txn.query(
        'sync_conflicts',
        where: 'id = ? AND business_id = ?',
        whereArgs: [conflictId, businessId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Conflict $conflictId not found for business.');
      }
      final conflict = SyncConflictRecord.fromMap(rows.first);
      if (!conflict.isOpen) {
        throw StateError('Conflict $conflictId is already resolved.');
      }

      final now = _clock.nowIsoUtc();
      final pkCol = primaryKeyColumn(conflict.entityType);
      final localMap = Map<String, Object?>.from(conflict.localPayload);
      final serverMap = Map<String, Object?>.from(conflict.serverPayload);

      if (resolution == 'local') {
        final localVer = (localMap['version'] as int? ?? 1);
        final serverVer = (serverMap['version'] as int? ?? 1);
        final nextVer = max(localVer, serverVer) + 1;

        localMap['version'] = nextVer;
        localMap['sync_status'] = 'pending';
        localMap['updated_at'] = now;

        if (_hasVersionColumn(conflict.entityType)) {
          await txn.update(
            conflict.entityType,
            {'version': nextVer, 'sync_status': 'pending', 'updated_at': now},
            where: '$pkCol = ? AND ${businessColumn(conflict.entityType)} = ?',
            whereArgs: [conflict.entityId, businessId],
          );
        } else {
          await txn.update(
            conflict.entityType,
            {'sync_status': 'pending'},
            where: '$pkCol = ? AND ${businessColumn(conflict.entityType)} = ?',
            whereArgs: [conflict.entityId, businessId],
          );
        }

        // Supersede older conflicted outbox entries and enqueue new revision.
        await txn.update(
          'sync_outbox',
          {
            'status': 'synced',
            'synced_at': now,
            'last_error': 'Superseded by Keep Local resolution ($conflictId)',
          },
          where:
              "business_id = ? AND entity_type = ? AND entity_id = ? AND status = 'conflict'",
          whereArgs: [businessId, conflict.entityType, conflict.entityId],
        );

        await _mutationRecorder.enqueueOutbox(
          txn,
          businessId: businessId,
          entityType: conflict.entityType,
          entityId: conflict.entityId,
          operation: 'update',
          payload: localMap,
        );
      } else {
        // Accept Server
        serverMap['sync_status'] = 'synced';
        await _upsertFilteredRow(txn, conflict.entityType, serverMap);

        await txn.update(
          'sync_outbox',
          {
            'status': 'synced',
            'synced_at': now,
            'last_error': 'Resolved via Accept Server ($conflictId)',
          },
          where:
              "business_id = ? AND entity_type = ? AND entity_id = ? AND status IN ('pending', 'failed', 'conflict')",
          whereArgs: [businessId, conflict.entityType, conflict.entityId],
        );
      }

      await txn.update(
        'sync_conflicts',
        {
          'status': resolution == 'local'
              ? 'resolved_local'
              : 'resolved_server',
          'resolved_by': actorProfileId,
          'resolved_at': now,
          'resolution_notes': trimmedNotes,
        },
        where: 'id = ? AND business_id = ?',
        whereArgs: [conflictId, businessId],
      );

      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: actorProfileId,
        action: resolution == 'local'
            ? 'sync_conflict_resolved_local'
            : 'sync_conflict_resolved_server',
        entityType: conflict.entityType,
        entityId: conflict.entityId,
        before: conflict.localPayload,
        after: resolution == 'local' ? localMap : serverMap,
        reason: trimmedNotes,
      );
    });
  }

  Future<bool> _safeProbe(SyncTransport transport) async {
    try {
      return await transport.probeBackend();
    } catch (_) {
      return false;
    }
  }

  Future<void> _markOutboxSynced(SyncOutboxItem item) async {
    final now = _clock.nowIsoUtc();
    await _database.transaction((txn) async {
      await txn.update(
        'sync_outbox',
        {'status': 'synced', 'synced_at': now, 'last_error': null},
        where: 'id = ? AND business_id = ?',
        whereArgs: [item.id, item.businessId],
      );

      // Update domain row sync_status ONLY if no other pending/conflict outbox
      // rows remain for the same entity.
      final remainingRes = await txn.rawQuery(
        '''
        SELECT COUNT(*) AS cnt FROM sync_outbox
        WHERE business_id = ? AND entity_type = ? AND entity_id = ?
          AND status IN ('pending', 'in_flight', 'failed', 'conflict')
        ''',
        [item.businessId, item.entityType, item.entityId],
      );
      final remaining = Sqflite.firstIntValue(remainingRes) ?? 0;
      if (remaining == 0 && _isKnownDomainTable(item.entityType)) {
        final pkCol = primaryKeyColumn(item.entityType);
        final bizCol = businessColumn(item.entityType);
        await txn.update(
          item.entityType,
          {'sync_status': 'synced'},
          where: '$pkCol = ? AND $bizCol = ?',
          whereArgs: [item.entityId, item.businessId],
        );
      }
    });
  }

  Future<void> _markOutboxFailed(
    SyncOutboxItem item, {
    required String error,
  }) async {
    final nextRetryCount = item.retryCount + 1;
    final delaySeconds = min(
      _baseBackoffSeconds * pow(2, min(nextRetryCount, 10)).toInt(),
      _maxBackoffSeconds,
    );
    final nextRetryAt = _clock
        .nowUtc()
        .add(Duration(seconds: delaySeconds))
        .toIso8601String();

    await _database.transaction((txn) async {
      await txn.update(
        'sync_outbox',
        {
          'status': 'failed',
          'retry_count': nextRetryCount,
          'next_retry_at': nextRetryAt,
          'last_error': error,
        },
        where: 'id = ? AND business_id = ?',
        whereArgs: [item.id, item.businessId],
      );
    });
  }

  Future<void> _recordPushConflict(
    SyncOutboxItem item, {
    required String reason,
    required Map<String, Object?> serverPayload,
  }) async {
    final now = _clock.nowIsoUtc();
    await _database.transaction((txn) async {
      await txn.update(
        'sync_outbox',
        {'status': 'conflict', 'last_error': reason},
        where: 'id = ? AND business_id = ?',
        whereArgs: [item.id, item.businessId],
      );

      if (_isKnownDomainTable(item.entityType)) {
        final pkCol = primaryKeyColumn(item.entityType);
        final bizCol = businessColumn(item.entityType);
        await txn.update(
          item.entityType,
          {'sync_status': 'conflict'},
          where: '$pkCol = ? AND $bizCol = ?',
          whereArgs: [item.entityId, item.businessId],
        );
      }

      await txn.insert('sync_conflicts', {
        'id': _idGenerator.newId(),
        'business_id': item.businessId,
        'entity_type': item.entityType,
        'entity_id': item.entityId,
        'local_payload_json': item.payloadJson,
        'server_payload_json': jsonEncode(serverPayload),
        'conflict_reason': reason,
        'status': 'open',
        'resolved_by': null,
        'resolved_at': null,
        'resolution_notes': null,
        'created_at': now,
      });
    });
  }

  Future<_PullOutcome> _applyPulledRecord(
    String businessId,
    SyncPullRecord rec,
  ) async {
    if (!_isKnownDomainTable(rec.entityType)) return _PullOutcome.skipped;

    final pkCol = primaryKeyColumn(rec.entityType);
    final bizCol = businessColumn(rec.entityType);

    return _database.transaction((txn) async {
      final existingRows = await txn.query(
        rec.entityType,
        where: '$pkCol = ? AND $bizCol = ?',
        whereArgs: [rec.entityId, businessId],
        limit: 1,
      );

      // 1. Append-only tables: merge strictly by UUID PK; never overwrite.
      if (appendOnlyEntities.contains(rec.entityType)) {
        if (existingRows.isNotEmpty) return _PullOutcome.skipped;
        final row = Map<String, Object?>.from(rec.payload)
          ..['sync_status'] = 'synced';
        await _insertIgnoreFilteredRow(txn, rec.entityType, row);
        return _PullOutcome.applied;
      }

      // 2. Immutable snapshots: never overwrite issued/confirmed/active rows.
      if (immutableSnapshotEntities.contains(rec.entityType)) {
        if (existingRows.isNotEmpty) {
          final status = existingRows.first['status'] as String?;
          if (status == 'issued' ||
              status == 'confirmed' ||
              status == 'active' ||
              status == 'fully_used') {
            return _PullOutcome.skipped;
          }
          final localSync = existingRows.first['sync_status'] as String?;
          if (localSync == 'pending' || localSync == 'conflict') {
            await _insertConflictTxn(
              txn,
              businessId: businessId,
              entityType: rec.entityType,
              entityId: rec.entityId,
              localPayload: existingRows.first,
              serverPayload: rec.payload,
              reason: 'immutable_snapshot_diverged_with_local_pending',
            );
            return _PullOutcome.conflict;
          }
        }
        final row = Map<String, Object?>.from(rec.payload)
          ..['sync_status'] = 'synced';
        await _upsertFilteredRow(txn, rec.entityType, row);
        return _PullOutcome.applied;
      }

      // 3. Mutable master/draft records: detect conflicts when local is pending.
      if (existingRows.isEmpty) {
        final row = Map<String, Object?>.from(rec.payload)
          ..['sync_status'] = 'synced';
        await _upsertFilteredRow(txn, rec.entityType, row);
        return _PullOutcome.applied;
      }

      final local = existingRows.first;
      final localSync = local['sync_status'] as String?;
      final localVer = local['version'] as int? ?? 1;
      final serverVer = rec.payload['version'] as int? ?? 1;

      if (localSync == 'pending' || localSync == 'conflict') {
        if (_payloadsDiffer(local, rec.payload)) {
          await txn.update(
            rec.entityType,
            {'sync_status': 'conflict'},
            where: '$pkCol = ? AND $bizCol = ?',
            whereArgs: [rec.entityId, businessId],
          );
          await _insertConflictTxn(
            txn,
            businessId: businessId,
            entityType: rec.entityType,
            entityId: rec.entityId,
            localPayload: local,
            serverPayload: rec.payload,
            reason:
                'server_version_v${serverVer}_diverged_from_local_pending_v$localVer',
          );
          return _PullOutcome.conflict;
        }
        return _PullOutcome.skipped;
      }

      if (serverVer >= localVer) {
        final row = Map<String, Object?>.from(rec.payload)
          ..['sync_status'] = 'synced';
        await _upsertFilteredRow(txn, rec.entityType, row);
        return _PullOutcome.applied;
      }

      return _PullOutcome.skipped;
    });
  }

  Future<void> _insertConflictTxn(
    Transaction txn, {
    required String businessId,
    required String entityType,
    required String entityId,
    required Map<String, Object?> localPayload,
    required Map<String, Object?> serverPayload,
    required String reason,
  }) async {
    await txn.insert('sync_conflicts', {
      'id': _idGenerator.newId(),
      'business_id': businessId,
      'entity_type': entityType,
      'entity_id': entityId,
      'local_payload_json': jsonEncode(localPayload),
      'server_payload_json': jsonEncode(serverPayload),
      'conflict_reason': reason,
      'status': 'open',
      'resolved_by': null,
      'resolved_at': null,
      'resolution_notes': null,
      'created_at': _clock.nowIsoUtc(),
    });
  }

  Future<String?> _getCursor(String businessId, String entityType) async {
    final rows = await _db.query(
      'sync_cursors',
      columns: ['last_server_updated_at'],
      where: 'business_id = ? AND entity_type = ?',
      whereArgs: [businessId, entityType],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['last_server_updated_at'] as String?;
  }

  Future<void> _setCursor(
    String businessId,
    String entityType,
    String serverUpdatedAt,
  ) async {
    await _db.insert('sync_cursors', {
      'business_id': businessId,
      'entity_type': entityType,
      'last_server_updated_at': serverUpdatedAt,
      'updated_at': _clock.nowIsoUtc(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  bool _isKnownDomainTable(String entityType) =>
      appendOnlyEntities.contains(entityType) ||
      immutableSnapshotEntities.contains(entityType) ||
      mutableEntities.contains(entityType);

  bool _hasVersionColumn(String entityType) =>
      !appendOnlyEntities.contains(entityType);

  bool _payloadsDiffer(
    Map<String, Object?> local,
    Map<String, Object?> server,
  ) {
    const ignoredKeys = {'sync_status', 'updated_at', 'server_updated_at'};
    for (final key in server.keys) {
      if (ignoredKeys.contains(key)) continue;
      if (!local.containsKey(key)) continue;
      if ('${local[key]}' != '${server[key]}') return true;
    }
    return false;
  }

  Future<void> _upsertFilteredRow(
    Transaction txn,
    String table,
    Map<String, Object?> raw,
  ) async {
    final cols = await _tableColumns(txn, table);
    final filtered = <String, Object?>{
      for (final entry in raw.entries)
        if (cols.contains(entry.key)) entry.key: entry.value,
    };
    await txn.insert(
      table,
      filtered,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _insertIgnoreFilteredRow(
    Transaction txn,
    String table,
    Map<String, Object?> raw,
  ) async {
    final cols = await _tableColumns(txn, table);
    final filtered = <String, Object?>{
      for (final entry in raw.entries)
        if (cols.contains(entry.key)) entry.key: entry.value,
    };
    await txn.insert(
      table,
      filtered,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<Set<String>> _tableColumns(Transaction txn, String table) async {
    final info = await txn.rawQuery('PRAGMA table_info($table)');
    return {for (final row in info) row['name']! as String};
  }
}

enum _PullOutcome { applied, skipped, conflict }
