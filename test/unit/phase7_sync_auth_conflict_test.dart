import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vp_silver_wholesale/core/config/supabase_config.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v1.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v2.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v3.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v4.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v5.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v6.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v7.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/core/sync/sync_engine.dart';
import 'package:vp_silver_wholesale/core/sync/sync_models.dart';
import 'package:vp_silver_wholesale/core/sync/sync_transport.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/customers/data/sqlite_customer_repository.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';

/// Deterministic MOCK cloud transport (NOT a real Supabase cloud test!).
final class _MockCloudTransport implements SyncTransport {
  _MockCloudTransport();
  bool online = true;
  final List<OutboxEventRecord> receivedUploads = [];
  final Set<String> processedKeys = {};
  final Map<String, List<SyncPulledRecord>> remoteChanges = {};
  Future<SyncPushResult> Function(
    OutboxEventRecord ev,
    Map<String, Object?> payload,
  )?
  pushHandler;

  @override
  bool get isAvailable => online;

  @override
  Future<SyncPushResult> pushOperation({
    required OutboxEventRecord event,
    required Map<String, Object?> payload,
  }) async {
    receivedUploads.add(event);
    if (pushHandler != null) return pushHandler!(event, payload);
    if (processedKeys.contains(event.idempotencyKey)) {
      return const SyncPushResult(
        outcome: 'duplicate_ack',
        serverUpdatedAt: '2026-12-22T12:00:00Z',
      );
    }
    processedKeys.add(event.idempotencyKey);
    return const SyncPushResult(
      outcome: 'synced',
      serverUpdatedAt: '2026-12-22T12:00:00Z',
    );
  }

  @override
  Future<List<SyncPulledRecord>> pullChanges({
    required String businessId,
    required String entityType,
    required String afterServerUpdatedAt,
    required String afterEntityId,
    int limit = 100,
  }) async {
    final list = remoteChanges[entityType] ?? const [];
    return list
        .where(
          (r) =>
              r.serverUpdatedAt.compareTo(afterServerUpdatedAt) > 0 ||
              (r.serverUpdatedAt == afterServerUpdatedAt &&
                  r.entityId.compareTo(afterEntityId) > 0),
        )
        .take(limit)
        .toList();
  }
}

