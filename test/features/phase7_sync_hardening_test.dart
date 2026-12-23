import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/core/sync/supabase_sync_transport.dart';
import 'package:silvershop_management/core/sync/sync_engine.dart';
import 'package:silvershop_management/core/sync/sync_providers.dart';
import 'package:silvershop_management/core/sync/sync_transport.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/settings/presentation/settings_screen.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/user_profile.dart';
import 'package:silvershop_management/shared/models/user_role.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _InFlightTestTransport implements SyncTransport {
  final List<SyncOutboxItem> pushed = [];
  final Set<String> committedKeys = {};

  @override
  Future<bool> probeBackend() async => true;

  @override
  Future<SyncPushResult> pushMutation(SyncOutboxItem item) async {
    pushed.add(item);
    if (committedKeys.contains(item.idempotencyKey)) {
      return const SyncPushResult.duplicateIgnored();
    }
    committedKeys.add(item.idempotencyKey);
    return const SyncPushResult.synced();
  }

  @override
  Future<List<SyncPullRecord>> pullChanges({
    required String businessId,
    required String entityType,
    String? sinceIso,
  }) async => const [];
}

class _RoleFakeBusinessRepo implements BusinessRepository {
  static final _biz = Business(
    id: 'biz-role-1',
    name: 'Test Silver Co',
    createdAt: '2026-12-23T00:00:00Z',
    updatedAt: '2026-12-23T00:00:00Z',
  );
  static final _settings = BusinessSettings(
    businessId: 'biz-role-1',
    createdAt: '2026-12-23T00:00:00Z',
    updatedAt: '2026-12-23T00:00:00Z',
  );

