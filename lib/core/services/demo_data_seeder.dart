import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/billing/application/billing_providers.dart';
import '../../features/billing/data/sqlite_invoice_repository.dart';
import '../../features/business_setup/application/business_providers.dart';
import '../../features/customers/application/customer_providers.dart';
import '../../features/fine_silver/application/fine_silver_providers.dart';
import '../../features/fine_silver/data/sqlite_fine_silver_repository.dart';
import '../../features/inventory/application/inventory_providers.dart';
import '../../features/inventory/data/sqlite_inventory_repository.dart';
import '../../features/ledger/application/ledger_providers.dart';
import '../../features/manufacturing/application/manufacturing_providers.dart';
import '../../features/manufacturing/data/sqlite_manufacturing_repository.dart';
import '../../features/orders/application/order_providers.dart';
import '../../features/orders/data/sqlite_order_repository.dart';
import '../../features/packing/application/packing_providers.dart';
import '../../features/packing/data/sqlite_packing_repository.dart';
import '../../features/payments/application/payment_providers.dart';
import '../../features/payments/data/sqlite_payment_repository.dart';
import '../../features/products/application/product_providers.dart';
import '../../features/reports/application/reports_providers.dart';
import '../../features/returns/application/returns_providers.dart';
import '../../features/returns/data/sqlite_returns_repository.dart';
import '../../features/silver_rates/application/silver_rate_providers.dart';
import '../../features/silver_rates/data/sqlite_silver_rate_repository.dart';
import '../../shared/models/business_enums.dart';
import '../../shared/models/finance.dart';
import '../../shared/models/invoice.dart';
import '../../shared/models/manufacturing.dart';
import '../../shared/models/order.dart';
import '../../shared/models/packing_record.dart';
import '../../shared/models/product.dart';
import '../../shared/models/returns.dart';
import '../../shared/models/silver_rate.dart';
import '../../shared/models/stock_movement.dart';
import '../../shared/repositories/business_repository.dart';
import '../../shared/repositories/customer_repository.dart';
import '../../shared/repositories/product_repository.dart';

/// Seeds 1 realistic, reconciling sample entry across every module (marked
/// `DEMO`) so users can walk through the entire wholesale workflow during
/// demos or college viva presentations.
///
/// Idempotent per business: checks for SKU `DEMO-PYL-925` before inserting.
class DemoDataSeeder {
  const DemoDataSeeder._();

