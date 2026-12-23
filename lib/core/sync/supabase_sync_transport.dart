import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'sync_transport.dart';

/// Fetches a single deterministic keyset-ordered page for [pullChanges].
typedef SyncPageFetcher =
    Future<List<Map<String, Object?>>> Function({
      required String businessId,
      required String entityType,
      required String businessCol,
      required String pkCol,
      String? cursorTimestamp,
      String? cursorEntityId,
      required int pageSize,
    });

/// Live Supabase PostgreSQL implementation of [SyncTransport].
///
/// Converts SQLite integer booleans (`0`/`1`) into JSON booleans before
/// calling `apply_sync_mutation`, and normalizes pulled booleans back to `0`/`1`
/// for SQLite storage.
class SupabaseSyncTransport implements SyncTransport {
  SupabaseSyncTransport({
    required SupabaseClient this._client,
    this.pageSize = 500,
    this._pageFetcher,
  });

  /// Creates a transport backed solely by a custom [pageFetcher] (used in unit
  /// tests to verify keyset pagination without constructing a live client).
  SupabaseSyncTransport.withPageFetcher({
    required SyncPageFetcher this._pageFetcher,
    this.pageSize = 500,
  }) : _client = null;

  final SupabaseClient? _client;
  final int pageSize;
  final SyncPageFetcher? _pageFetcher;

  SupabaseClient get _requireClient {
    final client = _client;
    if (client == null) {
      throw StateError('SupabaseClient is required for this operation.');
    }
    return client;
  }

  static const Set<String> _boolColumns = {
    'is_active',
    'is_local_only',
    'enable_gst',
    'enable_raw_material_tracking',
    'enable_wip_tracking',
    'allow_negative_stock_override',
    'enable_customer_specific_rates',
    'track_quantity',
    'is_gst_invoice',
  };

  /// SQLite stores JSON columns as TEXT strings while PostgreSQL stores them
  /// as structured `jsonb`. Decoding on push and re-encoding on pull keeps
  /// Postgres `jsonb` columns queryable without altering local SQLite schemas.
  static const Set<String> _jsonbColumns = {
    'before_json',
    'after_json',
    'business_snapshot_json',
    'customer_snapshot_json',
    'rate_snapshot_json',
    'rate_rule_snapshot_json',
    'local_payload_json',
    'server_payload_json',
  };