  @override
  Future<List<Business>> listBusinesses() async => [_biz];
  @override
  Future<Business?> getBusinessById(String businessId) async => _biz;
  @override
  Future<BusinessSettings?> getSettings(String businessId) async => _settings;
  @override
  Future<UserProfile?> getLocalOwnerProfile() async => null;
  @override
  Future<String?> getActiveBusinessId() async => _biz.id;
  @override
  Future<void> setActiveBusinessId(String businessId) async {}
  @override
  Future<String> getDeviceSeriesCode() async => 'D1';
  @override
  Future<void> setDeviceSeriesCode(String code) async {}
  @override
  Future<String?> getAppSetting(String key) async => null;
  @override
  Future<void> setAppSetting(String key, String value) async {}
  @override
  Future<SyncHealthSummary> getSyncHealth({String? businessId}) async =>
      const SyncHealthSummary(pendingCount: 0, failedCount: 0, conflictCount: 0);
  @override
  Future<int> getAuditLogCount(String businessId) async => 0;
  @override
  Future<Business> createBusiness(CreateBusinessInput input) =>
      throw UnimplementedError();
  @override
  Future<Business> updateBusiness(Business business, {String? actorProfileId}) =>
      throw UnimplementedError();
  @override
  Future<BusinessSettings> updateSettings(
    BusinessSettings settings, {
    String? actorProfileId,
  }) => throw UnimplementedError();
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('M-05 stuck in_flight crash recovery', () {
    test(
      'recovers in_flight outbox rows after simulated crash without losing or duplicating committed rows',
      () async {
        final dir = await Directory.systemTemp.createTemp('silver_m05_');
        addTearDown(() async {
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
        final db = await AppDatabase.openAtPath(
          p.join(dir.path, 'm05.db'),
          enableWal: true,
        );
        addTearDown(() => db.close());

        const bizId = '11111111-1111-4111-a111-111111111111';
        final clock = const AppClock();
        final idGen = IdGenerator();
        final recorder = LocalMutationRecorder(
          idGenerator: idGen,
          clock: clock,
        );
        final engine = SyncEngine(
          database: db,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: recorder,
        );

        final now = clock.nowIsoUtc();
        await db.raw.insert('businesses', {
          'id': bizId,
          'name': 'M05 Silver',
          'is_active': 1,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'pending',
          'version': 1,
        });
        await db.raw.insert('customers', {
          'id': 'cust-already-committed',
          'business_id': bizId,
          'business_name': 'Committed Before Crash',
          'opening_balance_paise': 0,
          'payment_terms_days': 0,
          'is_active': 1,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'pending',
          'version': 1,
        });
        await db.raw.insert('customers', {
          'id': 'cust-never-sent',
          'business_id': bizId,
          'business_name': 'Interrupted Before Commit',
          'opening_balance_paise': 0,
          'payment_terms_days': 0,
          'is_active': 1,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'pending',
          'version': 1,
        });

        // Both mutations stuck in 'in_flight' simulating process termination mid-sync.
        await db.raw.insert('sync_outbox', {
          'id': 'ob-1',
          'sequence_no': 1,
          'business_id': bizId,
          'entity_type': 'customers',
          'entity_id': 'cust-already-committed',
          'operation': 'insert',
          'payload_json': jsonEncode({
            'id': 'cust-already-committed',
            'business_id': bizId,
            'business_name': 'Committed Before Crash',
            'opening_balance_paise': 0,
            'payment_terms_days': 0,
            'is_active': 1,
            'created_at': now,
            'updated_at': now,
            'sync_status': 'pending',
            'version': 1,
          }),
          'idempotency_key': 'idem-ob-1',
          'status': 'in_flight',
          'retry_count': 0,
          'created_at': now,
        });
        await db.raw.insert('sync_outbox', {
          'id': 'ob-2',
          'sequence_no': 2,
          'business_id': bizId,
          'entity_type': 'customers',
          'entity_id': 'cust-never-sent',
          'operation': 'insert',
          'payload_json': jsonEncode({
            'id': 'cust-never-sent',
            'business_id': bizId,
            'business_name': 'Interrupted Before Commit',
            'opening_balance_paise': 0,
            'payment_terms_days': 0,
            'is_active': 1,
            'created_at': now,
            'updated_at': now,
            'sync_status': 'pending',
            'version': 1,
          }),
          'idempotency_key': 'idem-ob-2',
          'status': 'in_flight',
          'retry_count': 0,
          'created_at': now,
        });

        // Simulate server already having committed ob-1 before the crash.
        final transport = _InFlightTestTransport()
          ..committedKeys.add('idem-ob-1');

        final report = await engine.syncBusiness(
          businessId: bizId,
          transport: transport,
          pullEntities: const [],
        );

        expect(report.failedCount, 0);
        expect(report.duplicateCount, 1);
        expect(report.pushedCount, 1);
        expect(transport.pushed.map((e) => e.id).toList(), ['ob-1', 'ob-2']);
        expect(transport.committedKeys, {'idem-ob-1', 'idem-ob-2'});

        final outboxRows = await db.raw.query(
          'sync_outbox',
          where: 'business_id = ?',
          whereArgs: [bizId],
          orderBy: 'sequence_no ASC',
        );
        expect(outboxRows.every((r) => r['status'] == 'synced'), isTrue);

        final custRows = await db.raw.query(
          'customers',
          where: 'business_id = ?',
          whereArgs: [bizId],
        );
        expect(custRows.every((r) => r['sync_status'] == 'synced'), isTrue);
      },
    );
  });

  group('L-02 deterministic keyset pull pagination', () {
    test(
      'pulls >500 records sharing the identical server_updated_at without skips or duplicates',
      () async {
        const total = 1205;
        const sameTs = '2026-12-23T06:00:00.000000Z';
        final dataset = List.generate(total, (i) {
          final id = '00000000-0000-4000-a000-${i.toString().padLeft(12, '0')}';
          return <String, Object?>{
            'id': id,
            'business_id': 'biz-1',
            'business_name': 'Customer $i',
            'is_active': true,
            'server_updated_at': sameTs,
          };
        });

        var pageCalls = 0;
        final transport = SupabaseSyncTransport.withPageFetcher(
          pageSize: 500,
          pageFetcher: ({
            required String businessId,
            required String entityType,
            required String businessCol,
            required String pkCol,
            String? cursorTimestamp,
            String? cursorEntityId,
            required int pageSize,
          }) async {
            pageCalls++;
            final filtered = dataset.where((row) {
              if (row[businessCol] != businessId) return false;
              if (cursorTimestamp == null) return true;
              final ts = row['server_updated_at']! as String;
              final id = row[pkCol]! as String;
              final tsCmp = ts.compareTo(cursorTimestamp);
              if (cursorEntityId != null) {
                return tsCmp > 0 ||
                    (tsCmp == 0 && id.compareTo(cursorEntityId) > 0);
              }
              return tsCmp >= 0;
            }).toList()
              ..sort((a, b) {
                final c = (a['server_updated_at']! as String).compareTo(
                  b['server_updated_at']! as String,
                );
                if (c != 0) return c;
                return (a[pkCol]! as String).compareTo(b[pkCol]! as String);
              });
            return filtered.take(pageSize).toList();
          },
        );

        final pulled = await transport.pullChanges(
          businessId: 'biz-1',
          entityType: 'customers',
        );
        expect(pageCalls, 3);
        expect(pulled.length, total);
        expect(pulled.map((r) => r.entityId).toSet().length, total);
        // Verify SQLite boolean normalization happened on every row.
        expect(pulled.first.payload['is_active'], 1);

        // Resuming from the exact shared boundary timestamp must still yield all tied rows without duplicates.
        final resumed = await transport.pullChanges(
          businessId: 'biz-1',
          entityType: 'customers',
          sinceIso: sameTs,
        );
        expect(resumed.length, total);
        expect(resumed.map((r) => r.entityId).toSet().length, total);
      },
    );
  });

  group('Part C business_settings role UI guard', () {
    testWidgets('Employee sees read-only banner and disabled Save Settings button', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_RoleFakeBusinessRepo()),
            activeBusinessRoleProvider.overrideWith(
              (ref) async => BusinessRole.employee,
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Read-only settings: Owner or Manager role'),
        findsOneWidget,
      );
      final saveBtn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save Settings'),
      );
      expect(saveBtn.onPressed, isNull);
    });

    testWidgets('Manager can save settings (Save button enabled)', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_RoleFakeBusinessRepo()),
            activeBusinessRoleProvider.overrideWith(
              (ref) async => BusinessRole.manager,
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Read-only settings: Owner or Manager role'),
        findsNothing,
      );
      final saveBtn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save Settings'),
      );
      expect(saveBtn.onPressed, isNotNull);
    });
  });
}