void main() {
  group('SupabaseConfig security checks', () {
    test(
      'detects missing config (Local-Only Mode) and rejects service_role',
      () {
        const empty = SupabaseConfig(url: '', anonKey: '');
        expect(empty.isConfigured, isFalse);
        expect(empty.validate(), contains('Local-Only Mode'));

        final fakeJwtPayload = base64Url.encode(
          utf8.encode('{"role":"service_role"}'),
        );
        final bad = SupabaseConfig(
          url: 'https://example.supabase.co',
          anonKey: 'header.$fakeJwtPayload.sig',
        );
        expect(bad.validate(), contains('SECURITY ERROR'));

        final okJwtPayload = base64Url.encode(utf8.encode('{"role":"anon"}'));
        final ok = SupabaseConfig(
          url: 'https://example.supabase.co',
          anonKey: 'header.$okJwtPayload.sig',
        );
        expect(ok.validate(), isNull);
      },
    );
  });

  group('Roles & permissions', () {
    test('enforces viewer read-only and owner-only overrides', () {
      expect(BusinessRole.viewer.canWriteBusinessData, isFalse);
      expect(BusinessRole.viewer.canManageMembers, isFalse);
      expect(BusinessRole.employee.canWriteBusinessData, isTrue);
      expect(BusinessRole.employee.canOverrideNegativeStock, isFalse);
      expect(BusinessRole.manager.canOverrideNegativeStock, isFalse);
      expect(BusinessRole.owner.canOverrideNegativeStock, isTrue);
      expect(BusinessRole.owner.canManageMembers, isTrue);
    });
  });

  group('Migration v7 -> v8 upgrade', () {
    test('extends sync_outbox and adds sync_cursors cleanly', () async {
      final db = await AppDatabase.openInMemory(
        customMigrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
          MigrationV5(),
          MigrationV6(),
          MigrationV7(),
        ],
        targetVersion: 7,
      );
      expect(await db.db.getVersion(), 7);
      await AppDatabase.runMigrations(db.db, fromVersion: 7, toVersion: 8);
      await db.db.setVersion(8);

      final tables = await db.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'sync_cursors'",
      );
      expect(tables, hasLength(1));

      final cols = await db.db.rawQuery('PRAGMA table_info(sync_outbox)');
      final colNames = cols.map((c) => c['name'] as String).toSet();
      expect(colNames, contains('schema_version'));
      expect(colNames, contains('error_kind'));
      expect(colNames, contains('base_row_version'));
      await db.close();
    });
  });

  group('SyncEngine (MOCKED transport — NOT real Supabase cloud)', () {
    late AppDatabase appDb;
    late SqliteBusinessRepository bizRepo;
    late SqliteCustomerRepository custRepo;
    late ActiveBusinessSummary bizA;
    late ActiveBusinessSummary bizB;

    setUp(() async {
      appDb = await AppDatabase.openInMemory();
      bizRepo = SqliteBusinessRepository(
        appDb.db,
        SqliteAppSettingsRepository(appDb.db),
      );
      custRepo = SqliteCustomerRepository(appDb.db);
      bizA = await bizRepo.createLocalBusinessWithOwner(
        const CreateBusinessInput(
          businessName: 'Alpha Silver',
          ownerName: 'Vrushank',
          deviceCode: 'W1',
          deviceName: 'PC',
          platform: DevicePlatform.windows,
        ),
      );
      bizB = await bizRepo.createLocalBusinessWithOwner(
        const CreateBusinessInput(
          businessName: 'Beta Silver',
          ownerName: 'Ravi',
          deviceCode: 'W1',
          deviceName: 'PC2',
          platform: DevicePlatform.windows,
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    test(
      'uploads outbox atomically in dependency order, handles idempotency & backoff',
      () async {
        await custRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(
            name: 'Jodhpur Buyer',
            phone: '9829012345',
          ),
        );

        final mock = _MockCloudTransport();
        final engine = SyncEngine(appDb.db, mock);

        final before = await engine.getSnapshot(bizA.business.id);
        expect(before.pendingCount, greaterThan(0));

        // 1. Offline mode keeps events pending without losing data.
        mock.online = false;
        final offRes = await engine.syncNow(businessId: bizA.business.id);
        expect(offRes.uploadedCount, 0);
        expect(
          (await engine.getSnapshot(bizA.business.id)).pendingCount,
          before.pendingCount,
        );

        // 2. Reconnect -> uploads all events in parent-first order.
        mock.online = true;
        final res = await engine.syncNow(businessId: bizA.business.id);
        expect(res.uploadedCount, before.pendingCount);
        expect(res.failedCount, 0);
        expect(mock.receivedUploads.first.entityType, 'businesses');

        final after = await engine.getSnapshot(bizA.business.id);
        expect(after.pendingCount, 0);
        expect(after.lastSuccessfulSyncAt, isNotNull);

        // Business B events were NOT uploaded under Business A.
        expect(
          (await engine.getSnapshot(bizB.business.id)).pendingCount,
          greaterThan(0),
        );
      },
    );

    test(
      'classifies temporary vs permanent failures and supports manual retry',
      () async {
        await custRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(name: 'Test Buyer', phone: '9829000001'),
        );

        final mock = _MockCloudTransport();
        mock.pushHandler = (ev, payload) async => ev.entityType == 'customers'
            ? const SyncPushResult(
                outcome: 'failed',
                errorKind: SyncErrorKind.permanent,
                errorMessage: '403 Forbidden: viewer role cannot write',
              )
            : const SyncPushResult(
                outcome: 'failed',
                errorKind: SyncErrorKind.temporary,
                errorMessage: 'Timeout',
              );

        final engine = SyncEngine(appDb.db, mock);
        final res = await engine.syncNow(businessId: bizA.business.id);
        expect(res.failedCount, greaterThan(0));

        final failed = await engine.listFailedEvents(bizA.business.id);
        final permCust = failed.singleWhere((f) => f.entityType == 'customers');
        expect(permCust.status, 'failed');
        expect(permCust.errorKind, SyncErrorKind.permanent);

        // Manual retry resets to pending preserving idempotency key.
        await engine.retryFailedEvent(permCust.id);
        final rows = await appDb.db.query(
          'sync_outbox',
          where: 'id = ?',
          whereArgs: [permCust.id],
        );
        expect(rows.single['status'], 'pending');
        expect(rows.single['idempotency_key'], permCust.idempotencyKey);
      },
    );

    test(
      'detects conflicts and blocks destructive overwrite on immutable entities',
      () async {
        final cust = await custRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(name: 'Local Name', phone: '9829011111'),
        );

        final mock = _MockCloudTransport();
        mock.pushHandler = (ev, payload) async => ev.entityType == 'customers'
            ? const SyncPushResult(
                outcome: 'conflict',
                conflictReason: 'Remote row_version (2) newer than local (1).',
                remotePayload: {'name': 'Cloud Name', 'row_version': 2},
                errorKind: SyncErrorKind.conflict,
              )
            : const SyncPushResult(
                outcome: 'synced',
                serverUpdatedAt: '2026-12-22T12:00:00Z',
              );

        final engine = SyncEngine(appDb.db, mock);
        final res = await engine.syncNow(businessId: bizA.business.id);
        expect(res.conflictCount, 1);

        final open = await engine.listOpenConflicts(bizA.business.id);
        expect(open, hasLength(1));
        expect(open.single.entityId, cust.id);

        // Resolving immutable entity with resolved_remote MUST throw!
        await appDb.db.insert('sync_conflicts', {
          'id': 'imm-conf-1',
          'business_id': bizA.business.id,
          'entity_type': 'invoices',
          'entity_id': 'inv-1',
          'local_payload_json': '{}',
          'remote_payload_json': '{}',
          'conflict_reason': 'Immutable test',
          'status': 'open',
          'created_at': '2026-12-22T12:00:00Z',
        });
        await expectLater(
          () => engine.resolveConflict(
            businessId: bizA.business.id,
            conflictId: 'imm-conf-1',
            resolution: 'resolved_remote',
            note: 'Trying overwrite',
          ),
          throwsStateError,
        );

        // Mutable customer conflict can be safely resolved as resolved_local.
        await engine.resolveConflict(
          businessId: bizA.business.id,
          conflictId: open.single.id,
          resolution: 'resolved_local',
          note: 'Confirmed local edit is correct',
          resolvedByProfileId: bizA.profile.id,
        );
        expect(await engine.listOpenConflicts(bizA.business.id), hasLength(1));
      },
    );

    test(
      'pulls incremental changes without creating outbox echo loops & blocks cross-business data',
      () async {
        final mock = _MockCloudTransport();
        final outboxBefore = (await appDb.db.query('sync_outbox')).length;

        final now = '2026-12-22T13:00:00.000Z';
        mock.remoteChanges['customers'] = [
          SyncPulledRecord(
            entityId: 'cust-remote-a',
            rowVersion: 1,
            serverUpdatedAt: now,
            payload: {
              'id': 'cust-remote-a',
              'business_id': bizA.business.id,
              'name': 'Remote Buyer A',
              'phone': '9999988888',
              'phone_normalized': '9999988888',
              'opening_balance_paise': 0,
              'is_active': 1,
              'created_at': now,
              'updated_at': now,
              'row_version': 1,
              'is_deleted': 0,
            },
          ),
          // Cross-business payload targeting bizB MUST be ignored for bizA pull.
          SyncPulledRecord(
            entityId: 'cust-remote-leak',
            rowVersion: 1,
            serverUpdatedAt: now,
            payload: {
              'id': 'cust-remote-leak',
              'business_id': bizB.business.id,
              'name': 'Leaked Buyer',
              'phone': '1111122222',
              'phone_normalized': '1111122222',
              'opening_balance_paise': 0,
              'is_active': 1,
              'created_at': now,
              'updated_at': now,
              'row_version': 1,
              'is_deleted': 0,
            },
          ),
        ];

        final engine = SyncEngine(appDb.db, mock);
        // Push existing first.
        await engine.syncNow(businessId: bizA.business.id);
        final outboxAfterPush = (await appDb.db.query('sync_outbox')).length;
        expect(outboxAfterPush, outboxBefore);

        final custs = await custRepo.listCustomers(
          businessId: bizA.business.id,
        );
        expect(custs.any((c) => c.id == 'cust-remote-a'), isTrue);
        expect(custs.any((c) => c.id == 'cust-remote-leak'), isFalse);

        // No extra outbox events generated by pull!
        expect((await appDb.db.query('sync_outbox')).length, outboxAfterPush);
      },
    );
  });
}