  static Future<String> seedSampleWorkflow(WidgetRef ref) async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) {
      throw StateError('Create or select a business first.');
    }

    final db = ref.read(appDatabaseProvider);
    final existing = await db.raw.query(
      'products',
      columns: ['id'],
      where: 'business_id = ? AND sku = ?',
      whereArgs: [businessId, 'DEMO-PYL-925'],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return 'Demo sample data is already loaded for this business.';
    }

    final owner = await ref
        .read(businessRepositoryProvider)
        .getLocalOwnerProfile();
    final actorId = owner?.id;
    final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
    final dueDate = DateTime.now()
        .toUtc()
        .add(const Duration(days: 15))
        .toIso8601String()
        .substring(0, 10);

    final custRepo = ref.read(customerRepositoryProvider);
    final prodRepo = ref.read(productRepositoryProvider);
    final invRepo = ref.read(inventoryRepositoryProvider);
    final orderRepo = ref.read(orderRepositoryProvider);
    final mfgRepo = ref.read(manufacturingRepositoryProvider);
    final packRepo = ref.read(packingRepositoryProvider);
    final rateRepo = ref.read(silverRateRepositoryProvider);
    final fineRepo = ref.read(fineSilverRepositoryProvider);
    final billRepo = ref.read(invoiceRepositoryProvider);
    final payRepo = ref.read(paymentRepositoryProvider);
    final retRepo = ref.read(returnsRepositoryProvider);

    // 1. Customer (Rs. 5,000 opening balance)
    final customer = await custRepo.createCustomer(
      CustomerInput(
        businessId: businessId,
        customerCode: 'DEMO-C01',
        businessName: 'Jaipur Royal Jewellers (DEMO)',
        contactPerson: 'Rajesh Sharma',
        phone: '9876543210',
        city: 'Jaipur',
        state: 'Rajasthan',
        pinCode: '302001',
        billingAddress: '42 Johari Bazar, Jaipur',
        openingBalancePaise: 500000,
        creditLimitPaise: 25000000,
        paymentTermsDays: 15,
        notes: 'Sample wholesale buyer for viva / demo walkthrough.',
      ),
      actorProfileId: actorId,
    );

    // 2. Category + Product (925 sterling anklet)
    final category = await prodRepo.createCategory(
      ProductCategoryInput(
        businessId: businessId,
        name: 'Silver Anklets (DEMO)',
        description: 'Sample 925 sterling wholesale jewellery category.',
      ),
      actorProfileId: actorId,
    );
    final product = await prodRepo.createProduct(
      ProductInput(
        businessId: businessId,
        categoryId: category.id,
        sku: 'DEMO-PYL-925',
        name: 'Payal Classic 925 (DEMO)',
        description: 'Traditional sterling anklet pair (50 g/pair).',
        defaultTouchScaled: 92500,
        defaultPieceWeightMg: 50000,
        defaultMakingChargePaise: 0,
      ),
      actorProfileId: actorId,
    );

    // 3. Opening Raw Silver (1,000 g @ 999 touch)
    await invRepo.postMovement(
      PostStockMovementInput(
        businessId: businessId,
        movementDate: today,
        stockBucket: StockBucket.rawSilver,
        movementType: StockMovementType.opening,
        direction: MovementDirection.stockIn,
        weightMg: 1000000,
        touchScaled: 99900,
        notes: 'DEMO opening bullion bar (1 kg @ 999)',
      ),
      actorProfileId: actorId,
    );

    // 4. Customer Order (10 pcs / 500 g @ 925 touch)
    final order = await orderRepo.createOrder(
      CreateOrderInput(
        businessId: businessId,
        customerId: customer.id,
        orderDate: today,
        expectedCompletionDate: dueDate,
        notes: 'DEMO order: 10 pcs Payal Classic 925',
        items: [
          OrderItemInput(
            productId: product.id,
            quantity: 10,
            targetPieceWeightMg: 50000,
            targetGrossWeightMg: 500000,
            touchScaled: 92500,
          ),
        ],
      ),
      actorProfileId: actorId,
    );
    await orderRepo.transitionStatus(
      businessId: businessId,
      orderId: order.id,
      targetStatus: OrderStatus.confirmed,
      actorProfileId: actorId,
    );

    // 5. Manufacturing Batch (550 g input -> 500 g finished + 45 g scrap + 5 g loss)
    await mfgRepo.createBatch(
      CreateBatchInput(
        businessId: businessId,
        orderId: order.id,
        productionDate: today,
        responsiblePerson: 'Karkhana Master (DEMO)',
        processLossMg: 5000,
        notes: 'DEMO batch: 550g = 500g finished + 45g scrap + 5g loss',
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
      actorProfileId: actorId,
    );

    // 6. Packing Record (10 pcs / 500 g, 2 boxes)
    await packRepo.recordPacking(
      RecordPackingInput(
        businessId: businessId,
        orderId: order.id,
        orderItemId: order.items.single.id,
        packedDate: today,
        packedQuantity: 10,
        packedWeightMg: 500000,
        packetCount: 2,
        status: PackingStatus.packed,
        notes: 'DEMO: 2 velvet boxes packed and sealed',
        packedBy: 'Packing Desk',
      ),
      actorProfileId: actorId,
    );

    // 7. Silver Rate + Rate Rule + Rate Lock
    await rateRepo.recordRate(
      RecordSilverRateInput(
        businessId: businessId,
        baseRatePaisePerKg: 15000000, // Rs. 1,50,000 / kg
        sourceName: 'DEMO bullion benchmark',
      ),
      actorProfileId: actorId,
    );
    await rateRepo.createRateRule(
      CreateRateRuleInput(
        businessId: businessId,
        scopeType: RateRuleScope.customer,
        scopeId: customer.id,
        markupBps: 200, // 2%
        effectiveFrom: today,
        notes: 'DEMO 2% markup rule for Jaipur Royal Jewellers',
      ),
      actorProfileId: actorId,
    );
    final lock = await rateRepo.createRateLock(
      CreateRateLockInput(
        businessId: businessId,
        customerId: customer.id,
        lockedRatePaisePerKg: 15000000,
        totalWeightMg: 1000000,
        rateSourceRef: 'DEMO-LOCK-01',
        notes: 'DEMO rate lock: Rs. 150/g for 1,000 g',
      ),
      actorProfileId: actorId,
    );

    // 8. Fine Silver Deposit (1,000 g @ 925 = 925 g fine; Rs. 1,38,750 - 2% = Rs. 1,35,975.00)
    await fineRepo.recordDeposit(
      RecordFineSilverDepositInput(
        businessId: businessId,
        customerId: customer.id,
        grossWeightMg: 1000000,
        touchScaled: 92500,
        rateLockId: lock.id,
        deductionBps: 200,
        assayNote: 'DEMO lab assay verified 925.00 touch',
        notes:
            'DEMO lot demonstrating FINE-03: Rs. 1,38,750 - 2% = Rs. 1,35,975.00',
      ),
      actorProfileId: actorId,
    );

    // 9. GST Invoice (462.5 g fine * Rs. 100/g = Rs. 46,250 + 3% GST = Rs. 47,637.50)
    final invoice = await billRepo.createInvoice(
      CreateInvoiceInput(
        businessId: businessId,
        customerId: customer.id,
        orderId: order.id,
        invoiceDate: today,
        dueDate: dueDate,
        isGstInvoice: true,
        gstMode: InvoiceGstMode.intraState,
        issueImmediately: true,
        notes: 'DEMO GST invoice (snapshot frozen at Rs. 100/g fine)',
        items: [
          InvoiceItemInput(
            orderItemId: order.items.single.id,
            productId: product.id,
            hsnCode: '7113',
            quantity: 10,
            grossWeightMg: 500000,
            touchScaled: 92500,
            baseRateE4PerG: 1000000,
            markupBps: 0,
            appliedRateE4PerG: 1000000,
            gstBps: 300,
          ),
        ],
      ),
      actorProfileId: actorId,
    );

    // 10. Partial Payment (Rs. 20,000 UPI allocated to invoice)
    await payRepo.recordPayment(
      RecordPaymentInput(
        businessId: businessId,
        customerId: customer.id,
        paymentDate: today,
        amountPaise: 2000000,
        method: PaymentMethod.upi,
        referenceNo: 'DEMO-UPI-2026',
        notes: 'DEMO partial payment against invoice',
        allocations: [
          PaymentAllocationInput(
            invoiceId: invoice.id,
            allocatedPaise: 2000000,
          ),
        ],
      ),
      actorProfileId: actorId,
    );

    // 11. Two Returns demonstrating both restock (+1 pc) & credit note (-Rs. 5,000)
    final retRestock = await retRepo.createReturn(
      CreateReturnInput(
        businessId: businessId,
        invoiceId: invoice.id,
        returnDate: today,
        reasonCategory: ReturnReason.excess,
        reasonNotes: 'DEMO excess piece returned and restocked',
        items: [
          CreateReturnItemInput(
            invoiceItemId: invoice.items.single.id,
            returnedQuantity: 1,
            returnedWeightMg: 50000,
          ),
        ],
      ),
      actorProfileId: actorId,
    );
    await retRepo.resolveReturnItem(
      ResolveReturnItemInput(
        businessId: businessId,
        returnId: retRestock.id,
        returnItemId: retRestock.items.single.id,
        acceptedQuantity: 1,
        acceptedWeightMg: 50000,
        rejectedQuantity: 0,
        rejectedWeightMg: 0,
        outcome: ReturnOutcome.restock,
        inspectionNotes: 'DEMO: Good condition, returned to finished stock',
      ),
      actorProfileId: actorId,
    );

    final retCredit = await retRepo.createReturn(
      CreateReturnInput(
        businessId: businessId,
        invoiceId: invoice.id,
        returnDate: today,
        reasonCategory: ReturnReason.defect,
        reasonNotes: 'DEMO clasp defect resolved with credit note',
        items: [
          CreateReturnItemInput(
            invoiceItemId: invoice.items.single.id,
            returnedQuantity: 1,
            returnedWeightMg: 50000,
          ),
        ],
      ),
      actorProfileId: actorId,
    );
    await retRepo.resolveReturnItem(
      ResolveReturnItemInput(
        businessId: businessId,
        returnId: retCredit.id,
        returnItemId: retCredit.items.single.id,
        acceptedQuantity: 1,
        acceptedWeightMg: 50000,
        rejectedQuantity: 0,
        rejectedWeightMg: 0,
        outcome: ReturnOutcome.creditNote,
        creditNoteAmountPaise: 500000,
        inspectionNotes: 'DEMO: Credit note issued for Rs. 5,000.00',
      ),
      actorProfileId: actorId,
    );

    // Refresh all live Riverpod providers.
    ref.invalidate(customersListProvider);
    ref.invalidate(productCategoriesProvider);
    ref.invalidate(productsListProvider);
    ref.invalidate(ordersListProvider);
    ref.invalidate(productionBatchesProvider);
    ref.invalidate(stockSummaryProvider);
    ref.invalidate(stockMovementsProvider);
    ref.invalidate(packingRecordsProvider);
    ref.invalidate(latestSilverRateProvider);
    ref.invalidate(silverRateHistoryProvider);
    ref.invalidate(rateRulesProvider);
    ref.invalidate(rateLocksProvider);
    ref.invalidate(fineSilverSummaryProvider);
    ref.invalidate(fineSilverDepositsProvider);
    ref.invalidate(invoicesListProvider);
    ref.invalidate(salesSummaryProvider);
    ref.invalidate(paymentsListProvider);
    ref.invalidate(customerDuesListProvider);
    ref.invalidate(returnsListProvider);
    ref.invalidate(activeReportDataProvider);
    ref.invalidate(syncHealthProvider);
    ref.invalidate(auditLogCountProvider);

    return 'Loaded DEMO entries across all 14 modules! (Dues: Rs. 27,637.50 | Raw: 450 g | Fine Silver: 925 g)';
  }

  /// Seeds the isolated Master Test Case & Reconciliation Scenario
  /// (`Test Silver Works` + `Other Silver House` for `SEC-01`/`BILL-08`)
  /// without ever touching or mixing into existing user businesses.
  ///
  /// Idempotent: if `Test Silver Works` already exists, switches to it cleanly.
  static Future<String> seedFullTestCase(WidgetRef ref) async {
    final bizRepo = ref.read(businessRepositoryProvider);
    final existingList = await bizRepo.listBusinesses();
    for (final b in existingList) {
      if (b.name == 'Test Silver Works') {
        await ref.read(activeBusinessIdProvider.notifier).switchTo(b.id);
        _invalidateAllDataProviders(ref);
        return 'Switched to existing "Test Silver Works" (no duplicate data added).';
      }
    }

    final custRepo = ref.read(customerRepositoryProvider);
    final prodRepo = ref.read(productRepositoryProvider);
    final invRepo = ref.read(inventoryRepositoryProvider);
    final orderRepo = ref.read(orderRepositoryProvider);
    final mfgRepo = ref.read(manufacturingRepositoryProvider);
    final packRepo = ref.read(packingRepositoryProvider);
    final rateRepo = ref.read(silverRateRepositoryProvider);
    final fineRepo = ref.read(fineSilverRepositoryProvider);
    final billRepo = ref.read(invoiceRepositoryProvider);
    final payRepo = ref.read(paymentRepositoryProvider);
    final retRepo = ref.read(returnsRepositoryProvider);

    final nowUtc = DateTime.now().toUtc();
    final todayIso = nowUtc.toIso8601String().substring(0, 10);
    final fiveDaysAgoIso = nowUtc
        .subtract(const Duration(days: 5))
        .toIso8601String()
        .substring(0, 10);

    // 1. Business A (`Test Silver Works`) + Business B (`Other Silver House`)
    final bizA = await ref
        .read(businessesProvider.notifier)
        .createBusiness(
          const CreateBusinessInput(
            businessName: 'Test Silver Works',
            ownerName: 'Test Owner',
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
    final owner = await bizRepo.getLocalOwnerProfile();
    final actorId = owner?.id;
    final settingsA = (await bizRepo.getSettings(bizA.id))!;
    await bizRepo.updateSettings(
      settingsA.copyWith(
        gstMode: GstMode.intraState,
        defaultDeductionBps: 200,
        staleRateThresholdMinutes: 60,
        allowNegativeStockOverride: false,
      ),
      actorProfileId: actorId,
    );

    final bizB = await ref
        .read(businessesProvider.notifier)
        .createBusiness(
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
      actorProfileId: actorId,
    );
    final otherProd = await prodRepo.createProduct(
      ProductInput(
        businessId: bizB.id,
        sku: 'OTH-1',
        name: 'Other Bar',
        defaultTouchScaled: 100000,
      ),
      actorProfileId: actorId,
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
      actorProfileId: actorId,
    );
    await billRepo.createInvoice(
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
      actorProfileId: actorId,
    );

    // Restore device series code to D1 and switch active business to A.
    await bizRepo.setDeviceSeriesCode('D1');
    await bizRepo.setActiveBusinessId(bizA.id);

    // 2. Customers & Products
    final custA = await custRepo.createCustomer(
      CustomerInput(
        businessId: bizA.id,
        businessName: 'Jodhpur Heritage Jewellers',
        phone: '9825011111',
        city: 'Rajkot',
        state: 'Gujarat',
        openingBalancePaise: 500000,
        paymentTermsDays: 0,
      ),
      actorProfileId: actorId,
    );
    final custB = await custRepo.createCustomer(
      CustomerInput(
        businessId: bizA.id,
        businessName: 'Meera Bullion',
        phone: '9825022222',
        city: 'Mumbai',
        state: 'Maharashtra',
        openingBalancePaise: 500000,
        paymentTermsDays: 15,
      ),
      actorProfileId: actorId,
    );

    final catRings = await prodRepo.createCategory(
      ProductCategoryInput(businessId: bizA.id, name: 'Rings'),
      actorProfileId: actorId,
    );
    final catCoins = await prodRepo.createCategory(
      ProductCategoryInput(businessId: bizA.id, name: 'Coins'),
      actorProfileId: actorId,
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
        defaultMakingChargePaise: 500,
      ),
      actorProfileId: actorId,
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
      actorProfileId: actorId,
    );

    // 3. Opening Stock
    await invRepo.postMovement(
      PostStockMovementInput(
        businessId: bizA.id,
        movementDate: todayIso,
        stockBucket: StockBucket.rawSilver,
        movementType: StockMovementType.opening,
        direction: MovementDirection.stockIn,
        weightMg: 2000000,
        touchScaled: 99900,
      ),
      actorProfileId: actorId,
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
      actorProfileId: actorId,
    );

    // 4. Order, Manufacturing (Batches 1 & 2) & Packing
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
      actorProfileId: actorId,
    );
    final ord1 = await orderRepo.updateDraftOrder(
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
      actorProfileId: actorId,
    );
    await orderRepo.transitionStatus(
      businessId: bizA.id,
      orderId: ord1.id,
      targetStatus: OrderStatus.confirmed,
      actorProfileId: actorId,
    );

    await mfgRepo.createBatch(
      CreateBatchInput(
        businessId: bizA.id,
        orderId: ord1.id,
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
            orderItemId: ord1.items.single.id,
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
      actorProfileId: actorId,
    );
    await mfgRepo.createBatch(
      CreateBatchInput(
        businessId: bizA.id,
        orderId: ord1.id,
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
            orderItemId: ord1.items.single.id,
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
      actorProfileId: actorId,
    );
    await packRepo.recordPacking(
      RecordPackingInput(
        businessId: bizA.id,
        orderId: ord1.id,
        orderItemId: ord1.items.single.id,
        packedDate: todayIso,
        packedQuantity: 100,
        packedWeightMg: 1000000,
        packetCount: 4,
        status: PackingStatus.packed,
      ),
      actorProfileId: actorId,
    );

    // 5. Silver Rates & Rate Lock
    await rateRepo.recordRate(
      RecordSilverRateInput(
        businessId: bizA.id,
        baseRatePaisePerKg: 10000000,
        markupBpsOverride: 300,
        overrideReason: 'RATE-03 history entry',
        fetchedAtIso: nowUtc
            .subtract(const Duration(minutes: 90))
            .toIso8601String(),
      ),
      actorProfileId: actorId,
    );
    await rateRepo.recordRate(
      RecordSilverRateInput(
        businessId: bizA.id,
        baseRatePaisePerKg: 20000000,
        markupBpsOverride: 200,
        overrideReason: 'RATE-02 history entry',
      ),
      actorProfileId: actorId,
    );
    await rateRepo.recordRate(
      RecordSilverRateInput(
        businessId: bizA.id,
        baseRatePaisePerKg: 15300005,
        markupBpsOverride: 0,
        overrideReason: 'half_up rounding check',
      ),
      actorProfileId: actorId,
    );
    await rateRepo.recordRate(
      RecordSilverRateInput(businessId: bizA.id, baseRatePaisePerKg: 15000000),
      actorProfileId: actorId,
    );
    final lock1 = await rateRepo.createRateLock(
      CreateRateLockInput(
        businessId: bizA.id,
        customerId: custA.id,
        lockedRatePaisePerKg: 15000000,
        totalWeightMg: 1000000,
      ),
      actorProfileId: actorId,
    );

    // 6. Fine Silver Lots & Partial Allocation
    final lot1 = await fineRepo.recordDeposit(
      RecordFineSilverDepositInput(
        businessId: bizA.id,
        customerId: custA.id,
        grossWeightMg: 1000000,
        touchScaled: 92500,
        rateLockId: lock1.id,
        deductionBps: 200,
      ),
      actorProfileId: actorId,
    );
    await fineRepo.allocateToOrder(
      AllocateFineSilverInput(
        businessId: bizA.id,
        depositId: lot1.id,
        orderId: ord1.id,
        consumedFineWeightMg: 300000,
      ),
      actorProfileId: actorId,
    );
    await fineRepo.recordDeposit(
      RecordFineSilverDepositInput(
        businessId: bizA.id,
        customerId: custA.id,
        grossWeightMg: 500000,
        touchScaled: 99900,
        agreedRateE4PerG: 1500000,
        deductionBps: 0,
      ),
      actorProfileId: actorId,
    );

    // 7. Invoices (Inv 1 backdated 5 days so Customer A shows Overdue!)
    final inv1 = await billRepo.createInvoice(
      CreateInvoiceInput(
        businessId: bizA.id,
        customerId: custA.id,
        orderId: ord1.id,
        invoiceDate: fiveDaysAgoIso,
        dueDate: fiveDaysAgoIso,
        isGstInvoice: true,
        gstMode: InvoiceGstMode.intraState,
        issueImmediately: true,
        items: [
          InvoiceItemInput(
            orderItemId: ord1.items.single.id,
            productId: prodRing.id,
            hsnCode: '7113',
            quantity: 100,
            grossWeightMg: 1000000,
            touchScaled: 92500,
            baseRateE4PerG: 1500000,
            markupBps: 200,
            appliedRateE4PerG: 1530000,
            makingChargePaise: 500000,
            gstBps: 300,
          ),
        ],
      ),
      actorProfileId: actorId,
    );
    // Record later rate spike (INV-D1-0001 snapshot stays frozen at Rs. 153/g!)
    await rateRepo.recordRate(
      RecordSilverRateInput(businessId: bizA.id, baseRatePaisePerKg: 20000000),
      actorProfileId: actorId,
    );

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
      actorProfileId: actorId,
    );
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
      actorProfileId: actorId,
    );
    await billRepo.cancelIssuedInvoice(
      businessId: bizA.id,
      invoiceId: inv3.id,
      reason: 'Test cancellation BILL-07',
      actorProfileId: actorId,
    );

    // 8. Payments, Allocations, Reversal & Explicit Metal Settlement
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
      actorProfileId: actorId,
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
      actorProfileId: actorId,
    );
    await payRepo.recordPayment(
      RecordPaymentInput(
        businessId: bizA.id,
        customerId: custB.id,
        paymentDate: todayIso,
        amountPaise: 250000,
        method: PaymentMethod.upi,
      ),
      actorProfileId: actorId,
    );
    final tempPay = await payRepo.recordPayment(
      RecordPaymentInput(
        businessId: bizA.id,
        customerId: custB.id,
        paymentDate: todayIso,
        amountPaise: 100000,
        method: PaymentMethod.cash,
      ),
      actorProfileId: actorId,
    );
    await payRepo.reversePayment(
      businessId: bizA.id,
      paymentId: tempPay.id,
      reason: 'Wrong entry',
      actorProfileId: actorId,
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
      actorProfileId: actorId,
    );
    await fineRepo.settleToCashAccount(
      businessId: bizA.id,
      depositId: lot1.id,
      consumedFineWeightMg: 100000,
      settlementAmountPaise: 1470000,
      notes: 'Explicit settlement 100g @ Rs.147/g',
      actorProfileId: actorId,
    );

    // 9. Returns & Credit Notes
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
      actorProfileId: actorId,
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
      actorProfileId: actorId,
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
      actorProfileId: actorId,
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
      actorProfileId: actorId,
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
      actorProfileId: actorId,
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
        creditNoteAmountPaise: 1000000,
      ),
      actorProfileId: actorId,
    );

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
      actorProfileId: actorId,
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
        creditNoteAmountPaise: 100000,
      ),
      actorProfileId: actorId,
    );

    // Ensure active business is Test Silver Works and refresh all providers.
    await ref.read(activeBusinessIdProvider.notifier).switchTo(bizA.id);
    _invalidateAllDataProviders(ref);

    return 'Loaded "Test Silver Works" full test case! (Net Dues: Rs. 47,720.75 | Sales: Rs. 1,60,920.75 | Fine: 1,024.500 g)';
  }

  static void _invalidateAllDataProviders(WidgetRef ref) {
    ref.invalidate(activeBusinessSettingsProvider);
    ref.invalidate(deviceSeriesCodeProvider);
    ref.invalidate(customersListProvider);
    ref.invalidate(productCategoriesProvider);
    ref.invalidate(productsListProvider);
    ref.invalidate(ordersListProvider);
    ref.invalidate(productionBatchesProvider);
    ref.invalidate(stockSummaryProvider);
    ref.invalidate(stockMovementsProvider);
    ref.invalidate(packingRecordsProvider);
    ref.invalidate(latestSilverRateProvider);
    ref.invalidate(silverRateHistoryProvider);
    ref.invalidate(rateRulesProvider);
    ref.invalidate(rateLocksProvider);
    ref.invalidate(fineSilverSummaryProvider);
    ref.invalidate(fineSilverDepositsProvider);
    ref.invalidate(invoicesListProvider);
    ref.invalidate(salesSummaryProvider);
    ref.invalidate(paymentsListProvider);
    ref.invalidate(customerDuesListProvider);
    ref.invalidate(returnsListProvider);
    ref.invalidate(activeReportDataProvider);
    ref.invalidate(syncHealthProvider);
    ref.invalidate(auditLogCountProvider);
  }
}