  @override
  Future<bool> probeBackend() async {
    try {
      final res = await _requireClient.rpc('sync_health_probe');
      if (res is Map) {
        return res['ok'] == true;
      }
      return res != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<SyncPushResult> pushMutation(SyncOutboxItem item) async {
    try {
      final payload = _toPostgresPayload(item.payload);
      final response = await _requireClient.rpc(
        'apply_sync_mutation',
        params: {
          'p_business_id': item.businessId,
          'p_entity_type': item.entityType,
          'p_entity_id': item.entityId,
          'p_operation': item.operation,
          'p_idempotency_key': item.idempotencyKey,
          'p_payload': payload,
        },
      );

      if (response is! Map) {
        return const SyncPushResult.failed('Unexpected sync RPC response.');
      }

      final status = response['status'] as String?;
      switch (status) {
        case 'synced':
          return const SyncPushResult.synced();
        case 'duplicate_ignored':
          return const SyncPushResult.duplicateIgnored();
        case 'conflict':
          final serverRaw = response['server_payload'];
          final serverMap = serverRaw is Map
              ? _toSqlitePayload(serverRaw.cast<String, Object?>())
              : <String, Object?>{};
          return SyncPushResult.conflict(
            reason:
                (response['reason'] as String?) ?? 'server_version_diverged',
            serverPayload: serverMap,
          );
        default:
          return SyncPushResult.failed(
            'Unknown RPC status: ${status ?? 'null'}',
          );
      }
    } catch (e) {
      return SyncPushResult.failed(e.toString());
    }
  }

  @override
  Future<List<SyncPullRecord>> pullChanges({
    required String businessId,
    required String entityType,
    String? sinceIso,
  }) async {
    final pkCol = entityType == 'business_settings' ? 'business_id' : 'id';
    final businessCol = entityType == 'businesses' ? 'id' : 'business_id';

    final results = <SyncPullRecord>[];
    final seenIds = <String>{};
    String? cursorTs = (sinceIso != null && sinceIso.isNotEmpty)
        ? sinceIso
        : null;
    String? cursorId;

    while (true) {
      final rows = await _fetchPage(
        businessId: businessId,
        entityType: entityType,
        businessCol: businessCol,
        pkCol: pkCol,
        cursorTimestamp: cursorTs,
        cursorEntityId: cursorId,
        pageSize: pageSize,
      );

      if (rows.isEmpty) break;

      String? pageLastTs;
      String? pageLastId;
      for (final raw in rows) {
        final serverUpdatedAt = raw['server_updated_at'] as String?;
        final entityId = raw[pkCol] as String?;
        if (serverUpdatedAt == null || entityId == null) continue;
        pageLastTs = serverUpdatedAt;
        pageLastId = entityId;
        if (!seenIds.add(entityId)) continue;
        results.add(
          SyncPullRecord(
            entityType: entityType,
            entityId: entityId,
            payload: _toSqlitePayload(raw),
            serverUpdatedAt: serverUpdatedAt,
          ),
        );
      }

      if (rows.length < pageSize) break;
      if (pageLastTs == null || pageLastId == null) break;
      // Guard against non-advancing cursor if a backend ignores keyset filters.
      if (pageLastTs == cursorTs && pageLastId == cursorId) break;
      cursorTs = pageLastTs;
      cursorId = pageLastId;
    }

    return results;
  }

  Future<List<Map<String, Object?>>> _fetchPage({
    required String businessId,
    required String entityType,
    required String businessCol,
    required String pkCol,
    String? cursorTimestamp,
    String? cursorEntityId,
    required int pageSize,
  }) async {
    final fetcher = _pageFetcher;
    if (fetcher != null) {
      return fetcher(
        businessId: businessId,
        entityType: entityType,
        businessCol: businessCol,
        pkCol: pkCol,
        cursorTimestamp: cursorTimestamp,
        cursorEntityId: cursorEntityId,
        pageSize: pageSize,
      );
    }

    var query = _requireClient
        .from(entityType)
        .select()
        .eq(businessCol, businessId);
    if (cursorTimestamp != null && cursorTimestamp.isNotEmpty) {
      if (cursorEntityId != null && cursorEntityId.isNotEmpty) {
        // Strict keyset tie-breaker: never skips rows sharing the same timestamp.
        query = query.or(
          'server_updated_at.gt.$cursorTimestamp,'
          'and(server_updated_at.eq.$cursorTimestamp,$pkCol.gt.$cursorEntityId)',
        );
      } else {
        // Inclusive on initial resume from persisted cursor to catch boundary ties;
        // seenIds and SyncEngine merge keep re-fetched boundary row idempotent.
        query = query.gte('server_updated_at', cursorTimestamp);
      }
    }

    final rows = await query
        .order('server_updated_at', ascending: true)
        .order(pkCol, ascending: true)
        .limit(pageSize);

    return rows.map((r) => r.cast<String, Object?>()).toList();
  }

  static Map<String, Object?> _toPostgresPayload(Map<String, Object?> src) {
    final out = <String, Object?>{};
    for (final entry in src.entries) {
      if (_boolColumns.contains(entry.key)) {
        final v = entry.value;
        out[entry.key] = v == 1 || v == true;
      } else if (_jsonbColumns.contains(entry.key) && entry.value is String) {
        final raw = entry.value! as String;
        try {
          out[entry.key] = jsonDecode(raw);
        } catch (_) {
          out[entry.key] = raw;
        }
      } else {
        out[entry.key] = entry.value;
      }
    }
    return out;
  }

  static Map<String, Object?> _toSqlitePayload(Map<String, Object?> src) {
    final out = <String, Object?>{};
    for (final entry in src.entries) {
      if (entry.key == 'server_updated_at') continue;
      if (_boolColumns.contains(entry.key)) {
        final v = entry.value;
        out[entry.key] = (v == true || v == 1) ? 1 : 0;
      } else if (_jsonbColumns.contains(entry.key) &&
          entry.value != null &&
          entry.value is! String) {
        out[entry.key] = jsonEncode(entry.value);
      } else {
        out[entry.key] = entry.value;
      }
    }
    return out;
  }
}
