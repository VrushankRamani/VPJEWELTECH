import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/database/migrations/migration_v1.dart';
import 'package:silvershop_management/core/database/migrations/migration_v2.dart';
import 'package:silvershop_management/core/database/migrations/migration_v3.dart';
import 'package:silvershop_management/core/database/migrations/migration_v4.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/fine_silver/data/sqlite_fine_silver_repository.dart';
import 'package:silvershop_management/features/orders/data/sqlite_order_repository.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/features/silver_rates/data/sqlite_silver_rate_repository.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/silver_rate.dart';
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
    'v3 -> v4 preserves Phase 1-3 data and adds only Phase 4 tables',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p4_mig_');
      final dbPath = p.join(tempDir.path, 'phase4.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final idGen = IdGenerator();
      const clock = AppClock();
      final dbV3 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [MigrationV1(), MigrationV2(), MigrationV3()],
        enableWal: false,
      );
      final rec = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final biz =
          await SqliteBusinessRepository(
            database: dbV3,
            idGenerator: idGen,
            clock: clock,
            mutationRecorder: rec,
          ).createBusiness(
            const CreateBusinessInput(
              businessName: 'Seed Biz',
              ownerName: 'Owner',
            ),
          );
      final cust =
          await SqliteCustomerRepository(
            database: dbV3,
            idGenerator: idGen,
            clock: clock,
            mutationRecorder: rec,
          ).createCustomer(
            CustomerInput(businessId: biz.id, businessName: 'Seed Customer'),
          );
      final prod = await SqliteProductRepository(
        database: dbV3,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      ).createProduct(ProductInput(businessId: biz.id, name: 'Silver Ring'));
      await SqliteOrderRepository(
        database: dbV3,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      ).createOrder(
        CreateOrderInput(
          businessId: biz.id,
          customerId: cust.id,
          orderDate: '2026-12-22',
          items: [
            OrderItemInput(productId: prod.id, targetGrossWeightMg: 1000000),
          ],
        ),
      );
      await dbV3.close();

      final dbV4 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
        ],
        enableWal: false,
      );
      addTearDown(dbV4.close);
      expect(await dbV4.raw.getVersion(), 4);
      expect(await dbV4.raw.query('businesses'), hasLength(1));
      expect(await dbV4.raw.query('customers'), hasLength(1));
      expect(await dbV4.raw.query('products'), hasLength(1));
      expect(await dbV4.raw.query('orders'), hasLength(1));

      final tables = (await dbV4.raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )).map((r) => r['name'] as String).toSet();
      expect(
        tables,
        containsAll([
          'silver_rates',
          'rate_rules',
          'rate_locks',
          'fine_silver_deposits',
          'fine_silver_allocations',
          'fine_silver_movements',
        ]),
      );
      expect(tables, isNot(contains('invoices')));
      expect(tables, isNot(contains('payments')));
      expect(tables, isNot(contains('ledger_entries')));
      expect(tables, isNot(contains('returns')));
    },
  );

  test(
    'RATE-01..07, FINE-01..07 (errata ₹135,975.00), separation, overrides & isolation',
    () async {
      final appDb = await AppDatabase.openAtPath(inMemoryDatabasePath);
      addTearDown(appDb.close);

      final idGen = IdGenerator();
      const clock = AppClock();
      final rec = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final bizRepo = SqliteBusinessRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final custRepo = SqliteCustomerRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final rateRepo = SqliteSilverRateRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final fineRepo = SqliteFineSilverRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final orderRepo = SqliteOrderRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final prodRepo = SqliteProductRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );

      final bizA = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Biz A',
          ownerName: 'Owner',
          defaultMarkupBps: 200, // 2%
          deviceSeriesCode: 'D1',
        ),
      );
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Biz B',
          ownerName: 'Owner',
          defaultMarkupBps: 300, // 3%
          deviceSeriesCode: 'D1',
        ),
      );
      final custA = await custRepo.createCustomer(
        CustomerInput(businessId: bizA.id, businessName: 'Jodhpur Jewellers'),
      );
      final prodA = await prodRepo.createProduct(
        ProductInput(businessId: bizA.id, name: 'Ring'),
      );

      // RATE-01 & RATE-04: ₹150,000/kg + 2% markup -> ₹153,000/kg -> ₹153/g
      final rate1 = await rateRepo.recordRate(
        RecordSilverRateInput(
          businessId: bizA.id,
          baseRatePaisePerKg: 15000000,
          fetchedAtIso: DateTime.now()
              .toUtc()
              .subtract(const Duration(days: 2))
              .toIso8601String(),
        ),
      );
      expect(rate1.effectiveSellingE4PerG, 1530000);
      // RATE-06: Stale check
      expect(rate1.isStale(thresholdMinutes: 1440), isTrue);

      // RATE-07: Reject negative/zero rate
      expect(
        () => rateRepo.recordRate(
          RecordSilverRateInput(businessId: bizA.id, baseRatePaisePerKg: -100),
        ),
        throwsArgumentError,
      );

      // Rate rule toggle test: disabled -> default 2%, enabled -> custom 4%
      await rateRepo.createRateRule(
        CreateRateRuleInput(
          businessId: bizA.id,
          scopeType: RateRuleScope.customer,
          scopeId: custA.id,
          markupBps: 400,
          effectiveFrom: '2026-12-22',
        ),
      );
      expect(
        await rateRepo.resolveMarkupBps(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        200,
      );
      final settingsA = (await bizRepo.getSettings(bizA.id))!;
      await bizRepo.updateSettings(
        settingsA.copyWith(enableCustomerSpecificRates: true),
      );
      expect(
        await rateRepo.resolveMarkupBps(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        400,
      );

      // FINE-04 & RATE-05: Lock ₹150/g (₹150,000/kg), then market rises to ₹155/g
      final lock = await rateRepo.createRateLock(
        CreateRateLockInput(
          businessId: bizA.id,
          customerId: custA.id,
          lockedRatePaisePerKg: 15000000,
          totalWeightMg: 1000000,
        ),
      );
      expect(lock.lockNumber, 'RLK-D1-0001');

      // Attach lock to order
      final order = await orderRepo.createOrder(
        CreateOrderInput(
          businessId: bizA.id,
          customerId: custA.id,
          orderDate: '2026-12-22',
          rateRuleType: RateRuleType.rateLock,
          rateLockId: lock.id,
          items: [
            OrderItemInput(productId: prodA.id, targetGrossWeightMg: 500000),
          ],
        ),
      );
      expect(order.agreedSellingRateE4PerG, 1500000);

      // Market rate increases to ₹155/g — lock & order snapshot remain ₹150/g
      await rateRepo.recordRate(
        RecordSilverRateInput(
          businessId: bizA.id,
          baseRatePaisePerKg: 15500000,
        ),
      );
      final locksAfter = await rateRepo.listRateLocks(businessId: bizA.id);
      expect(locksAfter.single.lockedRateE4PerG, 1500000);

      // FINE-01 & FINE-03 (ERRATA CONFIRMED: ₹138,750 − 2% = ₹135,975.00)
      final lot1 = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: bizA.id,
          customerId: custA.id,
          grossWeightMg: 1000000, // 1000 g
          touchScaled: 92500, // 925 touch -> 925 g fine
          rateLockId: lock.id,
          deductionBps: 200, // 2% deduction
        ),
      );
      expect(lot1.fineWeightMg, 925000);
      expect(lot1.grossFineValuePaise, 13875000);
      expect(lot1.acceptedValuePaise, 13597500);

      // FINE-02 & FINE-06: Separate lot with different touch/rate
      final lot2 = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: bizA.id,
          customerId: custA.id,
          grossWeightMg: 500000, // 500 g
          touchScaled: 99900, // 999 touch -> 499.5 g fine
          agreedRateE4PerG: 1550000,
          directAcceptedValuePaise: 7700000,
          manualOverrideReason: 'Direct agreed lot settlement',
        ),
      );
      expect(lot2.fineWeightMg, 499500);
      expect(lot2.acceptedValuePaise, 7700000);

      final overrideLogs = await appDb.raw.query(
        'audit_logs',
        where: "business_id = ? AND action = 'fine_silver_value_override'",
        whereArgs: [bizA.id],
      );
      expect(overrideLogs, hasLength(1));

      // FINE-05: Partial use (allocate 300 g from lot1 -> 625 g remains)
      await fineRepo.allocateToOrder(
        AllocateFineSilverInput(
          businessId: bizA.id,
          depositId: lot1.id,
          orderId: order.id,
          consumedFineWeightMg: 300000,
        ),
      );
      final updatedLot1 = (await fineRepo.listDeposits(
        businessId: bizA.id,
      )).firstWhere((d) => d.id == lot1.id);
      expect(updatedLot1.remainingFineWeightMg, 625000);

      // FINE-07: Invalid touch rejected at repo and DB level
      expect(
        () => fineRepo.recordDeposit(
          RecordFineSilverDepositInput(
            businessId: bizA.id,
            customerId: custA.id,
            grossWeightMg: 100000,
            touchScaled: 100100,
          ),
        ),
        throwsRangeError,
      );
      expect(
        () => appDb.raw.insert('fine_silver_deposits', {
          'id': 'bad-touch',
          'business_id': bizA.id,
          'customer_id': custA.id,
          'receipt_number': 'BAD-1',
          'received_at': '2026-12-22T00:00:00Z',
          'gross_weight_mg': 100000,
          'touch_scaled': 0,
          'fine_weight_mg': 0,
          'idempotency_key': 'bad-k',
          'created_at': '2026-12-22T00:00:00Z',
          'updated_at': '2026-12-22T00:00:00Z',
        }),
        throwsA(isA<DatabaseException>()),
      );

      // Strict separation: zero shop-owned stock_movements created by fine silver!
      expect(await appDb.raw.query('stock_movements'), isEmpty);

      // Business isolation: Biz B cannot read/allocate/cancel Biz A's Phase 4 data
      expect(await rateRepo.listRateHistory(businessId: bizB.id), isEmpty);
      expect(await rateRepo.listRateRules(businessId: bizB.id), isEmpty);
      expect(await rateRepo.listRateLocks(businessId: bizB.id), isEmpty);
      expect(await fineRepo.listDeposits(businessId: bizB.id), isEmpty);
      await expectLater(
        () => rateRepo.cancelRateLock(
          businessId: bizB.id,
          rateLockId: lock.id,
          reason: 'Cross-tenant attempt',
        ),
        throwsStateError,
      );
      await expectLater(
        () => fineRepo.allocateToOrder(
          AllocateFineSilverInput(
            businessId: bizB.id,
            depositId: lot1.id,
            consumedFineWeightMg: 10000,
          ),
        ),
        throwsStateError,
      );
    },
  );
}
