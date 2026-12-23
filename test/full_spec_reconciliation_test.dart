import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/backup_service.dart';
import 'package:silvershop_management/core/services/csv_exporter.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/core/services/pdf_service.dart';
import 'package:silvershop_management/features/billing/data/sqlite_invoice_repository.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/fine_silver/data/sqlite_fine_silver_repository.dart';
import 'package:silvershop_management/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:silvershop_management/features/ledger/data/sqlite_ledger_repository.dart';
import 'package:silvershop_management/features/manufacturing/data/sqlite_manufacturing_repository.dart';
import 'package:silvershop_management/features/orders/data/sqlite_order_repository.dart';
import 'package:silvershop_management/features/packing/data/sqlite_packing_repository.dart';
import 'package:silvershop_management/features/payments/data/sqlite_payment_repository.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/features/reports/data/sqlite_reports_repository.dart';
import 'package:silvershop_management/features/returns/data/sqlite_returns_repository.dart';
import 'package:silvershop_management/features/silver_rates/data/sqlite_silver_rate_repository.dart';
import 'package:silvershop_management/shared/models/business_enums.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/manufacturing.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/packing_record.dart';
import 'package:silvershop_management/shared/models/product.dart';
import 'package:silvershop_management/shared/models/returns.dart';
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
    'Master Test Case & Full Reconciliation Scenario (Steps 1–11) reconciles to the exact Rs. 0.01 and 0.001 g',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_master_');
      final dbPath = p.join(tempDir.path, 'master_test.db');
      final backupDir = Directory(p.join(tempDir.path, 'backups'));
      final safetyDir = Directory(p.join(tempDir.path, 'safety'));
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final db = await AppDatabase.openAtPath(dbPath, enableWal: true);
      var dbClosedByRestore = false;
      addTearDown(() async {
        if (!dbClosedByRestore) {
          try {
            await db.close();
          } catch (_) {}
        }
      });
      final idGen = IdGenerator();
      const clock = AppClock();
      final rec = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      const pdfService = PdfService();
      const backupService = BackupService(clock: clock);

      final bizRepo = SqliteBusinessRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final ledgerRepo = SqliteLedgerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final custRepo = SqliteCustomerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        ledgerRepository: ledgerRepo,
      );
      final prodRepo = SqliteProductRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final invRepo = SqliteInventoryRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final orderRepo = SqliteOrderRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final mfgRepo = SqliteManufacturingRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
      );
      final packRepo = SqlitePackingRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final rateRepo = SqliteSilverRateRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final fineRepo = SqliteFineSilverRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final billRepo = SqliteInvoiceRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
        ledgerRepository: ledgerRepo,
      );
      final payRepo = SqlitePaymentRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        ledgerRepository: ledgerRepo,
      );
      final retRepo = SqliteReturnsRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
        ledgerRepository: ledgerRepo,
      );
      final reportsRepo = SqliteReportsRepository(database: db);

      final todayIso = DateTime.now().toUtc().toIso8601String().substring(
        0,
        10,
      );
      final fiveDaysAgoIso = DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 5))
          .toIso8601String()
          .substring(0, 10);

      // =========================================================================
      // STEP 1: Businesses & Multi-Tenant Isolation (SEC-01..03, SEC-05, BILL-08)
      // =========================================================================
      final bizA = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Test Silver Works',
          ownerName: 'Priyank',
          city: 'Rajkot',
          state: 'Gujarat',
          enableGst: true,
          defaultGstBps: 300,
          defaultMarkupBps: 200,
          roundingPolicy: RoundingPolicy.halfUp,
          invoicePrefix: 'INV',
          deviceSeriesCode: 'D1',
        ),
      );
      final settingsA = (await bizRepo.getSettings(bizA.id))!;
      await bizRepo.updateSettings(
        settingsA.copyWith(
          gstMode: GstMode.intraState,
          defaultDeductionBps: 200,
          staleRateThresholdMinutes: 60,
          allowNegativeStockOverride: false,
        ),
      );

      // Business B (`Other Silver House`) uses device series code D2 to issue INV-D2-0001
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Other Silver House',
          ownerName: 'Other Owner',
          city: 'Rajkot',
          state: 'Gujarat',
          deviceSeriesCode: 'D2',
        ),
      );
      final secretBuyer = await custRepo.createCustomer(
        CustomerInput(
          businessId: bizB.id,
          businessName: 'Secret Buyer',
          phone: '9000000001',
        ),
      );
      final otherProd = await prodRepo.createProduct(
        ProductInput(
          businessId: bizB.id,
          sku: 'OTH-1',
          name: 'Other Bar',
          defaultTouchScaled: 100000,
        ),
      );
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: bizB.id,
          movementDate: todayIso,
          stockBucket: StockBucket.finishedGoods,
          productId: otherProd.id,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          quantity: 5,
          weightMg: 50000,
          touchScaled: 100000,
        ),
      );
      final invB = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: bizB.id,
          customerId: secretBuyer.id,
          invoiceDate: todayIso,
          isGstInvoice: false,
          gstMode: InvoiceGstMode.none,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              productId: otherProd.id,
              quantity: 1,
              grossWeightMg: 10000,
              touchScaled: 100000,
              baseRateE4PerG: 1000000,
              appliedRateE4PerG: 1000000,
            ),
          ],
        ),
      );
      expect(invB.invoiceNumber, 'INV-D2-0001');

      // Restore local device series to D1 & switch back to Business A
      await bizRepo.setDeviceSeriesCode('D1');
      await bizRepo.setActiveBusinessId(bizA.id);

      // Verify SEC-01 isolation
      expect(await custRepo.listCustomers(businessId: bizA.id), isEmpty);
      expect(await billRepo.listInvoices(businessId: bizA.id), isEmpty);

      // =========================================================================
      // STEP 2: Customers & Products (inside Test Silver Works)
      // =========================================================================
      final custA = await custRepo.createCustomer(
        CustomerInput(
          businessId: bizA.id,
          businessName: 'Jodhpur Heritage Jewellers',
          phone: '9825011111',
          city: 'Rajkot',
          state: 'Gujarat',
          openingBalancePaise: 500000, // +Rs. 5,000.00
          paymentTermsDays: 0,
        ),
      );
      final custB = await custRepo.createCustomer(
        CustomerInput(
          businessId: bizA.id,
          businessName: 'Meera Bullion',
          phone: '9825022222',
          city: 'Mumbai',
          state: 'Maharashtra',
          openingBalancePaise: 500000, // +Rs. 5,000.00
          paymentTermsDays: 15,
        ),
      );

      final catRings = await prodRepo.createCategory(
        ProductCategoryInput(businessId: bizA.id, name: 'Rings'),
      );
      final catCoins = await prodRepo.createCategory(
        ProductCategoryInput(businessId: bizA.id, name: 'Coins'),
      );
      final prodRing = await prodRepo.createProduct(
        ProductInput(
          businessId: bizA.id,
          categoryId: catRings.id,
          sku: 'RNG-925',
          name: 'Classic Silver Ring 925',
          defaultUnit: ProductUnit.piece,
          trackQuantity: true,
          defaultPieceWeightMg: 10000,
          defaultTouchScaled: 92500,
          weightBasis: WeightBasis.fine,
          defaultRateBasis: RateBasis.perGram,
          defaultMakingChargeMode: MakingChargeMode.perGram,
          defaultMakingChargePaise: 500, // Rs. 5/g
        ),
      );
      final prodCoin = await prodRepo.createProduct(
        ProductInput(
          businessId: bizA.id,
          categoryId: catCoins.id,
          sku: 'CON-1000',
          name: 'Pure Silver Coin 10g',
          defaultUnit: ProductUnit.piece,
          trackQuantity: true,
          defaultPieceWeightMg: 10000,
          defaultTouchScaled: 100000,
          weightBasis: WeightBasis.fine,
          defaultRateBasis: RateBasis.perGram,
          defaultMakingChargePaise: 0,
        ),
      );

      // =========================================================================
      // STEP 3: Opening Stock & Negative Stock Guard (STOCK-05)
      // =========================================================================
      await expectLater(
        () => invRepo.postMovement(
          PostStockMovementInput(
            businessId: bizA.id,
            movementDate: todayIso,
            stockBucket: StockBucket.rawSilver,
            movementType: StockMovementType.mfgConsumption,
            direction: MovementDirection.stockOut,
            weightMg: 100000,
            touchScaled: 99900,
          ),
        ),
        throwsA(isA<NegativeStockException>()),
      );

      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: bizA.id,
          movementDate: todayIso,
          stockBucket: StockBucket.rawSilver,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          weightMg: 2000000, // 2,000.000 g
          touchScaled: 99900, // fine 1,998.000 g
        ),
      );
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: bizA.id,
          movementDate: todayIso,
          stockBucket: StockBucket.finishedGoods,
          productId: prodCoin.id,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          quantity: 20,
          weightMg: 200000,
          touchScaled: 100000,
        ),
      );

      // =========================================================================
      // STEP 4: Order, Manufacturing & Packing (ORD-01..04, MFG-01..03, STOCK-01/02)
      // =========================================================================
      final ord1Draft = await orderRepo.createOrder(
        CreateOrderInput(
          businessId: bizA.id,
          customerId: custA.id,
          orderDate: todayIso,
          items: [
            OrderItemInput(
              productId: prodRing.id,
              quantity: 100,
              targetPieceWeightMg: 10000,
              targetGrossWeightMg: 1000000,
              touchScaled: 92500,
            ),
          ],
        ),
      );
      expect(ord1Draft.orderNumber, 'ORD-D1-0001');
      expect(ord1Draft.items.single.fineWeightMg, 925000);

      final ord1Edited = await orderRepo.updateDraftOrder(
        businessId: bizA.id,
        orderId: ord1Draft.id,
        orderDate: todayIso,
        notes: 'Verified ring specs',
        items: [
          OrderItemInput(
            productId: prodRing.id,
            quantity: 100,
            targetPieceWeightMg: 10000,
            targetGrossWeightMg: 1000000,
            touchScaled: 92500,
          ),
        ],
      );
      await orderRepo.transitionStatus(
        businessId: bizA.id,
        orderId: ord1Edited.id,
        targetStatus: OrderStatus.confirmed,
      );

      // Batch 1 (partial 60/100 pcs): 660 = 600 + 50 + 8 + 2 -> 0 g unexplained
      final b1 = await mfgRepo.createBatch(
        CreateBatchInput(
          businessId: bizA.id,
          orderId: ord1Edited.id,
          productionDate: todayIso,
          processLossMg: 8000,
          otherAdjustmentMg: 2000,
          adjustmentReason: 'Assay sample',
          inputs: const [
            BatchInputLine(
              materialType: InputMaterialType.rawSilver,
              grossWeightMg: 660000,
              touchScaled: 99900,
            ),
          ],
          outputs: [
            BatchOutputLine(
              outputType: OutputMaterialType.finishedGoods,
              orderItemId: ord1Edited.items.single.id,
              productId: prodRing.id,
              quantity: 60,
              grossWeightMg: 600000,
              touchScaled: 92500,
            ),
            const BatchOutputLine(
              outputType: OutputMaterialType.recoverableScrap,
              grossWeightMg: 50000,
              touchScaled: 92500,
            ),
          ],
          completeImmediately: true,
        ),
      );
      expect(b1.unexplainedDiffMg, 0);
      final ordMid = (await orderRepo.getOrderById(
        businessId: bizA.id,
        orderId: ord1Edited.id,
      ))!;
      expect(ordMid.items.single.producedQuantity, 60);
      expect(ordMid.status, OrderStatus.partiallyReady);
      final stockMid = await invRepo.getBucketSummary(businessId: bizA.id);
      expect(stockMid[StockBucket.rawSilver]!.weightMg, 1340000);
      expect(stockMid[StockBucket.finishedGoods]!.weightMg, 800000); // 200+600
      expect(stockMid[StockBucket.recoverableScrap]!.weightMg, 50000);

      // Batch 2 (remaining 40/100 pcs): 440 = 400 + 30 + 5 + 0 -> 5 g unexplained!
      final b2 = await mfgRepo.createBatch(
        CreateBatchInput(
          businessId: bizA.id,
          orderId: ord1Edited.id,
          productionDate: todayIso,
          processLossMg: 5000,
          inputs: const [
            BatchInputLine(
              materialType: InputMaterialType.rawSilver,
              grossWeightMg: 440000,
              touchScaled: 99900,
            ),
          ],
          outputs: [
            BatchOutputLine(
              outputType: OutputMaterialType.finishedGoods,
              orderItemId: ord1Edited.items.single.id,
              productId: prodRing.id,
              quantity: 40,
              grossWeightMg: 400000,
              touchScaled: 92500,
            ),
            const BatchOutputLine(
              outputType: OutputMaterialType.recoverableScrap,
              grossWeightMg: 30000,
              touchScaled: 92500,
            ),
          ],
          completeImmediately: true,
        ),
      );
      expect(b2.unexplainedDiffMg, 5000); // NOT auto-posted!
      final stockAfterMfg = await invRepo.getBucketSummary(businessId: bizA.id);
      expect(stockAfterMfg[StockBucket.rawSilver]!.weightMg, 900000);
      expect(stockAfterMfg[StockBucket.recoverableScrap]!.weightMg, 80000);

      // Packing
      await packRepo.recordPacking(
        RecordPackingInput(
          businessId: bizA.id,
          orderId: ord1Edited.id,
          orderItemId: ord1Edited.items.single.id,
          packedDate: todayIso,
          packedQuantity: 100,
          packedWeightMg: 1000000,
          packetCount: 4,
          status: PackingStatus.packed,
        ),
      );

      // =========================================================================
      // STEP 5: Silver Rates & Rate Lock (RATE-01..07, FINE-04)
      // =========================================================================
      final r3 = await rateRepo.recordRate(
        RecordSilverRateInput(
          businessId: bizA.id,
          baseRatePaisePerKg: 10000000, // Rs. 1,00,000/kg
          markupBpsOverride: 300, // 3%
          overrideReason: 'RATE-03 benchmark entry',
          fetchedAtIso: DateTime.now()
              .toUtc()
              .subtract(const Duration(minutes: 90))
              .toIso8601String(),
        ),
      );
      expect(r3.effectiveSellingE4PerG, 1030000); // Rs. 103.0000/g
      expect(r3.isStale(thresholdMinutes: 60), isTrue); // RATE-06

      final r2 = await rateRepo.recordRate(
        RecordSilverRateInput(
          businessId: bizA.id,
          baseRatePaisePerKg: 20000000, // Rs. 2,00,000/kg
          markupBpsOverride: 200,
          overrideReason: 'RATE-02 benchmark entry',
        ),
      );
      expect(r2.effectiveSellingE4PerG, 2040000); // Rs. 204.0000/g

      final rRound = await rateRepo.recordRate(
        RecordSilverRateInput(
          businessId: bizA.id,
          baseRatePaisePerKg: 15300005, // Rs. 1,53,000.05/kg
          markupBpsOverride: 0,
          overrideReason: 'half_up rounding check',
        ),
      );
      expect(rRound.baseRateE4PerG, 1530001); // half_up Rs. 153.0001/g

      final rActive = await rateRepo.recordRate(
        RecordSilverRateInput(
          businessId: bizA.id,
          baseRatePaisePerKg: 15000000, // Rs. 1,50,000/kg @ 2% default
        ),
      );
      expect(rActive.effectiveSellingE4PerG, 1530000); // Rs. 153.0000/g

      // RATE-07: reject negative & zero
      expect(
        () => rateRepo.recordRate(
          RecordSilverRateInput(businessId: bizA.id, baseRatePaisePerKg: -100),
        ),
        throwsArgumentError,
      );
      expect(
        () => rateRepo.recordRate(
          RecordSilverRateInput(businessId: bizA.id, baseRatePaisePerKg: 0),
        ),
        throwsArgumentError,
      );

      final lock1 = await rateRepo.createRateLock(
        CreateRateLockInput(
          businessId: bizA.id,
          customerId: custA.id,
          lockedRatePaisePerKg: 15000000, // Rs. 150/g
          totalWeightMg: 1000000,
        ),
      );
      expect(lock1.lockNumber, 'RLK-D1-0001');

      // =========================================================================
      // STEP 6: Fine Silver Account (FINE-01..07, LED-08)
      // =========================================================================
      expect(
        () => fineRepo.recordDeposit(
          RecordFineSilverDepositInput(
            businessId: bizA.id,
            customerId: custA.id,
            grossWeightMg: 100000,
            touchScaled: 100100, // 1001 -> invalid
            agreedRateE4PerG: 1500000,
          ),
        ),
        throwsArgumentError,
      );
      expect(
        () => fineRepo.recordDeposit(
          RecordFineSilverDepositInput(
            businessId: bizA.id,
            customerId: custA.id,
            grossWeightMg: 100000,
            touchScaled: -500, // negative -> invalid
            agreedRateE4PerG: 1500000,
          ),
        ),
        throwsArgumentError,
      );

      final lot1 = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: bizA.id,
          customerId: custA.id,
          grossWeightMg: 1000000,
          touchScaled: 92500,
          rateLockId: lock1.id,
          deductionBps: 200,
        ),
      );
      expect(lot1.fineWeightMg, 925000);
      expect(lot1.grossFineValuePaise, 13875000);
      expect(lot1.deductionPaise, 277500);
      expect(lot1.acceptedValuePaise, 13597500); // Rs. 1,35,975.00
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        500000, // Cash ledger untouched (LED-08)
      );

      // Receipt PDF check
      final receiptPdf = await pdfService.buildFineSilverReceiptPdf(
        deposit: lot1,
        businessName: bizA.name,
      );
      expect(utf8.decode(receiptPdf.take(5).toList()), '%PDF-');

      // Allocate 300 g from Lot 1 to ORD-D1-0001
      await fineRepo.allocateToOrder(
        AllocateFineSilverInput(
          businessId: bizA.id,
          depositId: lot1.id,
          orderId: ord1Edited.id,
          consumedFineWeightMg: 300000,
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        500000,
      );

      // Lot 2: 500 g @ 999 = 499.500 g fine @ Rs. 150/g = Rs. 74,925.00
      final lot2 = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: bizA.id,
          customerId: custA.id,
          grossWeightMg: 500000,
          touchScaled: 99900,
          agreedRateE4PerG: 1500000,
          deductionBps: 0,
        ),
      );
      expect(lot2.fineWeightMg, 499500);
      expect(lot2.acceptedValuePaise, 7492500);
      final balBeforeSettle = await fineRepo.getBalanceSummary(
        businessId: bizA.id,
        customerId: custA.id,
      );
      expect(balBeforeSettle.totalFineWeightMg, 1124500); // 625 + 499.5
      expect(balBeforeSettle.totalValuePaise, 16680000); // 91,875 + 74,925

      // =========================================================================
      // STEP 7: Invoices, Odd-Paisa GST, Immutability & Cancellation
      // =========================================================================
      final inv1 = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: bizA.id,
          customerId: custA.id,
          orderId: ord1Edited.id,
          invoiceDate: fiveDaysAgoIso,
          dueDate: fiveDaysAgoIso,
          isGstInvoice: true,
          gstMode: InvoiceGstMode.intraState,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              orderItemId: ord1Edited.items.single.id,
              productId: prodRing.id,
              hsnCode: '7113',
              quantity: 100,
              grossWeightMg: 1000000,
              touchScaled: 92500,
              baseRateE4PerG: 1500000,
              markupBps: 200,
              appliedRateE4PerG: 1530000, // Rs. 153.00/g
              makingChargePaise: 500000, // Rs. 5,000.00
              gstBps: 300,
            ),
          ],
        ),
      );
      expect(inv1.invoiceNumber, 'INV-D1-0001');
      expect(inv1.taxableValuePaise, 14652500); // Rs. 1,46,525.00
      expect(inv1.cgstPaise, 219787); // Rs. 2,197.87
      expect(inv1.sgstPaise, 219788); // Rs. 2,197.88
      expect(inv1.cgstPaise + inv1.sgstPaise, 439575);
      expect(inv1.totalPaise, 15092075); // Rs. 1,50,920.75
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        15592075, // 5,000 + 150,920.75
      );

      // Immutability check (BILL-06, RATE-05, FINE-04): spike rate + change phone
      await rateRepo.recordRate(
        RecordSilverRateInput(
          businessId: bizA.id,
          baseRatePaisePerKg: 20000000, // Rs. 204/g selling
        ),
      );
      await custRepo.updateCustomer(custA.copyWith(phone: '9825099999'));
      final inv1Reload = (await billRepo.getInvoiceById(
        businessId: bizA.id,
        invoiceId: inv1.id,
      ))!;
      expect(inv1Reload.totalPaise, 15092075);
      expect(inv1Reload.customerSnapshot['phone'], '9825011111');
      expect(inv1Reload.items.single.appliedRateE4PerG, 1530000);
      final lockReload = (await rateRepo.listRateLocks(
        businessId: bizA.id,
      )).single;
      expect(lockReload.lockedRateE4PerG, 1500000);

      // Invoice 2 (Customer B, Non-GST, CON-1000, 10 pcs @ Rs. 100/g = Rs. 10,000)
      final inv2 = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: bizA.id,
          customerId: custB.id,
          invoiceDate: todayIso,
          isGstInvoice: false,
          gstMode: InvoiceGstMode.none,
          manualRateOverrideReason: 'Agreed coin deal',
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              productId: prodCoin.id,
              quantity: 10,
              grossWeightMg: 100000,
              touchScaled: 100000,
              baseRateE4PerG: 1000000,
              appliedRateE4PerG: 1000000,
            ),
          ],
        ),
      );
      expect(inv2.invoiceNumber, 'INV-D1-0002');
      expect(inv2.totalPaise, 1000000);
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        1500000,
      );

      // Invoice 3 (Customer B, inter-state IGST 3% = Rs. 10,300 -> CANCEL BILL-07)
      final inv3 = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: bizA.id,
          customerId: custB.id,
          invoiceDate: todayIso,
          isGstInvoice: true,
          gstMode: InvoiceGstMode.interState,
          manualRateOverrideReason: 'Agreed coin deal',
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              productId: prodCoin.id,
              hsnCode: '7118',
              quantity: 10,
              grossWeightMg: 100000,
              touchScaled: 100000,
              baseRateE4PerG: 1000000,
              appliedRateE4PerG: 1000000,
              gstBps: 300,
            ),
          ],
        ),
      );
      expect(inv3.invoiceNumber, 'INV-D1-0003');
      expect(inv3.igstPaise, 30000);
      expect(inv3.cgstPaise, 0);
      expect(inv3.sgstPaise, 0);
      expect(inv3.totalPaise, 1030000);

      await billRepo.cancelIssuedInvoice(
        businessId: bizA.id,
        invoiceId: inv3.id,
        reason: 'Test cancellation BILL-07',
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        1500000,
      );
      final finAfterCancel = await invRepo.getFinishedStockByProduct(
        businessId: bizA.id,
      );
      final coinBal = finAfterCancel.firstWhere(
        (b) => b.productId == prodCoin.id,
      );
      expect(coinBal.quantity, 10);
      expect(coinBal.weightMg, 100000);

      // =========================================================================
      // STEP 8: Payments, Allocations, Reversal & Metal Settlement
      // =========================================================================
      await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: bizA.id,
          customerId: custB.id,
          paymentDate: todayIso,
          amountPaise: 800000,
          method: PaymentMethod.cash,
          allocations: [
            PaymentAllocationInput(invoiceId: inv2.id, allocatedPaise: 800000),
          ],
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        700000,
      );

      await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: bizA.id,
          customerId: custB.id,
          paymentDate: todayIso,
          amountPaise: 700000,
          method: PaymentMethod.bankTransfer,
          allocations: [
            PaymentAllocationInput(invoiceId: inv2.id, allocatedPaise: 200000),
          ],
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        0,
      );

      await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: bizA.id,
          customerId: custB.id,
          paymentDate: todayIso,
          amountPaise: 250000,
          method: PaymentMethod.upi,
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        -250000,
      );

      final tempPay = await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: bizA.id,
          customerId: custB.id,
          paymentDate: todayIso,
          amountPaise: 100000,
          method: PaymentMethod.cash,
        ),
      );
      await payRepo.reversePayment(
        businessId: bizA.id,
        paymentId: tempPay.id,
        reason: 'Wrong entry',
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        -250000,
      );

      await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: bizA.id,
          customerId: custA.id,
          paymentDate: todayIso,
          amountPaise: 8000000,
          method: PaymentMethod.upi,
          allocations: [
            PaymentAllocationInput(invoiceId: inv1.id, allocatedPaise: 8000000),
          ],
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        7592075,
      );

      // Explicit metal_settlement: 100 g @ Rs. 147/g = Rs. 14,700.00
      await fineRepo.settleToCashAccount(
        businessId: bizA.id,
        depositId: lot1.id,
        consumedFineWeightMg: 100000,
        settlementAmountPaise: 1470000,
        notes: 'Explicit settlement 100g @ Rs.147/g',
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        6122075,
      );
      final balAfterSettle = await fineRepo.getBalanceSummary(
        businessId: bizA.id,
        customerId: custA.id,
      );
      expect(balAfterSettle.totalFineWeightMg, 1024500);
      expect(balAfterSettle.totalValuePaise, 15210000);

      // =========================================================================
      // STEP 9: Returns, Inspection, Credit Notes & RET-06/RET-07
      // =========================================================================
      final rRestock = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv1.id,
          returnDate: todayIso,
          reasonCategory: ReturnReason.excess,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv1.items.single.id,
              returnedQuantity: 5,
              returnedWeightMg: 50000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: bizA.id,
          returnId: rRestock.id,
          returnItemId: rRestock.items.single.id,
          acceptedQuantity: 5,
          acceptedWeightMg: 50000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.restock,
        ),
      );

      final rRepair = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv1.id,
          returnDate: todayIso,
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv1.items.single.id,
              returnedQuantity: 3,
              returnedWeightMg: 30000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: bizA.id,
          returnId: rRepair.id,
          returnItemId: rRepair.items.single.id,
          acceptedQuantity: 3,
          acceptedWeightMg: 30000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.repair,
        ),
      );

      final rCN1 = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv1.id,
          returnDate: todayIso,
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv1.items.single.id,
              returnedQuantity: 2,
              returnedWeightMg: 20000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: bizA.id,
          returnId: rCN1.id,
          returnItemId: rCN1.items.single.id,
          acceptedQuantity: 2,
          acceptedWeightMg: 20000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.creditNote,
          creditNoteAmountPaise: 1000000, // Rs. 10,000.00
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        5122075, // Rs. 51,220.75
      );

      // RET-07: over-return (91 > 90 remaining) rejected
      await expectLater(
        () => retRepo.createReturn(
          CreateReturnInput(
            businessId: bizA.id,
            invoiceId: inv1.id,
            returnDate: todayIso,
            reasonCategory: ReturnReason.defect,
            items: [
              CreateReturnItemInput(
                invoiceItemId: inv1.items.single.id,
                returnedQuantity: 91,
                returnedWeightMg: 910000,
              ),
            ],
          ),
        ),
        throwsArgumentError,
      );

      // Customer B return: 1 pc CON-1000 -> Credit Note Rs. 1,000
      final rCN2 = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv2.id,
          returnDate: todayIso,
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv2.items.single.id,
              returnedQuantity: 1,
              returnedWeightMg: 10000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: bizA.id,
          returnId: rCN2.id,
          returnItemId: rCN2.items.single.id,
          acceptedQuantity: 1,
          acceptedWeightMg: 10000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.creditNote,
          creditNoteAmountPaise: 100000, // Rs. 1,000.00
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custB.id,
        ),
        -350000, // -Rs. 3,500.00 advance
      );

      // =========================================================================
      // STEP 10: Master Reconciliation (All 9 Reports + Statement PDF + CSV)
      // =========================================================================
      final repSales = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.salesByPeriod,
      );
      expect(repSales.summary.last.value, 'Rs. 160920.75');

      final repCustSales = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.customerWiseSales,
      );
      expect(repCustSales.summary.last.value, 'Rs. 160920.75');
      expect(
        repCustSales.rows.first[0],
        isNot('Secret Buyer'), // SEC-01
      );

      final repAgeing = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.outstandingAgeing,
      );
      expect(
        repAgeing.summary.first.value,
        'Rs. 47720.75',
      ); // 51,220.75 - 3,500

      final repPay = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.paymentCollections,
      );
      expect(repPay.summary[0].value, 'Rs. 97500.00'); // Cash/Bank/UPI
      expect(repPay.summary[1].value, 'Rs. 14700.00'); // Metal settlement
      expect(repPay.summary[2].value, 'Rs. 112200.00'); // Total posted

      final repProdStock = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.productStock,
      );
      final ringRow = repProdStock.rows.firstWhere((r) => r[1] == 'RNG-925');
      final coinRow = repProdStock.rows.firstWhere((r) => r[1] == 'CON-1000');
      expect(ringRow[2], '5');
      expect(ringRow[3], '50.000 g');
      expect(ringRow[4], '46.250 g');
      expect(coinRow[2], '10');
      expect(coinRow[3], '100.000 g');

      final repMetal = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.metalBalances,
      );
      expect(repMetal.summary[0].value, '900.000 g'); // raw silver
      expect(repMetal.summary[1].value, '1024.500 g'); // customer fine silver
      final scrapRow = repMetal.rows.firstWhere(
        (r) => r[1] == 'recoverable_scrap',
      );
      expect(scrapRow[2], '80.000 g');

      final repMfg = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.manufacturingReconciliation,
      );
      expect(repMfg.summary[0].value, '1100.000 g'); // input
      expect(repMfg.summary[1].value, '1000.000 g'); // output
      expect(repMfg.summary[2].value, '80.000 g'); // scrap
      expect(repMfg.summary[3].value, '13.000 g'); // loss
      expect(repMfg.summary[4].value, '5.000 g'); // unexplained

      final repReturns = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.returnsSummary,
      );
      expect(repReturns.rows, hasLength(4));

      final repLocks = await reportsRepo.generate(
        businessId: bizA.id,
        type: ReportType.rateLocksAndFineUsage,
      );
      expect(repLocks.summary[1].value, '1024.500 g');
      expect(repLocks.summary[2].value, 'Rs. 152100.00');

      // CSV export sanity check
      final csv = CsvExporter.encode(
        headers: repCustSales.headers,
        rows: repCustSales.rows,
      );
      expect(csv, contains('Jodhpur Heritage Jewellers'));
      expect(csv, isNot(contains('Secret Buyer')));

      // Statement PDF for Customer A
      final entriesA = await ledgerRepo.getCustomerLedger(
        businessId: bizA.id,
        customerId: custA.id,
      );
      final stmtPdf = await pdfService.buildCustomerStatementPdf(
        businessName: bizA.name,
        customerName: custA.businessName,
        entries: entriesA,
        closingBalancePaise: 5122075,
      );
      expect(utf8.decode(stmtPdf.take(5).toList()), '%PDF-');

      // =========================================================================
      // STEP 11: Backup & Restore Integrity (BK-01..05)
      // =========================================================================
      final backup = await backupService.createBackup(
        db,
        targetDirectory: backupDir,
      );
      expect(File(backup.filePath).existsSync(), isTrue);

      await custRepo.createCustomer(
        CustomerInput(businessId: bizA.id, businessName: 'TEMP DELETE ME'),
      );

      // Tampered checksum copy rejected
      final env = jsonDecode(utf8.decode(backup.bytes)) as Map<String, dynamic>;
      final badManifest = Map<String, dynamic>.from(
        env['manifest'] as Map<String, dynamic>,
      )..['sha256'] = 'badhash';
      final badBytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({'manifest': badManifest, 'db_base64': env['db_base64']}),
        ),
      );
      await expectLater(
        backupService.validateBackupBytes(badBytes),
        throwsA(isA<BackupValidationException>()),
      );

      // Restore valid original -> TEMP DELETE ME gone, Rs. 47,720.75 & 1,024.500 g preserved!
      final restored = await backupService.restoreBackup(
        currentDatabase: db,
        containerBytes: backup.bytes,
        safetyBackupDirectory: safetyDir,
      );
      dbClosedByRestore = true;
      addTearDown(() async => restored.restoredDatabase.close());
      expect(File(restored.safetyBackupPath).existsSync(), isTrue);

      final rCustRepo = SqliteCustomerRepository(
        database: restored.restoredDatabase,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final rNames = (await rCustRepo.listCustomers(
        businessId: bizA.id,
      )).map((c) => c.businessName).toList();
      expect(rNames, isNot(contains('TEMP DELETE ME')));

      final rReports = SqliteReportsRepository(
        database: restored.restoredDatabase,
      );
      expect(
        (await rReports.generate(
          businessId: bizA.id,
          type: ReportType.outstandingAgeing,
        )).summary.first.value,
        'Rs. 47720.75',
      );
      expect(
        (await rReports.generate(
          businessId: bizA.id,
          type: ReportType.metalBalances,
        )).summary[1].value,
        '1024.500 g',
      );
    },
  );

  test(
    'RET-06: Return replace outcome creates a linked draft replacement order',
    () async {
      final db = await AppDatabase.openAtPath(
        inMemoryDatabasePath,
        enableWal: false,
      );
      addTearDown(db.close);
      final idGen = IdGenerator();
      const clock = AppClock();
      final rec = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final bizRepo = SqliteBusinessRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final ledgerRepo = SqliteLedgerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final custRepo = SqliteCustomerRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        ledgerRepository: ledgerRepo,
      );
      final prodRepo = SqliteProductRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final invRepo = SqliteInventoryRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );
      final billRepo = SqliteInvoiceRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
        ledgerRepository: ledgerRepo,
      );
      final retRepo = SqliteReturnsRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
        ledgerRepository: ledgerRepo,
      );
      final orderRepo = SqliteOrderRepository(
        database: db,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );

      final biz = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Replace Biz', ownerName: 'O'),
      );
      final cust = await custRepo.createCustomer(
        CustomerInput(businessId: biz.id, businessName: 'Buyer'),
      );
      final prod = await prodRepo.createProduct(
        ProductInput(
          businessId: biz.id,
          sku: 'REP-1',
          name: 'Ring',
          defaultTouchScaled: 92500,
        ),
      );
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: biz.id,
          movementDate: '2026-12-23',
          stockBucket: StockBucket.finishedGoods,
          productId: prod.id,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          quantity: 10,
          weightMg: 100000,
          touchScaled: 92500,
        ),
      );
      final inv = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: biz.id,
          customerId: cust.id,
          invoiceDate: '2026-12-23',
          isGstInvoice: false,
          gstMode: InvoiceGstMode.none,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              productId: prod.id,
              quantity: 5,
              grossWeightMg: 50000,
              touchScaled: 92500,
              baseRateE4PerG: 1000000,
              appliedRateE4PerG: 1000000,
            ),
          ],
        ),
      );
      final ret = await retRepo.createReturn(
        CreateReturnInput(
          businessId: biz.id,
          invoiceId: inv.id,
          returnDate: '2026-12-23',
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv.items.single.id,
              returnedQuantity: 2,
              returnedWeightMg: 20000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: biz.id,
          returnId: ret.id,
          returnItemId: ret.items.single.id,
          acceptedQuantity: 2,
          acceptedWeightMg: 20000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.replace,
        ),
      );
      final updatedRet = (await retRepo.listReturns(businessId: biz.id)).single;
      expect(updatedRet.replacementOrderId, isNotNull);
      final linkedOrder = await orderRepo.getOrderById(
        businessId: biz.id,
        orderId: updatedRet.replacementOrderId!,
      );
      expect(linkedOrder, isNotNull);
      expect(linkedOrder!.status, OrderStatus.draft);
      expect(linkedOrder.totalQuantity, 2);
    },
  );
}
