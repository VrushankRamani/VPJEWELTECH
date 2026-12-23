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
import 'package:silvershop_management/core/database/migrations/migration_v6.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/core/services/pdf_service.dart';
import 'package:silvershop_management/features/billing/data/sqlite_invoice_repository.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/fine_silver/data/sqlite_fine_silver_repository.dart';
import 'package:silvershop_management/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:silvershop_management/features/ledger/data/sqlite_ledger_repository.dart';
import 'package:silvershop_management/features/payments/data/sqlite_payment_repository.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/features/returns/data/sqlite_returns_repository.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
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
    'v5 -> v6 backfills opening balances & issued/cancelled invoices with zero double-counting',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('silver_p6_mig_');
      final dbPath = p.join(tempDir.path, 'phase6.db');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final idGen = IdGenerator();
      const clock = AppClock();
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
      await dbV5.raw.insert('businesses', {
        'id': 'biz-1',
        'name': 'Seed Biz',
        'is_active': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await dbV5.raw.insert('customers', {
        'id': 'cust-1',
        'business_id': 'biz-1',
        'business_name': 'Seed Buyer',
        'opening_balance_paise': 500000, // Rs. 5,000
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await dbV5.raw.insert('invoices', {
        'id': 'inv-issued',
        'business_id': 'biz-1',
        'customer_id': 'cust-1',
        'invoice_number': 'INV-D1-0001',
        'invoice_date': '2026-12-05',
        'status': 'issued',
        'business_snapshot_json': '{}',
        'customer_snapshot_json': '{}',
        'rate_snapshot_json': '{}',
        'total_paise': 1000000, // Rs. 10,000
        'idempotency_key': 'k-inv-1',
        'created_at': '2026-12-05T00:00:00Z',
        'updated_at': '2026-12-05T00:00:00Z',
      });
      await dbV5.raw.insert('invoices', {
        'id': 'inv-cancel',
        'business_id': 'biz-1',
        'customer_id': 'cust-1',
        'invoice_number': 'INV-D1-0002',
        'invoice_date': '2026-12-06',
        'status': 'cancelled',
        'business_snapshot_json': '{}',
        'customer_snapshot_json': '{}',
        'rate_snapshot_json': '{}',
        'total_paise': 300000,
        'cancelled_at': '2026-12-07T00:00:00Z',
        'cancellation_reason': 'Typo',
        'idempotency_key': 'k-inv-2',
        'created_at': '2026-12-06T00:00:00Z',
        'updated_at': '2026-12-07T00:00:00Z',
      });
      await dbV5.close();

      final dbV6 = await AppDatabase.openAtPath(
        dbPath,
        migrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
          MigrationV5(),
          MigrationV6(),
        ],
        enableWal: false,
      );
      addTearDown(dbV6.close);

      expect(await dbV6.raw.getVersion(), 6);
      final ledgerRepo = SqliteLedgerRepository(
        database: dbV6,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: LocalMutationRecorder(
          idGenerator: idGen,
          clock: clock,
        ),
      );
      // Expected: 5,000 (OB) + 10,000 (issued) + 3,000 (cancel inv debit) - 3,000 (reversal) = 15,000
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: 'biz-1',
          customerId: 'cust-1',
        ),
        1500000,
      );
    },
  );

  test(
    'LED-01..08, payment reversal, RET-01..07, STOCK-04, Statement PDF & isolation',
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
      final ledgerRepo = SqliteLedgerRepository(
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
        ledgerRepository: ledgerRepo,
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
      final billRepo = SqliteInvoiceRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
        ledgerRepository: ledgerRepo,
      );
      final payRepo = SqlitePaymentRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        ledgerRepository: ledgerRepo,
      );
      final retRepo = SqliteReturnsRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
        inventoryRepository: invRepo,
        ledgerRepository: ledgerRepo,
      );
      final fineRepo = SqliteFineSilverRepository(
        database: appDb,
        idGenerator: idGen,
        clock: clock,
        mutationRecorder: rec,
      );

      final bizA = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Biz A', ownerName: 'Owner'),
      );
      final bizB = await bizRepo.createBusiness(
        const CreateBusinessInput(businessName: 'Biz B', ownerName: 'Owner'),
      );

      // LED-01: Opening balance Rs. 5,000 + Invoice Rs. 10,000 = Rs. 15,000 due
      final custA = await custRepo.createCustomer(
        CustomerInput(
          businessId: bizA.id,
          businessName: 'Jodhpur Jewellers',
          openingBalancePaise: 500000,
          paymentTermsDays: 1,
        ),
      );
      final prodA = await prodRepo.createProduct(
        ProductInput(businessId: bizA.id, name: 'Silver Ring'),
      );
      await invRepo.postMovement(
        PostStockMovementInput(
          businessId: bizA.id,
          movementDate: '2026-12-01',
          stockBucket: StockBucket.finishedGoods,
          productId: prodA.id,
          movementType: StockMovementType.opening,
          direction: MovementDirection.stockIn,
          quantity: 200,
          weightMg: 2000000,
        ),
      );

      final inv = await billRepo.createInvoice(
        CreateInvoiceInput(
          businessId: bizA.id,
          customerId: custA.id,
          invoiceDate: '2026-12-01',
          dueDate: '2026-12-02', // Overdue!
          isGstInvoice: false,
          gstMode: InvoiceGstMode.none,
          issueImmediately: true,
          items: [
            InvoiceItemInput(
              productId: prodA.id,
              quantity: 100,
              grossWeightMg: 1000000,
              baseRateE4PerG: 0,
              appliedRateE4PerG: 0,
              makingChargePaise: 1000000, // Rs. 10,000 exact total
            ),
          ],
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        1500000,
      );

      // LED-06: Overdue filter detects past due date
      final overdueList = await ledgerRepo.getCustomerDuesList(
        businessId: bizA.id,
        statusFilter: DueStatus.overdue,
        asOfDate: '2026-12-22',
      );
      expect(overdueList, hasLength(1));
      expect(overdueList.single.daysOverdue, 20);

      // LED-02: Partial payment Rs. 8,000 allocated to invoice -> Rs. 7,000 due (zero double-subtraction!)
      final pay1 = await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: bizA.id,
          customerId: custA.id,
          paymentDate: '2026-12-10',
          amountPaise: 800000,
          method: PaymentMethod.upi,
          allocations: [
            PaymentAllocationInput(invoiceId: inv.id, allocatedPaise: 800000),
          ],
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        700000,
      );
      expect(
        (await payRepo.getInvoicePaymentSummary(
          businessId: bizA.id,
          invoiceId: inv.id,
        )).balanceDuePaise,
        200000, // 10,000 - 8,000
      );

      // LED-03 & LED-04: Overpayment Rs. 9,000 -> Rs. 2,000 advance (-200000)
      final pay2 = await payRepo.recordPayment(
        RecordPaymentInput(
          businessId: bizA.id,
          customerId: custA.id,
          paymentDate: '2026-12-12',
          amountPaise: 900000,
          method: PaymentMethod.bankTransfer,
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        -200000,
      );

      // Reverse pay2 -> restores Rs. 7,000 due without deleting original row!
      await payRepo.reversePayment(
        businessId: bizA.id,
        paymentId: pay2.id,
        reason: 'Cheque/transfer bounced',
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        700000,
      );

      // LED-08: Fine silver deposit does NOT touch cash ledger!
      final lot = await fineRepo.recordDeposit(
        RecordFineSilverDepositInput(
          businessId: bizA.id,
          customerId: custA.id,
          grossWeightMg: 100000,
          touchScaled: 92500,
          agreedRateE4PerG: 1500000,
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        700000,
      );

      // Explicit metal_settlement DOES update both sides atomically!
      await fineRepo.settleToCashAccount(
        businessId: bizA.id,
        depositId: lot.id,
        consumedFineWeightMg: 50000,
        settlementAmountPaise: 200000, // Rs. 2,000 -> Rs. 5,000 due
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        500000,
      );

      // RET-01, RET-02, RET-07: Over-return rejected; valid return stays pending without restocking!
      await expectLater(
        () => retRepo.createReturn(
          CreateReturnInput(
            businessId: bizA.id,
            invoiceId: inv.id,
            returnDate: '2026-12-15',
            reasonCategory: ReturnReason.defect,
            items: [
              CreateReturnItemInput(
                invoiceItemId: inv.items.single.id,
                returnedQuantity: 150,
                returnedWeightMg: 1500000,
              ),
            ],
          ),
        ),
        throwsArgumentError,
      );

      final ret = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv.id,
          returnDate: '2026-12-15',
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv.items.single.id,
              returnedQuantity: 10,
              returnedWeightMg: 100000,
            ),
          ],
        ),
      );
      // Still 100 pcs finished stock (200 - 100 billed) before inspection acceptance!
      expect(
        (await invRepo.getBucketSummary(
          businessId: bizA.id,
        ))[StockBucket.finishedGoods]?.quantity,
        100,
      );

      // RET-03 & STOCK-04: Inspect & restock 10 pcs -> stock becomes 110 pcs!
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: bizA.id,
          returnId: ret.id,
          returnItemId: ret.items.single.id,
          acceptedQuantity: 10,
          acceptedWeightMg: 100000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.restock,
        ),
      );
      expect(
        (await invRepo.getBucketSummary(
          businessId: bizA.id,
        ))[StockBucket.finishedGoods]?.quantity,
        110,
      );

      // RET-04: Repair outcome does NOT increase saleable stock!
      final retRepair = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv.id,
          returnDate: '2026-12-16',
          reasonCategory: ReturnReason.defect,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv.items.single.id,
              returnedQuantity: 5,
              returnedWeightMg: 50000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: bizA.id,
          returnId: retRepair.id,
          returnItemId: retRepair.items.single.id,
          acceptedQuantity: 5,
          acceptedWeightMg: 50000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.repair,
        ),
      );
      expect(
        (await invRepo.getBucketSummary(
          businessId: bizA.id,
        ))[StockBucket.finishedGoods]?.quantity,
        110,
      );

      // RET-05 & LED-05: Credit note Rs. 1,000 reduces outstanding -> Rs. 4,000!
      final retCn = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv.id,
          returnDate: '2026-12-17',
          reasonCategory: ReturnReason.other,
          items: [
            CreateReturnItemInput(
              invoiceItemId: inv.items.single.id,
              returnedQuantity: 5,
              returnedWeightMg: 50000,
            ),
          ],
        ),
      );
      await retRepo.resolveReturnItem(
        ResolveReturnItemInput(
          businessId: bizA.id,
          returnId: retCn.id,
          returnItemId: retCn.items.single.id,
          acceptedQuantity: 5,
          acceptedWeightMg: 50000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.creditNote,
          creditNoteAmountPaise: 100000,
        ),
      );
      expect(
        await ledgerRepo.getCustomerOutstandingPaise(
          businessId: bizA.id,
          customerId: custA.id,
        ),
        400000,
      );

      // RET-06: Replacement creates linked draft order!
      final retRep = await retRepo.createReturn(
        CreateReturnInput(
          businessId: bizA.id,
          invoiceId: inv.id,
          returnDate: '2026-12-18',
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
          businessId: bizA.id,
          returnId: retRep.id,
          returnItemId: retRep.items.single.id,
          acceptedQuantity: 2,
          acceptedWeightMg: 20000,
          rejectedQuantity: 0,
          rejectedWeightMg: 0,
          outcome: ReturnOutcome.replace,
        ),
      );
      final updatedRetRep = (await retRepo.listReturns(
        businessId: bizA.id,
      )).firstWhere((r) => r.id == retRep.id);
      expect(updatedRetRep.replacementOrderId, isNotNull);

      // LED-07 & Statement PDF: valid %PDF- bytes matching running balance
      final ledger = await ledgerRepo.getCustomerLedger(
        businessId: bizA.id,
        customerId: custA.id,
      );
      expect(ledger.last.runningBalancePaise, 400000);
      final stmtPdf = await const PdfService().buildCustomerStatementPdf(
        businessName: 'Biz A',
        customerName: 'Jodhpur Jewellers',
        entries: ledger,
        closingBalancePaise: 400000,
      );
      expect(String.fromCharCodes(stmtPdf.take(5)), '%PDF-');

      // Business isolation: Biz B sees none of Biz A's Phase 6 records
      expect(await payRepo.listPayments(businessId: bizB.id), isEmpty);
      expect(await retRepo.listReturns(businessId: bizB.id), isEmpty);
      expect(
        await ledgerRepo.getCustomerDuesList(businessId: bizB.id),
        isEmpty,
      );
      await expectLater(
        () => payRepo.reversePayment(
          businessId: bizB.id,
          paymentId: pay1.id,
          reason: 'Cross-tenant',
        ),
        throwsStateError,
      );
    },
  );
}
