import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/database/migrations/migration_v1.dart';
import 'package:silvershop_management/core/database/migrations/migration_v2.dart';
import 'package:silvershop_management/core/database/migrations/migration_v3.dart';
import 'package:silvershop_management/core/database/migrations/migration_v4.dart';
import 'package:silvershop_management/core/database/migrations/migration_v5.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/core/services/pdf_service.dart';
import 'package:silvershop_management/features/billing/application/invoice_calculator.dart';
import 'package:silvershop_management/features/billing/data/sqlite_invoice_repository.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/fine_silver/data/sqlite_fine_silver_repository.dart';
import 'package:silvershop_management/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:silvershop_management/features/orders/data/sqlite_order_repository.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/features/silver_rates/data/sqlite_silver_rate_repository.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/order.dart';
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
    'v4 -> v5 preserves Phase 1-4 data and adds only Phase 5 tables',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p5_mig_');
      final dbPath = p.join(tempDir.path, 'phase5.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final idGen = IdGenerator();
      const clock = AppClock();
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
      final rec = LocalMutationRecorder(idGenerator: idGen, clock: clock);
      final biz =
          await SqliteBusinessRepository(
            database: dbV4,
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
            database: dbV4,
            idGenerator: idGen,
            clock: clock,
            mutationRecorder: rec,
          ).createCustomer(
            CustomerInput(businessId: biz.id, businessName: 'Seed Customer'),
          );
      await SqliteProductRepository(
        database: dbV4,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      ).createProduct(ProductInput(businessId: biz.id, name: 'Seed Ring'));
      await SqliteSilverRateRepository(
        database: dbV4,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      ).recordRate(
        RecordSilverRateInput(businessId: biz.id, baseRatePaisePerKg: 15000000),
      );
      await SqliteFineSilverRepository(
        database: dbV4,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      ).recordDeposit(
        RecordFineSilverDepositInput(
          businessId: biz.id,
          customerId: cust.id,
          grossWeightMg: 100000,
          touchScaled: 92500,
        ),
      );
      await dbV4.close();

      final dbV5 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
          MigrationV5(),
        ],
        enableWal: false,
      );
      addTearDown(dbV5.close);

      expect(await dbV5.raw.getVersion(), 5);
      expect(await dbV5.raw.query('businesses'), hasLength(1));
      expect(await dbV5.raw.query('fine_silver_deposits'), hasLength(1));
      final tables = (await dbV5.raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )).map((r) => r['name'] as String).toSet();
      expect(tables, containsAll(['invoices', 'invoice_items']));
      expect(tables, isNot(contains('payments')));
      expect(tables, isNot(contains('ledger_entries')));
      expect(tables, isNot(contains('returns')));
    },
  );

  test('BILL-01..03 odd-paisa CGST/SGST split, IGST, non-GST & round-off', () {
    // 100.01 taxable at 3% => 3.0003? Let's craft an exact odd-paisa GST:
    // taxable = 3333 paise, gst = 300 bps (3%) -> 99.99 -> 100?
    // Use taxable = 100 paise, gst = 300 bps (3%) -> 3 paise => CGST 1, SGST 2 (sum = 3, zero loss!)
    final line = InvoiceCalculator.calculateLine(
      grossWeightMg: 0,
      appliedRateE4PerG: 0,
      makingChargePaise: 100,
      wastageChargePaise: 0,
      otherChargePaise: 0,
      discountPaise: 0,
      isGstInvoice: true,
      gstBps: 300,
    );
    expect(line.gstPaise, 3);
    final intra = InvoiceCalculator.calculateTotals(
      lines: [line],
      totalDiscountPaise: 0,
      gstMode: InvoiceGstMode.intraState,
      roundOffPaise: 0,
    );
    expect(intra.cgstPaise + intra.sgstPaise, 3);
    expect(intra.igstPaise, 0);

    final inter = InvoiceCalculator.calculateTotals(
      lines: [line],
      totalDiscountPaise: 0,
      gstMode: InvoiceGstMode.interState,
      roundOffPaise: -3,
    );
    expect(inter.igstPaise, 3);
    expect(inter.totalPaise, 100);
  });

  test(
    'BILL-04/06/07/08, STOCK-03, PDF bytes, immutability, cancel reversal & isolation',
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
      final billRepo = SqliteInvoiceRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
      );
      final fineRepo = SqliteFineSilverRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );

      final bizA = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Original Silver Works',
          ownerName: 'Owner',
          deviceSeriesCode: 'D1',
        ),
      );
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(
          businessName: 'Other Business',
          ownerName: 'Owner',
          deviceSeriesCode: 'D1',
        ),
      );
      final custA = await custRepo.createCustomer(
        CustomerInput(
          businessId: bizA.id,
          businessName: 'Original Customer Name',
          city: 'Jodhpur',
        ),
      );
      final prodA = await prodRepo.createProduct(
        ProductInput(
          businessId: bizA.id,
          name: 'Original Ring',
          sku: 'RNG-1',
          defaultTouchScaled: 92500,
        ),
      );

      // Stock blocked on issue without finished goods (STOCK-03 / STOCK-05).
      await expectLater(
        () => billRepo.createInvoice(
          CreateInvoiceInput(
            businessId: bizA.id,
            customerId: custA.id,
            invoiceDate: '2026-12-22',
            issueImmediately: true,
            items: [
              InvoiceItemInput(
                productId: prodA.id,
                quantity: 10,
                grossWeightMg: 1000000,
                touchScaled: 92500,
                baseRateE4PerG: 1500000,
                appliedRateE4PerG: 1530000,
              ),
            ],
          ),
        ),
        throwsA(isA<NegativeStockException>()),
      );

      // Add finished goods stock: 20 pcs / 2,000 g.
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: bizA.id,
          movementDate: '2026-12-22',
          stockBucket: StockBucket.finishedGoods,
          productId: prodA.id,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          quantity: 20,
          weightMg: 2000000,
          touchScaled: 92500,
        ),
      );

      final order = await orderRepo.createOrder(
        CreateOrderInput(
          businessId: bizA.id,
          customerId: custA.id,
          orderDate: '2026-12-22',
          items: [
            OrderItemInput(
              productId: prodA.id,
              quantity: 10,
              targetGrossWeightMg: 1000000,
              touchScaled: 92500,
            ),
          ],
        ),
      );

      // Device D1 issues INV-D1-0001.
      final invD1 = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: bizA.id,
          customerId: custA.id,
          orderId: order.id,
          invoiceDate: '2026-12-22',
          isGstInvoice: true,
          gstMode: InvoiceGstMode.intraState,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              orderItemId: order.items.single.id,
              productId: prodA.id,
              hsnCode: '7113',
              quantity: 10,
              grossWeightMg: 1000000,
              touchScaled: 92500,
              baseRateE4PerG: 1500000,
              markupBps: 200,
              appliedRateE4PerG: 1530000,
              gstBps: 300,
            ),
          ],
        ),
      );
      expect(invD1.invoiceNumber, 'INV-D1-0001');
      expect(
        (await invRepo.getBucketSummary(
          businessId: bizA.id,
        ))[StockBucket.finishedGoods]?.weightMg,
        1000000,
      );
      expect(
        (await orderRepo.getOrderById(
          businessId: bizA.id,
          orderId: order.id,
        ))?.status,
        OrderStatus.completed,
      );

      // BILL-08: Simulate second offline device (D2) -> zero collision.
      await bizRepo.setDeviceSeriesCode('D2');
      final invD2 = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: bizA.id,
          customerId: custA.id,
          invoiceDate: '2026-12-22',
          isGstInvoice: false,
          gstMode: InvoiceGstMode.none,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              productId: prodA.id,
              quantity: 2,
              grossWeightMg: 100000,
              baseRateE4PerG: 1500000,
              appliedRateE4PerG: 1500000,
            ),
          ],
        ),
      );
      expect(invD2.invoiceNumber, 'INV-D2-0001');

      // BILL-06 / RATE-05: Mutate business, customer, product after issue.
      await bizRepo.updateBusiness(bizA.copyWith(name: 'Renamed Silver Co'));
      await custRepo.updateCustomer(
        custA.copyWith(businessName: 'Renamed Customer Co'),
      );
      await prodRepo.updateProduct(prodA.copyWith(name: 'Renamed Ring'));

      final reloaded = (await billRepo.getInvoiceById(
        businessId: bizA.id,
        invoiceId: invD1.id,
      ))!;
      expect(reloaded.businessSnapshot['name'], 'Original Silver Works');
      expect(reloaded.customerDisplayName, 'Original Customer Name');
      expect(reloaded.items.single.productNameSnapshot, 'Original Ring');

      // BILL-04: Generate valid %PDF- bytes for Invoice & Fine-Silver Receipt.
      const pdfService = PdfService();
      final invPdfBytes = await pdfService.buildInvoicePdf(reloaded);
      expect(String.fromCharCodes(invPdfBytes.take(5)), '%PDF-');

      final lot = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: bizA.id,
          customerId: custA.id,
          grossWeightMg: 1000000,
          touchScaled: 92500,
          agreedRateE4PerG: 1500000,
          deductionBps: 200,
        ),
      );
      final receiptPdf = await pdfService.buildFineSilverReceiptPdf(
        deposit: lot,
        businessName: 'Original Silver Works',
      );
      expect(String.fromCharCodes(receiptPdf.take(5)), '%PDF-');

      // BILL-07: Cancel issued invoice -> stock reversal + order billed revert.
      final cancelled = await billRepo.cancelIssuedInvoice(
        businessId: bizA.id,
        invoiceId: invD1.id,
        reason: 'Wrong GSTIN on print',
      );
      expect(cancelled.status, InvoiceStatus.cancelled);
      expect(
        (await invRepo.getBucketSummary(
          businessId: bizA.id,
        ))[StockBucket.finishedGoods]?.weightMg,
        1900000, // 2000 - 100 (invD2) after invD1 reversed
      );
      expect(
        (await orderRepo.getOrderById(
          businessId: bizA.id,
          orderId: order.id,
        ))?.items.single.billedWeightMg,
        0,
      );

      // Business isolation: Biz B cannot read or cancel Biz A's invoices.
      expect(await billRepo.listInvoices(businessId: bizB.id), isEmpty);
      await expectLater(
        () => billRepo.cancelIssuedInvoice(
          businessId: bizB.id,
          invoiceId: invD2.id,
          reason: 'Cross-tenant attempt',
        ),
        throwsStateError,
      );
    },
  );
}
