import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v1.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_audit_repository.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_sequence_repository.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/models/precision_values.dart';

final class _FakeMigrationV2 implements DatabaseMigration {
  const _FakeMigrationV2();

  @override
  int get version => 2;

  @override
  String get name => 'test_migration_v2';

  @override
  Future<void> up(DatabaseExecutor executor) async {
    await executor.execute(
      'CREATE TABLE _test_v2_marker (id TEXT PRIMARY KEY);',
    );
  }
}

void main() {
  group('Migration v1 & schema invariants', () {
    late AppDatabase appDb;

    setUp(() async {
      appDb = await AppDatabase.openInMemory(
        customMigrations: const [MigrationV1()],
        targetVersion: 1,
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    test('records migration v1 and enables foreign keys', () async {
      final applied = await appDb.appliedMigrations();
      expect(applied.length, 1);
      expect(applied.first['version'], 1);
      expect(applied.first['name'], 'phase1_foundation');

      final fkRows = await appDb.db.rawQuery('PRAGMA foreign_keys;');
      expect(fkRows.first.values.first, 1);
    });

    test(
      'business_settings omits invoice_next_number and uses confirmed defaults',
      () async {
        final columns = await appDb.db.rawQuery(
          'PRAGMA table_info(business_settings);',
        );
        final names = columns.map((c) => c['name']! as String).toSet();
        expect(names.contains('invoice_next_number'), isFalse);

        final appSettings = SqliteAppSettingsRepository(appDb.db);
        final businessRepo = SqliteBusinessRepository(appDb.db, appSettings);

        final created = await businessRepo.createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Alpha Silver Co',
            ownerName: 'Rajesh Mehta',
            deviceCode: 'w1',
            deviceName: 'Office PC',
            platform: DevicePlatform.windows,
          ),
        );

        expect(created.settings.roundingMode, RoundingMode.halfUp);
        expect(created.settings.invoiceTotalRounding, 'none');
        expect(created.settings.allowNegativeStockOverride, isFalse);
        expect(created.settings.autoBackupFrequencyDays, 1);
        expect(created.settings.backupRetentionCount, 7);
        expect(created.device?.deviceCode, 'W1');
      },
    );

    test('forward migration runs cleanly from v1 to v2', () async {
      await AppDatabase.runMigrations(
        appDb.db,
        fromVersion: 1,
        toVersion: 2,
        migrationList: const [MigrationV1(), _FakeMigrationV2()],
      );
      final applied = await appDb.appliedMigrations();
      expect(applied.map((r) => r['version']), [1, 2]);
      final check = await appDb.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='_test_v2_marker';",
      );
      expect(check.length, 1);
    });
  });

  group('Multi-business isolation, sequences & append-only triggers', () {
    late AppDatabase appDb;
    late SqliteAppSettingsRepository appSettings;
    late SqliteBusinessRepository businessRepo;
    late SqliteSequenceRepository sequenceRepo;
    late SqliteAuditRepository auditRepo;

    setUp(() async {
      appDb = await AppDatabase.openInMemory(
        customMigrations: const [MigrationV1()],
        targetVersion: 1,
      );
      appSettings = SqliteAppSettingsRepository(appDb.db);
      businessRepo = SqliteBusinessRepository(appDb.db, appSettings);
      sequenceRepo = SqliteSequenceRepository(appDb.db);
      auditRepo = SqliteAuditRepository(appDb.db);
    });

    tearDown(() async {
      await appDb.close();
    });

    test(
      'device-prefixed sequences allocate monotonically and never collide across devices',
      () async {
        final biz = await businessRepo.createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Jaipur Silver Works',
            ownerName: 'Vikram Jain',
            deviceCode: 'W1',
            deviceName: 'Windows PC',
            platform: DevicePlatform.windows,
          ),
        );

        // Register a second distinct device code for the same business
        final now = DateTime.now().toUtc().toIso8601String();
        await appDb.db.insert('registered_devices', {
          'id': 'dev-android-1',
          'business_id': biz.business.id,
          'device_uuid': 'uuid-android-1',
          'device_code': 'A1',
          'device_name': 'Owner Phone',
          'platform': 'android',
          'is_active': 1,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'pending',
        });

        final invW1 = await sequenceRepo.allocateNextNumber(
          businessId: biz.business.id,
          docType: DocumentType.invoice,
          deviceCode: 'W1',
          fiscalYear: '2627',
        );
        final invW2 = await sequenceRepo.allocateNextNumber(
          businessId: biz.business.id,
          docType: DocumentType.invoice,
          deviceCode: 'W1',
          fiscalYear: '2627',
        );
        final invA1 = await sequenceRepo.allocateNextNumber(
          businessId: biz.business.id,
          docType: DocumentType.invoice,
          deviceCode: 'A1',
          fiscalYear: '2627',
        );

        expect(invW1, 'INV-2627-W1-0001');
        expect(invW2, 'INV-2627-W1-0002');
        expect(invA1, 'INV-2627-A1-0001');
        expect(
          await sequenceRepo.peekNextNumber(
            businessId: biz.business.id,
            docType: DocumentType.invoice,
            deviceCode: 'W1',
            fiscalYear: '2627',
          ),
          3,
        );
      },
    );

    test(
      'composite FK blocks document_sequences from referencing another business device',
      () async {
        final bizA = await businessRepo.createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Business A',
            ownerName: 'Owner A',
            deviceCode: 'W1',
            deviceName: 'PC A',
            platform: DevicePlatform.windows,
          ),
        );
        await businessRepo.createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Business B',
            ownerName: 'Owner B',
            deviceCode: 'B9',
            deviceName: 'PC B',
            platform: DevicePlatform.windows,
          ),
        );

        // Business A does not have device_code 'B9' registered
        expect(
          () => sequenceRepo.allocateNextNumber(
            businessId: bizA.business.id,
            docType: DocumentType.invoice,
            deviceCode: 'B9',
            fiscalYear: '2627',
          ),
          throwsA(isA<DatabaseException>()),
        );
      },
    );

    test(
      'audit_logs blocks DELETE and business column UPDATE, allows sync metadata UPDATE',
      () async {
        final biz = await businessRepo.createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Audit Test Silver',
            ownerName: 'Owner',
            deviceCode: 'W1',
            deviceName: 'PC',
            platform: DevicePlatform.windows,
          ),
        );

        final logs = await auditRepo.listForBusiness(biz.business.id);
        expect(logs, isNotEmpty);
        final logId = logs.first.id;

        // DELETE must fail
        expect(
          () => appDb.db.delete(
            'audit_logs',
            where: 'id = ?',
            whereArgs: [logId],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // UPDATE business column must fail
        expect(
          () => appDb.db.update(
            'audit_logs',
            {'action': 'tampered.action'},
            where: 'id = ?',
            whereArgs: [logId],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // UPDATE sync metadata ONLY must succeed
        final updatedCount = await appDb.db.update(
          'audit_logs',
          {
            'sync_status': 'synced',
            'server_updated_at': '2026-12-22T05:00:00Z',
          },
          where: 'id = ?',
          whereArgs: [logId],
        );
        expect(updatedCount, 1);

        final reloaded = await auditRepo.listForBusiness(biz.business.id);
        expect(reloaded.first.syncStatus.dbValue, 'synced');
        expect(reloaded.first.action, 'business.created');
      },
    );

    test(
      'switching active business strictly isolates audit logs & outbox counts',
      () async {
        final bizA = await businessRepo.createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Silver Shop A',
            ownerName: 'Owner',
            deviceCode: 'W1',
            deviceName: 'PC',
            platform: DevicePlatform.windows,
          ),
        );
        final bizB = await businessRepo.createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Silver Shop B',
            ownerName: 'Owner',
            deviceCode: 'W1',
            deviceName: 'PC',
            platform: DevicePlatform.windows,
          ),
        );

        await auditRepo.record(
          businessId: bizA.business.id,
          action: 'test.only_a',
          entityType: 'businesses',
          entityId: bizA.business.id,
        );

        final logsA = await auditRepo.listForBusiness(bizA.business.id);
        final logsB = await auditRepo.listForBusiness(bizB.business.id);

        expect(logsA.any((l) => l.action == 'test.only_a'), isTrue);
        expect(logsB.any((l) => l.action == 'test.only_a'), isFalse);

        final switched = await businessRepo.switchActiveBusiness(
          bizA.business.id,
        );
        expect(switched.business.id, bizA.business.id);
        expect(
          await businessRepo.countPendingOutbox(bizA.business.id),
          greaterThan(0),
        );
      },
    );
  });
}
