import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/database/migrations/migration_v1.dart';
import 'package:silvershop_management/core/database/migrations/migration_v2.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/shared/models/sync_status.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';
import 'package:silvershop_management/shared/repositories/customer_repository.dart';
import 'package:silvershop_management/shared/repositories/product_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    'v1 -> v2 upgrade preserves Phase 1 data and adds only Phase 2 tables',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p2_mig_');
      final dbPath = p.join(tempDir.path, 'phase2.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final dbV1 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [MigrationV1()],
        enableWal: false,
      );
      await dbV1.raw.insert('businesses', {
        'id': 'biz-seed',
        'name': 'Seed Silver Works',
        'is_active': 1,
        'created_at': '2026-12-22T00:00:00Z',
        'updated_at': '2026-12-22T00:00:00Z',
      });
      await dbV1.close();

      final dbV2 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [MigrationV1(), MigrationV2()],
        enableWal: false,
      );
      addTearDown(dbV2.close);

      expect(await dbV2.raw.getVersion(), 2);
      final biz = await dbV2.raw.query('businesses');
      expect(biz.single['name'], 'Seed Silver Works');

      final tables = (await dbV2.raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )).map((r) => r['name'] as String).toSet();

      expect(
        tables,
        containsAll([
          'customers',
          'suppliers',
          'product_categories',
          'products',
        ]),
      );
      expect(tables, isNot(contains('orders')));
      expect(tables, isNot(contains('invoices')));
      expect(tables, isNot(contains('ledger_entries')));
    },
  );

  test(
    'DB constraints: UNIQUE category/SKU, nullable SKUs, FK, touch range, negative limits',
    () async {
      final appDb = await AppDatabase.openAtPath(inMemoryDatabasePath);
      addTearDown(appDb.close);

      final idGen = IdGenerator();
      const clock = AppClock();
      final recorder = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final bizRepo = SqliteBusinessRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );
      final prodRepo = SqliteProductRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: recorder,
      );

      final bizA = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Biz A', ownerName: 'Owner'),
      );
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Biz B', ownerName: 'Owner'),
      );

      // Category unique per business, allowed across businesses.
      final catA = await prodRepo.createCategory(
        ProductCategoryInput(businessId: bizA.id, name: 'Rings'),
      );
      await expectLater(
        () => prodRepo.createCategory(
          ProductCategoryInput(businessId: bizA.id, name: 'Rings'),
        ),
        throwsA(isA<DatabaseException>()),
      );
      final catB = await prodRepo.createCategory(
        ProductCategoryInput(businessId: bizB.id, name: 'Rings'),
      );
      expect(catA.id, isNot(catB.id));

      // Multiple NULL SKUs allowed in same business.
      await prodRepo.createProduct(
        ProductInput(businessId: bizA.id, name: 'Plain Ring 1', sku: null),
      );
      await prodRepo.createProduct(
        ProductInput(businessId: bizA.id, name: 'Plain Ring 2', sku: ''),
      );

      // Duplicate non-null SKU rejected in same business, allowed in Biz B.
      await prodRepo.createProduct(
        ProductInput(businessId: bizA.id, name: 'Chain A', sku: 'CHN-01'),
      );
      await expectLater(
        () => prodRepo.createProduct(
          ProductInput(businessId: bizA.id, name: 'Chain A2', sku: 'chn-01'),
        ),
        throwsA(isA<DatabaseException>()),
      );
      await prodRepo.createProduct(
        ProductInput(businessId: bizB.id, name: 'Chain B', sku: 'CHN-01'),
      );

      // Touch range check at DB level.
      expect(
        () => appDb.raw.insert('products', {
          'id': 'bad-touch',
          'business_id': bizA.id,
          'name': 'Bad',
          'default_touch_scaled': 100001,
          'created_at': '2026-12-22T00:00:00Z',
          'updated_at': '2026-12-22T00:00:00Z',
        }),
        throwsA(isA<DatabaseException>()),
      );

      // Negative credit limit check at DB level.
      expect(
        () => appDb.raw.insert('customers', {
          'id': 'bad-credit',
          'business_id': bizA.id,
          'business_name': 'Bad Co',
          'credit_limit_paise': -100,
          'created_at': '2026-12-22T00:00:00Z',
          'updated_at': '2026-12-22T00:00:00Z',
        }),
        throwsA(isA<DatabaseException>()),
      );
    },
  );

  test(
    'OFF-01/OFF-03 & SEC-01/02/03/05: offline persistence across reopen and strict business isolation',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p2_off_');
      final dbPath = p.join(tempDir.path, 'offline.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final idGen = IdGenerator();
      const clock = AppClock();

      // First session: create two businesses + customers.
      final db1 = await AppDatabase.openAtPath(dbPath, enableWal: false);
      final rec1 = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final bizRepo1 = SqliteBusinessRepository(
        database: db1,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec1,
      );
      final custRepo1 = SqliteCustomerRepository(
        database: db1,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec1,
      );

      final bizA = await bizRepo1.createBusiness(
        const CreateBusinessInput(businessName: 'Biz A', ownerName: 'Owner'),
      );
      final bizB = await bizRepo1.createBusiness(
        const CreateBusinessInput(businessName: 'Biz B', ownerName: 'Owner'),
      );

      final custA = await custRepo1.createCustomer(
        CustomerInput(
          businessId: bizA.id,
          businessName: 'Jodhpur Jewellers',
          city: 'Jodhpur',
          openingBalancePaise: 500000,
        ),
      );
      final custB = await custRepo1.createCustomer(
        CustomerInput(
          businessId: bizB.id,
          businessName: 'Jaipur Silvers',
          city: 'Jaipur',
        ),
      );
      expect(custA.syncStatus, SyncStatus.pending);
      await db1.close();

      // Reopen app offline (OFF-03).
      final db2 = await AppDatabase.openAtPath(dbPath, enableWal: false);
      addTearDown(db2.close);
      final rec2 = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final custRepo2 = SqliteCustomerRepository(
        database: db2,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec2,
      );

      // SEC-01: Biz A reads its own customer.
      final listA = await custRepo2.listCustomers(businessId: bizA.id);
      expect(listA.map((c) => c.id), [custA.id]);

      // SEC-02: Biz A cannot read Biz B's customer.
      expect(
        await custRepo2.getCustomerById(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        isNull,
      );

      // SEC-03: Biz A cannot update/deactivate Biz B's customer.
      await expectLater(
        () => custRepo2.setCustomerActive(
          businessId: bizA.id,
          customerId: custB.id,
          isActive: false,
        ),
        throwsStateError,
      );

      // SEC-05: Biz B sees only Biz B data.
      final listB = await custRepo2.listCustomers(businessId: bizB.id);
      expect(listB.map((c) => c.id), [custB.id]);

      // Confirm outbox recorded offline pending customer inserts.
      final outboxRows = await db2.raw.query(
        'sync_outbox',
        where: "entity_type = 'customers' AND status = 'pending'",
      );
      expect(outboxRows, hasLength(2));
    },
  );
}
