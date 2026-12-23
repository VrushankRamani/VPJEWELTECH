import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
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
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/manufacturing.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/packing_record.dart';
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
    'End-to-end wholesale UAT reconciles stock, manufacturing, fine silver, immutable GST invoice, payment, return/credit note, dues & reports',
    () async {
      final db = await AppDatabase.openAtPath(
        inMemoryDatabasePath,
        enableWal: false,
      );
      addTearDown(() async => db.close());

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

      // 1. Business setup
      final biz = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Shree Silver Mfg',
          ownerName: 'Priyank',
          gstin: '24ABCDE1234F1Z5',
          state: 'Gujarat',
          enableGst: true,
          defaultGstBps: 300,
          defaultMarkupBps: 200, // 2%
          deviceSeriesCode: 'D1',
        ),
      );

      // 2. Customer with Rs. 5,000 opening balance
      final customer = await custRepo.createCustomer(
        CustomerInput(
          businessId: biz.id,
          businessName: 'Jaipur Wholesale Jewellers',
          phone: '9876543210',
          state: 'Gujarat',
          openingBalancePaise: 500000, // Rs. 5,000
          paymentTermsDays: 15,
        ),
      );

      // 3. Product (925 sterling anklet)
      final product = await prodRepo.createProduct(
        ProductInput(
          businessId: biz.id,
          name: 'Payal Classic 925',
          sku: 'PYL-925',
          defaultTouchScaled: 92500,
        ),
      );

      // 4. Raw silver opening stock (1000 g @ 999)
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: biz.id,
          movementDate: '2026-12-20',
          stockBucket: StockBucket.rawSilver,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          weightMg: 1000000,
          touchScaled: 99900,
          notes: 'Opening bullion bar',
        ),
      );

      // 5. Order: 10 pcs, 500 g gross @ 925 touch
      final order = await orderRepo.createOrder(
        CreateOrderInput(
          businessId: biz.id,
          customerId: customer.id,
          orderDate: '2026-12-20',
          items: [
            OrderItemInput(
              productId: product.id,
              quantity: 10,
              targetGrossWeightMg: 500000,
              touchScaled: 92500,
            ),
          ],
        ),
      );
      await orderRepo.transitionStatus(
        businessId: biz.id,
        orderId: order.id,
        targetStatus: OrderStatus.confirmed,
      );

      // 6. Manufacturing batch: 550 g raw input -> 500 g finished (10 pcs) + 45 g scrap + 5 g loss
      final batch = await mfgRepo.createBatch(
        CreateBatchInput(
          businessId: biz.id,
          orderId: order.id,
          productionDate: '2026-12-20',
          processLossMg: 5000,
          inputs: const [
            BatchInputLine(
              materialType: InputMaterialType.rawSilver,
              grossWeightMg: 550000,
              touchScaled: 99900,
            ),
          ],
          outputs: [
            BatchOutputLine(
              outputType: OutputMaterialType.finishedGoods,
              orderItemId: order.items.single.id,
              productId: product.id,
              quantity: 10,
              grossWeightMg: 500000,
              touchScaled: 92500,
            ),
            const BatchOutputLine(
              outputType: OutputMaterialType.recoverableScrap,
              grossWeightMg: 45000,
              touchScaled: 92500,
            ),
          ],
          completeImmediately: true,
        ),
      );
      expect(batch.unexplainedDiffMg, 0);

      // 7. Packing record (10 pcs, 500 g, 2 boxes)
      await packRepo.recordPacking(
        RecordPackingInput(
          businessId: biz.id,
          orderId: order.id,
          orderItemId: order.items.single.id,
          packedDate: '2026-12-21',
          packedQuantity: 10,
          packedWeightMg: 500000,
          packetCount: 2,
          status: PackingStatus.packed,
        ),
      );

      // 8. Silver rate Rs. 150,000/kg + rate lock + fine-silver deposit (1000 g @ 925 = 925 g fine)
      await rateRepo.recordRate(
        RecordSilverRateInput(businessId: biz.id, baseRatePaisePerKg: 15000000),
      );
      final lock = await rateRepo.createRateLock(
        CreateRateLockInput(
          businessId: biz.id,
          customerId: customer.id,
          lockedRatePaisePerKg: 15000000,
          totalWeightMg: 1000000,
        ),
      );
      final deposit = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: biz.id,
          customerId: customer.id,
          grossWeightMg: 1000000,
          touchScaled: 92500,
          rateLockId: lock.id,
          deductionBps: 200, // 2% deduction
        ),
      );
      expect(deposit.fineWeightMg, 925000);
      expect(
        deposit.acceptedValuePaise,
        13597500,
      ); // FINE-03 exact errata value!

      // 9. Issue GST invoice for 10 pcs / 500 g @ 925 touch = 462.5 g fine * Rs. 100/g = Rs. 46,250 + 3% GST (Rs. 1,387.50) = Rs. 47,637.50
      final invoice = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: biz.id,
          customerId: customer.id,
          orderId: order.id,
          invoiceDate: '2026-12-21',
          dueDate: '2027-01-05',
          isGstInvoice: true,
          gstMode: InvoiceGstMode.intraState,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              orderItemId: order.items.single.id,
              productId: product.id,
              hsnCode: '7113',
              quantity: 10,
              grossWeightMg: 500000,
              touchScaled: 92500,
              baseRateE4PerG: 1000000, // Rs. 100/g
              markupBps: 0,
              appliedRateE4PerG: 1000000,
              gstBps: 300,
            ),
          ],
        ),
      );
      expect(invoice.totalPaise, 4763750); // Rs. 47,637.50 (fine weight basis)
      expect(invoice.cgstPaise + invoice.sgstPaise, 138750);

      // Change live silver rate -> issued invoice snapshot MUST remain unchanged.
      await rateRepo.recordRate(
        RecordSilverRateInput(businessId: biz.id, baseRatePaisePerKg: 20000000),
      );
      final reloadedInv = await billRepo.getInvoiceById(
        businessId: biz.id,
        invoiceId: invoice.id,
      );
      expect(reloadedInv!.totalPaise, 4763750);

      // 10. Partial payment Rs. 20,000 allocated to invoice
      await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: biz.id,
          customerId: customer.id,
          paymentDate: '2026-12-22',
          amountPaise: 2000000,
          method: PaymentMethod.upi,
          referenceNo: 'UPI-UAT-1',
          allocations: [
            PaymentAllocationInput(
              invoiceId: invoice.id,
              allocatedPaise: 2000000,
            ),
          ],
        ),
      );

      // 11. Two returns of 1 pc (50 g) each:
      //     Return A -> inspected & restocked (+1 pc finished stock)
      //     Return B -> inspected & resolved with Rs. 5,000 credit note (reduces ledger)
      final retRestock = await retRepo.createReturn(
        CreateReturnInput(
          businessId: biz.id,
          invoiceId: invoice.id,
          returnDate: '2026-12-22',
          reasonCategory: ReturnReason.excess,
          items: [
            CreateReturnItemInput(
              invoiceItemId: invoice.items.single.id,
              returnedQuantity: 1,
              returnedWeightMg: 50000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: biz.id,
          returnId: retRestock.id,
          returnItemId: retRestock.items.single.id,
          acceptedQuantity: 1,
          acceptedWeightMg: 50000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.restock,
        ),
      );

      final retCredit = await retRepo.createReturn(
        CreateReturnInput(
          businessId: biz.id,
          invoiceId: invoice.id,
          returnDate: '2026-12-22',
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: invoice.items.single.id,
              returnedQuantity: 1,
              returnedWeightMg: 50000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: biz.id,
          returnId: retCredit.id,
          returnItemId: retCredit.items.single.id,
          acceptedQuantity: 1,
          acceptedWeightMg: 50000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.creditNote,
          creditNoteAmountPaise: 500000, // Rs. 5,000
          inspectionNotes: 'Defective clasp return credit',
        ),
      );

      // 12. Verify EXACT reconciliation across Ledger, Dues, Stock, Fine Silver & Reports!
      // Ledger balance = 5,000 (OB) + 47,637.50 (Inv) - 20,000 (Pay) - 5,000 (CN) = Rs. 27,637.50
      final dues = await ledgerRepo.getCustomerDuesList(businessId: biz.id);
      expect(dues, hasLength(1));
      expect(dues.single.outstandingPaise, 2763750);

      // Stock: Raw = 1000g - 550g = 450g; Scrap = 45g; Finished = 10 - 10 + 1 restock = 1 pc (50g)
      final stock = await invRepo.getBucketSummary(businessId: biz.id);
      expect(stock[StockBucket.rawSilver]!.weightMg, 450000);
      expect(stock[StockBucket.recoverableScrap]!.weightMg, 45000);
      expect(stock[StockBucket.finishedGoods]!.quantity, 1);
      expect(stock[StockBucket.finishedGoods]!.weightMg, 50000);

      // Customer Fine Silver stays strictly SEPARATE from cash ledger (`LED-08`).
      final fineBal = await fineRepo.getBalanceSummary(businessId: biz.id);
      expect(fineBal.totalFineWeightMg, 925000);

      // Verify Reports match every single figure!
      final salesRep = await reportsRepo.generate(
        businessId: biz.id,
        type: ReportType.salesByPeriod,
      );
      expect(salesRep.summary.last.value, 'Rs. 47637.50');

      final ageingRep = await reportsRepo.generate(
        businessId: biz.id,
        type: ReportType.outstandingAgeing,
      );
      expect(ageingRep.summary.first.value, 'Rs. 27637.50');

      final payRep = await reportsRepo.generate(
        businessId: biz.id,
        type: ReportType.paymentCollections,
      );
      expect(payRep.summary.first.value, 'Rs. 20000.00');

      final metalRep = await reportsRepo.generate(
        businessId: biz.id,
        type: ReportType.metalBalances,
      );
      expect(metalRep.summary[0].value, '450.000 g'); // shop raw silver
      expect(metalRep.summary[1].value, '925.000 g'); // customer fine silver

      final prodStockRep = await reportsRepo.generate(
        businessId: biz.id,
        type: ReportType.productStock,
      );
      expect(prodStockRep.summary[0].value, '1'); // 1 pc finished
      expect(prodStockRep.summary[1].value, '50.000 g'); // 50 g finished
    },
  );
}
