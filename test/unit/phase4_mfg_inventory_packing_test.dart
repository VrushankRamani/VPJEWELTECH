import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v1.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v2.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v3.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/customers/data/sqlite_customer_repository.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:vp_silver_wholesale/features/inventory/domain/inventory_models.dart';
import 'package:vp_silver_wholesale/features/manufacturing/data/sqlite_manufacturing_repository.dart';
import 'package:vp_silver_wholesale/features/manufacturing/domain/manufacturing_calculator.dart';
import 'package:vp_silver_wholesale/features/manufacturing/domain/manufacturing_models.dart';
import 'package:vp_silver_wholesale/features/orders/data/sqlite_order_repository.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_models.dart';
import 'package:vp_silver_wholesale/features/packing/data/sqlite_packing_repository.dart';
import 'package:vp_silver_wholesale/features/packing/domain/packing_models.dart';
import 'package:vp_silver_wholesale/features/products/data/sqlite_product_repository.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/data/sqlite_silver_rate_repository.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_models.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/models/precision_values.dart';

void main() {
  late AppDatabase appDb;
  late SqliteBusinessRepository businessRepo;
  late SqliteCustomerRepository customerRepo;
  late SqliteProductRepository productRepo;
  late SqliteSilverRateRepository rateRepo;
  late SqliteOrderRepository orderRepo;
  late SqliteInventoryRepository inventoryRepo;
  late SqliteManufacturingRepository mfgRepo;
  late SqlitePackingRepository packingRepo;

  late ActiveBusinessSummary bizA;
  late ActiveBusinessSummary bizB;
  late Customer custA;
  late Product ringA;
  late Product ringB;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    final appSettings = SqliteAppSettingsRepository(appDb.db);
    businessRepo = SqliteBusinessRepository(appDb.db, appSettings);
    customerRepo = SqliteCustomerRepository(appDb.db);
    productRepo = SqliteProductRepository(appDb.db);
    rateRepo = SqliteSilverRateRepository(appDb.db);
    orderRepo = SqliteOrderRepository(appDb.db);
    inventoryRepo = SqliteInventoryRepository(appDb.db);
    mfgRepo = SqliteManufacturingRepository(appDb.db);
    packingRepo = SqlitePackingRepository(appDb.db);

    bizA = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'Alpha Silver Works',
        ownerName: 'Vrushank',
        deviceCode: 'W1',
        deviceName: 'Office PC',
        platform: DevicePlatform.windows,
        defaultSilverMarkupPctX10000: 20000,
      ),
    );
    bizB = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'Beta Bullion',
        ownerName: 'Meera',
        deviceCode: 'W1',
        deviceName: 'Beta PC',
        platform: DevicePlatform.windows,
      ),
    );

    custA = await customerRepo.createCustomer(
      businessId: bizA.business.id,
      input: const CustomerInput(
        name: 'Jodhpur Jewellers',
        phone: '9829012345',
        city: 'Jodhpur',
      ),
    );

    final catA = await productRepo.createCategory(
      businessId: bizA.business.id,
      input: const ProductCategoryInput(name: 'Silver Rings'),
    );
    final catB = await productRepo.createCategory(
      businessId: bizB.business.id,
      input: const ProductCategoryInput(name: 'Silver Rings'),
    );

    ringA = await productRepo.createProduct(
      businessId: bizA.business.id,
      input: ProductInput(
        categoryId: catA.id,
        sku: 'SR-925',
        name: 'Silver Ring 925',
        defaultTouchX100: 92500,
        rateBasis: ProductRateBasis.perGram,
      ),
    );
    ringB = await productRepo.createProduct(
      businessId: bizB.business.id,
      input: ProductInput(
        categoryId: catB.id,
        sku: 'SR-925',
        name: 'Beta Ring',
        defaultTouchX100: 92500,
        rateBasis: ProductRateBasis.perGram,
      ),
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  group('Migration v3 -> v4 upgrade', () {
    test('upgrades existing v3 DB cleanly with all Phase 4 tables', () async {
      final db = await AppDatabase.openInMemory(
        customMigrations: const [MigrationV1(), MigrationV2(), MigrationV3()],
        targetVersion: 3,
      );
      expect(await db.db.getVersion(), 3);

      // Seed a v3 business row.
      final now = DateTime.now().toUtc().toIso8601String();
      await db.db.insert('businesses', {
        'id': 'b-v3',
        'name': 'Existing V3 Business',
        'created_at': now,
        'updated_at': now,
        'row_version': 1,
        'sync_status': 'pending',
      });

      // Upgrade v3 -> v4 in place.
      await AppDatabase.runMigrations(db.db, fromVersion: 3, toVersion: 4);
      await db.db.setVersion(4);
      expect(await db.db.getVersion(), 4);

      final bizRows = await db.db.query(
        'businesses',
        where: 'id = ?',
        whereArgs: ['b-v3'],
      );
      expect(bizRows.single['name'], 'Existing V3 Business');

      final tables = await db.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tableNames = tables.map((r) => r['name'] as String).toSet();
      expect(tableNames, contains('stock_items'));
      expect(tableNames, contains('stock_movements'));
      expect(tableNames, contains('production_batches'));
      expect(tableNames, contains('production_inputs'));
      expect(tableNames, contains('production_outputs'));
      expect(tableNames, contains('packing_records'));
      await db.close();
    });
  });

  group('Inventory Management', () {
    test(
      'opening stock, received stock, adjustment, and fine weight math',
      () async {
        final raw = await inventoryRepo.createStockItem(
          businessId: bizA.business.id,
          input: const CreateStockItemInput(
            stockBucket: StockBucket.rawSilver,
            itemCode: 'RAW-925',
            itemName: 'Silver Granules 925',
            defaultTouchX100: 92500,
            lowStockThresholdMg: 500000, // 500 g
            openingQty: 1,
            openingGrossWeightMg: 1000000, // 1,000 g
          ),
          actorProfileId: bizA.profile.id,
        );
        expect(raw.availableGrossMg, 1000000);
        expect(raw.availableFineMg, 925000); // 925 g fine

        await inventoryRepo.recordMovement(
          businessId: bizA.business.id,
          input: StockAdjustmentInput(
            stockItemId: raw.id,
            movementType: StockMovementType.stockReceived,
            quantityDelta: 1,
            grossWeightDeltaMg: 500000, // +500 g
            touchX100: 92500,
            reason: 'Bullion purchase',
          ),
          actorRole: BusinessRole.owner,
          actorProfileId: bizA.profile.id,
        );

        final updated = await inventoryRepo.getItemBalance(
          businessId: bizA.business.id,
          stockItemId: raw.id,
        );
        expect(updated!.availableGrossMg, 1500000);
        expect(updated.availableFineMg, 1387500);
        expect(updated.isLowStock, isFalse);

        final movements = await inventoryRepo.listMovements(
          businessId: bizA.business.id,
          stockItemId: raw.id,
        );
        expect(movements.length, 2);
      },
    );

    test(
      'blocks negative stock for staff & requires owner override with reason',
      () async {
        final raw = await inventoryRepo.createStockItem(
          businessId: bizA.business.id,
          input: const CreateStockItemInput(
            stockBucket: StockBucket.rawSilver,
            itemCode: 'RAW-999',
            itemName: 'Fine Bar 999',
            defaultTouchX100: 99900,
            openingQty: 1,
            openingGrossWeightMg: 200000, // 200 g
          ),
        );

        // Staff cannot override negative stock.
        await expectLater(
          () => inventoryRepo.recordMovement(
            businessId: bizA.business.id,
            input: StockAdjustmentInput(
              stockItemId: raw.id,
              movementType: StockMovementType.stockAdjustment,
              quantityDelta: 0,
              grossWeightDeltaMg: -300000,
              reason: 'Trying negative',
              allowOwnerNegativeOverride: true,
              overrideReason: 'Staff attempt',
            ),
            actorRole: BusinessRole.employee,
          ),
          throwsStateError,
        );

        // Owner without override reason is blocked.
        await expectLater(
          () => inventoryRepo.recordMovement(
            businessId: bizA.business.id,
            input: StockAdjustmentInput(
              stockItemId: raw.id,
              movementType: StockMovementType.stockAdjustment,
              quantityDelta: 0,
              grossWeightDeltaMg: -300000,
              reason: 'No override flag',
            ),
            actorRole: BusinessRole.owner,
          ),
          throwsStateError,
        );

        // Owner with explicit override + reason succeeds and writes audit log.
        await inventoryRepo.recordMovement(
          businessId: bizA.business.id,
          input: StockAdjustmentInput(
            stockItemId: raw.id,
            movementType: StockMovementType.stockAdjustment,
            quantityDelta: 0,
            grossWeightDeltaMg: -300000,
            reason: 'Emergency issue',
            allowOwnerNegativeOverride: true,
            overrideReason: 'Physical bar arriving tomorrow',
          ),
          actorRole: BusinessRole.owner,
          actorProfileId: bizA.profile.id,
        );

        final bal = await inventoryRepo.getItemBalance(
          businessId: bizA.business.id,
          stockItemId: raw.id,
        );
        expect(bal!.availableGrossMg, -100000);

        final overrideLogs = await appDb.db.query(
          'audit_logs',
          where: 'business_id = ? AND action = ?',
          whereArgs: [bizA.business.id, 'stock.negative_override'],
        );
        expect(overrideLogs, hasLength(1));
      },
    );

    test(
      'stock_movements is append-only (blocks delete & data edit; allows sync metadata)',
      () async {
        final raw = await inventoryRepo.createStockItem(
          businessId: bizA.business.id,
          input: const CreateStockItemInput(
            stockBucket: StockBucket.rawSilver,
            itemCode: 'RAW-IMM',
            itemName: 'Immutable Stock',
            defaultTouchX100: 92500,
            openingQty: 1,
            openingGrossWeightMg: 100000,
          ),
        );
        final mov = (await inventoryRepo.listMovements(
          businessId: bizA.business.id,
          stockItemId: raw.id,
        )).single;

        // Business data update must fail.
        await expectLater(
          () => appDb.db.update(
            'stock_movements',
            {'gross_weight_delta_mg': 999999},
            where: 'id = ?',
            whereArgs: [mov.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Delete must fail.
        await expectLater(
          () => appDb.db.delete(
            'stock_movements',
            where: 'id = ?',
            whereArgs: [mov.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Sync metadata update must succeed.
        final updatedCount = await appDb.db.update(
          'stock_movements',
          {
            'sync_status': 'synced',
            'server_updated_at': '2026-12-22T12:00:00Z',
          },
          where: 'id = ?',
          whereArgs: [mov.id],
        );
        expect(updatedCount, 1);
      },
    );

    test('enforces strict business isolation for inventory items', () async {
      await inventoryRepo.createStockItem(
        businessId: bizA.business.id,
        input: const CreateStockItemInput(
          stockBucket: StockBucket.rawSilver,
          itemCode: 'RAW-A',
          itemName: 'Alpha Silver',
          openingGrossWeightMg: 500000,
        ),
      );
      final bizBItems = await inventoryRepo.listBalances(
        businessId: bizB.business.id,
      );
      expect(bizBItems, isEmpty);
    });
  });

  group('Manufacturing & Critical Reconciliation Regression', () {
    test(
      'CRITICAL REGRESSION: 925 - 921.5 - 2.7 = 0.8 g unexplained (never auto-posted as loss)',
      () async {
        final raw = await inventoryRepo.createStockItem(
          businessId: bizA.business.id,
          input: const CreateStockItemInput(
            stockBucket: StockBucket.rawSilver,
            itemCode: 'RAW-REG',
            itemName: 'Granules 925',
            defaultTouchX100: 92500,
            openingGrossWeightMg: 1000000, // 1,000 g
          ),
        );

        expect(
          ManufacturingCalculator.fineWeightMg(
            grossWeightMg: 1000000,
            touchX100: 92500,
          ),
          925000,
        );

        var batch = await mfgRepo.createBatch(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateBatchInput(
            productId: ringA.id,
            plannedQty: 100,
            plannedGrossWeightMg: 970000,
            plannedTouchX100: 95000,
            reconciliationBasis: ReconciliationBasis.fineWeight,
          ),
          actorProfileId: bizA.profile.id,
        );

        batch = await mfgRepo.startBatch(
          businessId: bizA.business.id,
          batchId: batch.id,
          actorProfileId: bizA.profile.id,
        );
        expect(batch.status, BatchStatus.inProgress);

        // Raw input: 1,000 g gross @ 925 touch = 925 g fine.
        batch = await mfgRepo.addInput(
          businessId: bizA.business.id,
          batchId: batch.id,
          input: AddBatchInputParams(
            stockItemId: raw.id,
            grossWeightMg: 1000000,
            touchX100: 92500,
          ),
        );
        // Finished output: 970 g gross @ 950 touch = 921.5 g fine.
        batch = await mfgRepo.addOutput(
          businessId: bizA.business.id,
          batchId: batch.id,
          output: AddBatchOutputParams(
            outputType: ProductionOutputType.finishedGoods,
            productId: ringA.id,
            quantity: 100,
            grossWeightMg: 970000,
            touchX100: 95000,
          ),
        );
        // Recoverable scrap: 3 g gross @ 900 touch = 2.7 g fine.
        batch = await mfgRepo.addOutput(
          businessId: bizA.business.id,
          batchId: batch.id,
          output: const AddBatchOutputParams(
            outputType: ProductionOutputType.recoverableScrap,
            quantity: 0,
            grossWeightMg: 3000,
            touchX100: 90000,
          ),
        );

        expect(batch.totalInputFineMg, 925000);
        expect(batch.totalOutputFineMg, 921500);
        expect(batch.recoverableScrapFineMg, 2700);
        expect(batch.processLossFineMg, 0); // NOT auto-posted as loss!
        expect(batch.unexplainedFineDiffMg, 800); // 0.8 g = 800 mg!
        expect(batch.unexplainedGrossDiffMg, 27000); // 1000 - 970 - 3 = 27 g

        // Classify 0.8 g explicitly as confirmed process loss with reason.
        batch = await mfgRepo.updateReconciliation(
          businessId: bizA.business.id,
          batchId: batch.id,
          classification: const ReconciliationClassification(
            processLossGrossMg: 27000,
            processLossFineMg: 800,
            reason: 'Verified melting & filing loss',
          ),
          actorProfileId: bizA.profile.id,
        );
        expect(batch.processLossFineMg, 800);
        expect(batch.unexplainedFineDiffMg, 0);
        expect(batch.unexplainedGrossDiffMg, 0);

        // Complete batch atomically.
        batch = await mfgRepo.completeBatch(
          businessId: bizA.business.id,
          batchId: batch.id,
          actorRole: BusinessRole.owner,
          actorProfileId: bizA.profile.id,
        );
        expect(batch.status, BatchStatus.completed);

        // Raw silver consumed to 0.
        final rawAfter = await inventoryRepo.getItemBalance(
          businessId: bizA.business.id,
          stockItemId: raw.id,
        );
        expect(rawAfter!.availableGrossMg, 0);

        // Finished goods & recoverable scrap stock created.
        final balances = await inventoryRepo.listBalances(
          businessId: bizA.business.id,
        );
        final finished = balances.singleWhere(
          (b) => b.stockBucket == StockBucket.finishedGoods,
        );
        expect(finished.availableQty, 100);
        expect(finished.availableGrossMg, 970000);
        expect(finished.availableFineMg, 921500);

        final scrap = balances.singleWhere(
          (b) => b.stockBucket == StockBucket.recoverableScrap,
        );
        expect(scrap.availableGrossMg, 3000);
        expect(scrap.availableFineMg, 2700);
        expect(scrap.sourceBatchId, batch.id);

        // Double completion must fail (prevents double stock consumption).
        await expectLater(
          () => mfgRepo.completeBatch(
            businessId: bizA.business.id,
            batchId: batch.id,
            actorRole: BusinessRole.owner,
          ),
          throwsStateError,
        );

        // Completed batch immutability trigger rejects direct edit.
        await expectLater(
          () => appDb.db.update(
            'production_batches',
            {'notes': 'tampered'},
            where: 'id = ?',
            whereArgs: [batch.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Reuse the recoverable scrap in a second batch.
        var batch2 = await mfgRepo.createBatch(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateBatchInput(
            productId: ringA.id,
            plannedQty: 1,
            plannedGrossWeightMg: 3000,
          ),
        );
        batch2 = await mfgRepo.addInput(
          businessId: bizA.business.id,
          batchId: batch2.id,
          input: AddBatchInputParams(
            stockItemId: scrap.id,
            grossWeightMg: 3000,
            touchX100: 90000,
          ),
        );
        batch2 = await mfgRepo.addOutput(
          businessId: bizA.business.id,
          batchId: batch2.id,
          output: AddBatchOutputParams(
            outputType: ProductionOutputType.finishedGoods,
            productId: ringA.id,
            quantity: 1,
            grossWeightMg: 3000,
            touchX100: 90000,
          ),
        );
        await mfgRepo.completeBatch(
          businessId: bizA.business.id,
          batchId: batch2.id,
          actorRole: BusinessRole.owner,
        );
        final scrapAfter = await inventoryRepo.getItemBalance(
          businessId: bizA.business.id,
          stockItemId: scrap.id,
        );
        expect(scrapAfter!.availableGrossMg, 0);
      },
    );

    test(
      'links confirmed order, rejects draft order, rolls back insufficient stock, supports cancel',
      () async {
        // Save a rate and create a draft + confirmed order.
        final now = DateTime.utc(2026, 12, 22, 10, 0);
        final rate = await rateRepo.addRate(
          businessId: bizA.business.id,
          input: CreateSilverRateInput(
            rateValue: 15000000,
            inputUnit: RateInputUnit.kg,
            source: 'Desk',
            effectiveAt: now,
            markupPctX10000: 20000,
            fineDeductionPctX10000: 20000,
            fineDeductionBasis: FineDeductionBasis.rate,
            roundingMode: RoundingMode.halfUp,
          ),
        );

        final draftOrder = await orderRepo.createOrder(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          confirmImmediately: false,
          input: OrderInput(
            customerId: custA.id,
            orderDate: now,
            ratePolicy: OrderRatePolicy.atOrderConfirmation,
            silverRateId: rate.id,
            baseRatePaisePerKg: rate.baseRatePaisePerKg,
            markupPctX10000: rate.markupPctX10000,
            fineRateMicroInrPerG: rate.fineRateMicroInrPerG,
            rateSource: rate.source,
            rateEffectiveAt: now,
            roundingMode: RoundingMode.halfUp,
            items: [
              OrderLineInput(
                productId: ringA.id,
                quantity: 10,
                grossWeightMg: 50000,
                touchX100: 92500,
                pricingBasis: ProductRateBasis.perGram,
              ),
            ],
          ),
        );

        // Linking a draft order must fail.
        await expectLater(
          () => mfgRepo.createBatch(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            input: CreateBatchInput(
              orderId: draftOrder.id,
              productId: ringA.id,
              plannedQty: 10,
              plannedGrossWeightMg: 50000,
            ),
          ),
          throwsStateError,
        );

        // Confirm order and link batch.
        final confirmedOrder = await orderRepo.confirmOrder(
          businessId: bizA.business.id,
          orderId: draftOrder.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
        );
        final batch = await mfgRepo.createBatch(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateBatchInput(
            orderId: confirmedOrder.id,
            productId: ringA.id,
            plannedQty: 10,
            plannedGrossWeightMg: 50000,
          ),
        );
        expect(batch.orderNumber, confirmedOrder.orderNumber);
        expect(batch.customerName, custA.name);

        // Cross-business product blocked.
        await expectLater(
          () => mfgRepo.createBatch(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            input: CreateBatchInput(
              productId: ringB.id,
              plannedQty: 1,
              plannedGrossWeightMg: 1000,
            ),
          ),
          throwsArgumentError,
        );

        // Insufficient stock rolls back completion atomically.
        final smallRaw = await inventoryRepo.createStockItem(
          businessId: bizA.business.id,
          input: const CreateStockItemInput(
            stockBucket: StockBucket.rawSilver,
            itemCode: 'RAW-SMALL',
            itemName: 'Small Raw',
            defaultTouchX100: 92500,
            openingGrossWeightMg: 10000, // 10 g only
          ),
        );
        await mfgRepo.addInput(
          businessId: bizA.business.id,
          batchId: batch.id,
          input: AddBatchInputParams(
            stockItemId: smallRaw.id,
            grossWeightMg: 50000, // needs 50 g
            touchX100: 92500,
          ),
        );
        await mfgRepo.addOutput(
          businessId: bizA.business.id,
          batchId: batch.id,
          output: AddBatchOutputParams(
            outputType: ProductionOutputType.finishedGoods,
            productId: ringA.id,
            quantity: 10,
            grossWeightMg: 50000,
            touchX100: 92500,
          ),
        );

        await expectLater(
          () => mfgRepo.completeBatch(
            businessId: bizA.business.id,
            batchId: batch.id,
            actorRole: BusinessRole.employee,
          ),
          throwsStateError,
        );
        // Verify batch stayed editable and stock was untouched.
        final stillOpen = await mfgRepo.getBatchById(
          businessId: bizA.business.id,
          batchId: batch.id,
        );
        expect(stillOpen!.status, BatchStatus.planned);
        final smallAfter = await inventoryRepo.getItemBalance(
          businessId: bizA.business.id,
          stockItemId: smallRaw.id,
        );
        expect(smallAfter!.availableGrossMg, 10000);

        // Cancel with reason works.
        final cancelled = await mfgRepo.cancelBatch(
          businessId: bizA.business.id,
          batchId: batch.id,
          reason: 'Order modified by customer',
        );
        expect(cancelled.status, BatchStatus.cancelled);
        expect(cancelled.cancellationReason, 'Order modified by customer');
      },
    );
  });

  group('Packing Management', () {
    test(
      'supports partial packing, blocks overpacking, updates status, never alters stock',
      () async {
        final raw = await inventoryRepo.createStockItem(
          businessId: bizA.business.id,
          input: const CreateStockItemInput(
            stockBucket: StockBucket.rawSilver,
            itemCode: 'RAW-PK',
            itemName: 'Granules for Packing',
            defaultTouchX100: 92500,
            openingGrossWeightMg: 1000000,
          ),
        );

        var batch = await mfgRepo.createBatch(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateBatchInput(
            productId: ringA.id,
            plannedQty: 100,
            plannedGrossWeightMg: 1000000,
          ),
        );
        batch = await mfgRepo.addInput(
          businessId: bizA.business.id,
          batchId: batch.id,
          input: AddBatchInputParams(
            stockItemId: raw.id,
            grossWeightMg: 1000000,
            touchX100: 92500,
          ),
        );
        batch = await mfgRepo.addOutput(
          businessId: bizA.business.id,
          batchId: batch.id,
          output: AddBatchOutputParams(
            outputType: ProductionOutputType.finishedGoods,
            productId: ringA.id,
            quantity: 100,
            grossWeightMg: 1000000,
            touchX100: 92500,
          ),
        );
        batch = await mfgRepo.completeBatch(
          businessId: bizA.business.id,
          batchId: batch.id,
          actorRole: BusinessRole.owner,
        );

        final movementsBefore = (await appDb.db.query(
          'stock_movements',
          where: 'business_id = ?',
          whereArgs: [bizA.business.id],
        )).length;

        final packable = await packingRepo.listPackableOutputs(
          bizA.business.id,
        );
        expect(packable, hasLength(1));
        final outId = packable.single.outputId;

        // First partial packing: 60 of 100 pcs.
        final p1 = await packingRepo.createPackingRecord(
          businessId: bizA.business.id,
          input: CreatePackingInput(
            productionOutputId: outId,
            packedQty: 60,
            packedGrossWeightMg: 600000,
            packetCount: 3,
            status: PackingStatus.inProgress,
            notes: 'Box 1-3',
          ),
        );
        expect(p1.packingNumber, endsWith('-01'));

        var afterP1 = (await packingRepo.listPackableOutputs(
          bizA.business.id,
        )).single;
        expect(afterP1.packedQty, 60);
        expect(afterP1.remainingQty, 40);
        expect(afterP1.remainingWeightMg, 400000);
        expect(afterP1.isFullyPacked, isFalse);

        // Overpacking (41 pcs when only 40 remain) must be rejected.
        await expectLater(
          () => packingRepo.createPackingRecord(
            businessId: bizA.business.id,
            input: CreatePackingInput(
              productionOutputId: outId,
              packedQty: 41,
              packedGrossWeightMg: 400000,
            ),
          ),
          throwsStateError,
        );

        // Second packing: remaining 40 pcs.
        final p2 = await packingRepo.createPackingRecord(
          businessId: bizA.business.id,
          input: CreatePackingInput(
            productionOutputId: outId,
            packedQty: 40,
            packedGrossWeightMg: 400000,
            packetCount: 2,
            status: PackingStatus.completed,
          ),
        );
        expect(p2.packingNumber, endsWith('-02'));

        final afterP2 = (await packingRepo.listPackableOutputs(
          bizA.business.id,
        )).single;
        expect(afterP2.remainingQty, 0);
        expect(afterP2.remainingWeightMg, 0);
        expect(afterP2.isFullyPacked, isTrue);

        // Status transition on p1.
        final p1Done = await packingRepo.updatePackingStatus(
          businessId: bizA.business.id,
          packingId: p1.id,
          status: PackingStatus.completed,
        );
        expect(p1Done.status, PackingStatus.completed);

        // Packing must NEVER create or modify stock_movements.
        final movementsAfter = (await appDb.db.query(
          'stock_movements',
          where: 'business_id = ?',
          whereArgs: [bizA.business.id],
        )).length;
        expect(movementsAfter, movementsBefore);

        // Cross-business isolation.
        expect(
          await packingRepo.listPackableOutputs(bizB.business.id),
          isEmpty,
        );
      },
    );
  });
}
