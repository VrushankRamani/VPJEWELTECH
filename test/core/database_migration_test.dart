import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/database_migration.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/database/migrations/migration_v1.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/shared/models/business_enums.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestMigrationV2 implements DatabaseMigration {
  const _TestMigrationV2();

  @override
  int get version => 2;

  @override
  String get description => 'Add sample marker table for migration test';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE _migration_marker (
        id INTEGER PRIMARY KEY,
        note TEXT NOT NULL
      );
    ''');
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    'v1 creates all Phase 1 foundation tables without device_series_code in business_settings',
    () async {
      final appDb = await AppDatabase.openAtPath(inMemoryDatabasePath);
      addTearDown(appDb.close);

      final tables = await appDb.raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tableNames = tables.map((r) => r['name'] as String).toSet();

      expect(
        tableNames,
        containsAll([
          'businesses',
          'profiles',
          'business_members',
          'business_settings',
          'app_settings',
          'audit_logs',
          'sync_outbox',
          'sync_conflicts',
        ]),
      );

      final settingsCols = await appDb.raw.rawQuery(
        'PRAGMA table_info(business_settings)',
      );
      final colNames = settingsCols.map((r) => r['name'] as String).toSet();
      expect(colNames, isNot(contains('device_series_code')));
    },
  );

  test('foreign key constraints block orphan business_members rows', () async {
    final appDb = await AppDatabase.openAtPath(inMemoryDatabasePath);
    addTearDown(appDb.close);

    expect(
      () => appDb.raw.insert('business_members', {
        'id': 'm1',
        'business_id': 'missing-biz',
        'profile_id': 'missing-prof',
        'role': 'owner',
        'is_active': 1,
        'created_at': '2026-12-22T00:00:00Z',
        'updated_at': '2026-12-22T00:00:00Z',
      }),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('forward migration v1 -> v2 preserves existing business data', () async {
    final tempDir = await Directory.systemTemp.createTemp('silver_mig_test_');
    final dbPath = p.join(tempDir.path, 'test.db');
    addTearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    final dbV1 = await AppDatabase.openAtPath(
      dbPath,
      migrations: const [MigrationV1()],
      enableWal: false,
    );
    await dbV1.raw.insert('businesses', {
      'id': 'biz-1',
      'name': 'Existing Silver Works',
      'is_active': 1,
      'created_at': '2026-12-22T00:00:00Z',
      'updated_at': '2026-12-22T00:00:00Z',
    });
    await dbV1.close();

    final dbV2 = await AppDatabase.openAtPath(
      dbPath,
      migrations: const [MigrationV1(), _TestMigrationV2()],
      enableWal: false,
    );
    addTearDown(dbV2.close);

    final businesses = await dbV2.raw.query('businesses');
    expect(businesses, hasLength(1));
    expect(businesses.first['name'], 'Existing Silver Works');

    final version = await dbV2.raw.getVersion();
    expect(version, 2);

    final marker = await dbV2.raw.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = '_migration_marker'",
    );
    expect(marker, hasLength(1));
  });

  test(
    'SqliteBusinessRepository persists businesses, isolates settings/audit, and keeps device_series_code local',
    () async {
      final appDb = await AppDatabase.openAtPath(inMemoryDatabasePath);
      addTearDown(appDb.close);

      final idGen = IdGenerator();
      const clock = AppClock();
      final repo = SqliteBusinessRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: LocalMutationRecorder(
          idGenerator: idGen,
          clock: clock,
        ),
      );

      final bizA = await repo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Alpha Silver Co',
          ownerName: 'Priyank',
          defaultWeightUnit: WeightUnit.kilogram,
          defaultMarkupBps: 200,
          deviceSeriesCode: 'WIN1',
        ),
      );

      final bizB = await repo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Beta Silver Exports',
          ownerName: 'Priyank',
          defaultWeightUnit: WeightUnit.gram,
          defaultMarkupBps: 350,
          deviceSeriesCode: 'WIN1',
        ),
      );

      final businesses = await repo.listBusinesses();
      expect(businesses.map((b) => b.id).toSet(), {bizA.id, bizB.id});

      final settingsA = await repo.getSettings(bizA.id);
      final settingsB = await repo.getSettings(bizB.id);
      expect(settingsA?.defaultMarkupBps, 200);
      expect(settingsB?.defaultMarkupBps, 350);

      // Device series code is stored in unsynced app_settings only.
      expect(await repo.getDeviceSeriesCode(), 'WIN1');
      final outboxSettingsRows = await appDb.raw.query(
        'sync_outbox',
        where: "entity_type = 'business_settings'",
      );
      for (final row in outboxSettingsRows) {
        expect(row['payload_json'] as String, isNot(contains('device_series')));
      }

      // Update Business A settings -> increments version & adds audit/outbox row.
      final updatedA = await repo.updateSettings(
        settingsA!.copyWith(defaultMarkupBps: 250),
      );
      expect(updatedA.version, 2);
      expect(updatedA.defaultMarkupBps, 250);
      expect((await repo.getSettings(bizB.id))?.defaultMarkupBps, 350);

      expect(await repo.getAuditLogCount(bizA.id), 2);
      expect(await repo.getAuditLogCount(bizB.id), 1);

      final healthA = await repo.getSyncHealth(businessId: bizA.id);
      expect(
        healthA.pendingCount,
        5,
      ); // business + settings + audit + settings_update + audit
      final healthB = await repo.getSyncHealth(businessId: bizB.id);
      expect(healthB.pendingCount, 3); // business + settings + audit

      // Switching active business persists locally.
      await repo.setActiveBusinessId(bizA.id);
      expect(await repo.getActiveBusinessId(), bizA.id);
    },
  );
}
