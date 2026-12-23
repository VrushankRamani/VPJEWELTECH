import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/database/migrations/migration_v1.dart';
import 'package:silvershop_management/core/database/migrations/migration_v2.dart';
import 'package:silvershop_management/core/database/migrations/migration_v3.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:silvershop_management/features/manufacturing/data/sqlite_manufacturing_repository.dart';
import 'package:silvershop_management/features/orders/data/sqlite_order_repository.dart';
import 'package:silvershop_management/features/packing/data/sqlite_packing_repository.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/shared/models/manufacturing.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/packing_record.dart';
import 'package:silvershop_management/shared/models/stock_movement.dart';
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
    'v2 -> v3 preserves Phase 1 & 2 data and adds only Phase 3 tables',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p3_mig_');
      final dbPath = p.join(tempDir.path, 'phase3.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final idGen = IdGenerator();
      const clock = AppClock();
      final dbV2 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [MigrationV1(), MigrationV2()],
        enableWal: false,
      );
      final rec = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final biz =
          await SqliteBusinessRepository(
            database: dbV2,
            idGenerator: idGen,
            clock: clock,
            mutationRecorder: rec,
          ).createBusiness(
            const CreateBusinessInput(
              businessName: 'Seed Biz',
              ownerName: 'Owner',
            ),
          );
      await SqliteCustomerRepository(
        database: dbV2,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      ).createCustomer(
        CustomerInput(businessId: biz.id, businessName: 'Seed Customer'),
      );
      await SqliteProductRepository(
        database: dbV2,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      ).createProduct(ProductInput(businessId: biz.id, name: 'Silver Ring'));
      await dbV2.close();

      final dbV3 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [MigrationV1(), MigrationV2(), MigrationV3()],
        enableWal: false,
      );
      addTearDown(dbV3.close);
      expect(await dbV3.raw.getVersion(), 3);
      expect(await dbV3.raw.query('businesses'), hasLength(1));
      expect(await dbV3.raw.query('customers'), hasLength(1));
      expect(await dbV3.raw.query('products'), hasLength(1));

      final tables = (await dbV3.raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )).map((r) => r['name'] as String).toSet();
      expect(
        tables,
        containsAll([
          'orders',
          'order_items',
          'production_batches',
          'production_inputs',
          'production_outputs',
          'stock_movements',
          'packing_records',
          'document_sequences',
        ]),
      );
      expect(tables, isNot(contains('silver_rates')));
      expect(tables, isNot(contains('rate_locks')));
      expect(tables, isNot(contains('invoices')));
      expect(tables, isNot(contains('ledger_entries')));
    },
  );

  test(
    'ORD-01..04, MFG-01..03, STOCK-01/02/05, reversal, packing, and isolation',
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
      final prodRepo = SqliteProductRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final invRepo = SqliteInventoryRepository(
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
      final mfgRepo = SqliteManufacturingRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
      );
      final packRepo = SqlitePackingRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );

      final bizA = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Biz A',
          ownerName: 'Owner',
          deviceSeriesCode: 'D1',
        ),
      );
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Biz B',
          ownerName: 'Owner',
          deviceSeriesCode: 'D1',
        ),
      );

      final custA = await custRepo.createCustomer(
        CustomerInput(businessId: bizA.id, businessName: 'Jodhpur Jewellers'),
      );
      final prodA = await prodRepo.createProduct(
        ProductInput(
          businessId: bizA.id,
          name: 'Silver Ring',
          defaultTouchScaled: 92500,
        ),
      );

      // ORD-01: Create wholesale order with prefix numbering.
      final order = await orderRepo.createOrder(
        CreateOrderInput(
          businessId: bizA.id,
          customerId: custA.id,
          orderDate: '2026-12-22',
          items: [
            OrderItemInput(
              productId: prodA.id,
              quantity: 100,
              targetGrossWeightMg: 5000000, // 5 kg
              touchScaled: 92500,
            ),
          ],
        ),
      );
      expect(order.orderNumber, 'ORD-D1-0001');
      expect(order.items.single.fineWeightMg, 4625000); // 4625 g fine

      // Customer now has linked orders guard = true.
      expect(
        await custRepo.hasLinkedTransactions(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        isTrue,
      );

      // ORD-02: Edit draft order.
      final edited = await orderRepo.updateDraftOrder(
        businessId: bizA.id,
        orderId: order.id,
        orderDate: '2026-12-22',
        notes: 'Updated weight',
        items: [
          OrderItemInput(
            productId: prodA.id,
            quantity: 50,
            targetGrossWeightMg: 2000000, // 2 kg
            touchScaled: 92500,
          ),
        ],
      );
      expect(edited.totalQuantity, 50);

      // ORD-03: Confirm order.
      await orderRepo.transitionStatus(
        businessId: bizA.id,
        orderId: order.id,
        targetStatus: OrderStatus.confirmed,
      );

      // STOCK-05: Negative stock blocked by default.
      await expectLater(
        () => mfgRepo.createBatch(
          CreateBatchInput(
            businessId: bizA.id,
            orderId: order.id,
            productionDate: '2026-12-22',
            inputs: const [
              BatchInputLine(
                materialType: InputMaterialType.rawSilver,
                grossWeightMg: 1000000,
              ),
            ],
            outputs: [
              BatchOutputLine(
                outputType: OutputMaterialType.finishedGoods,
                orderItemId: edited.items.single.id,
                productId: prodA.id,
                quantity: 25,
                grossWeightMg: 900000,
              ),
            ],
            completeImmediately: true,
          ),
        ),
        throwsA(isA<NegativeStockException>()),
      );

      // Post opening raw silver receipt: 1,500 g.
      final opening = await invRepo.postMovement(
        PostStockMovementInput(
          businessId: bizA.id,
          movementDate: '2026-12-22',
          stockBucket: StockBucket.rawSilver,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          weightMg: 1500000,
          touchScaled: 99900,
        ),
      );

      // MFG-01..03, ORD-04, STOCK-01/02: partial batch with scrap, loss & unexplained diff.
      final batch = await mfgRepo.createBatch(
        CreateBatchInput(
          businessId: bizA.id,
          orderId: order.id,
          productionDate: '2026-12-22',
          inputs: const [
            BatchInputLine(
              materialType: InputMaterialType.rawSilver,
              grossWeightMg: 1000000, // 1000 g
              touchScaled: 99900,
            ),
          ],
          outputs: [
            BatchOutputLine(
              outputType: OutputMaterialType.finishedGoods,
              orderItemId: edited.items.single.id,
              productId: prodA.id,
              quantity: 25,
              grossWeightMg: 900000, // 900 g finished
              touchScaled: 92500,
            ),
            const BatchOutputLine(
              outputType: OutputMaterialType.recoverableScrap,
              grossWeightMg: 70000, // 70 g scrap
              touchScaled: 92500,
            ),
          ],
          processLossMg: 20000, // 20 g loss
          completeImmediately: true,
        ),
      );
      expect(batch.batchNumber, 'BAT-D1-0001');
      // Unexplained = 1000 - (900 + 70 + 20) = 10 g (10,000 mg), NOT auto-posted.
      expect(batch.reconciliation.unexplainedDiffMg, 10000);

      final summary = await invRepo.getBucketSummary(businessId: bizA.id);
      expect(summary[StockBucket.rawSilver]?.weightMg, 500000); // 1500 - 1000
      expect(summary[StockBucket.finishedGoods]?.weightMg, 900000);
      expect(summary[StockBucket.finishedGoods]?.quantity, 25);
      expect(summary[StockBucket.recoverableScrap]?.weightMg, 70000);

      final partialOrder = await orderRepo.getOrderById(
        businessId: bizA.id,
        orderId: order.id,
      );
      expect(partialOrder?.status, OrderStatus.partiallyReady);
      expect(partialOrder?.totalProducedQuantity, 25);

      // Override negative stock when setting enabled + audit reason supplied.
      final settingsA = (await bizRepo.getSettings(bizA.id))!;
      await bizRepo.updateSettings(
        settingsA.copyWith(allowNegativeStockOverride: true),
      );
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: bizA.id,
          movementDate: '2026-12-22',
          stockBucket: StockBucket.rawSilver,
          movementType: StockMovementType.adjustment,
          direction: MovementDirection.stockOut,
          weightMg: 600000, // drops to -100 g
          notes: 'Physical count mismatch',
          overrideReason: 'Approved owner recount',
        ),
      );
      expect(
        (await invRepo.getBucketSummary(
          businessId: bizA.id,
        ))[StockBucket.rawSilver]?.weightMg,
        -100000,
      );
      final overrideAudits = await appDb.raw.query(
        'audit_logs',
        where: "business_id = ? AND action = 'negative_stock_override'",
        whereArgs: [bizA.id],
      );
      expect(overrideAudits, hasLength(1));

      // Reversal entry restores balance without deleting history.
      await invRepo.reverseMovement(
        businessId: bizA.id,
        movementId: opening.id,
        reason: 'Entered wrong opening weight',
      );
      expect(
        (await invRepo.getBucketSummary(
          businessId: bizA.id,
        ))[StockBucket.rawSilver]?.weightMg,
        -1600000,
      );

      // Packing marks order packed with packet count & weight.
      final pack = await packRepo.recordPacking(
        RecordPackingInput(
          businessId: bizA.id,
          orderId: order.id,
          packedDate: '2026-12-22',
          packedQuantity: 25,
          packedWeightMg: 900000,
          packetCount: 2,
          status: PackingStatus.packed,
          notes: 'Boxed for pickup',
        ),
      );
      expect(pack.packetCount, 2);
      expect(
        (await orderRepo.getOrderById(
          businessId: bizA.id,
          orderId: order.id,
        ))?.status,
        OrderStatus.packed,
      );

      // Business isolation: Biz B sees none of Biz A's Phase 3 data.
      expect(await orderRepo.listOrders(businessId: bizB.id), isEmpty);
      expect(await mfgRepo.listBatches(businessId: bizB.id), isEmpty);
      expect(await invRepo.listMovements(businessId: bizB.id), isEmpty);
      expect(await packRepo.listPackingRecords(businessId: bizB.id), isEmpty);
    },
  );
}
