import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v1.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v2.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v3.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v4.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v5.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v6.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/core/services/backup_service.dart';
import 'package:vp_silver_wholesale/features/billing/data/sqlite_billing_repository.dart';
import 'package:vp_silver_wholesale/features/billing/domain/billing_models.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/customers/data/sqlite_customer_repository.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/fine_silver/data/sqlite_fine_silver_repository.dart';
import 'package:vp_silver_wholesale/features/fine_silver/domain/fine_silver_calculator.dart';
import 'package:vp_silver_wholesale/features/fine_silver/domain/fine_silver_models.dart';
import 'package:vp_silver_wholesale/features/manufacturing/data/sqlite_manufacturing_repository.dart';
import 'package:vp_silver_wholesale/features/manufacturing/domain/manufacturing_models.dart';
import 'package:vp_silver_wholesale/features/orders/data/sqlite_order_repository.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_models.dart';
import 'package:vp_silver_wholesale/features/payments/data/sqlite_payment_repository.dart';
import 'package:vp_silver_wholesale/features/payments/domain/payment_models.dart';
import 'package:vp_silver_wholesale/features/products/data/sqlite_product_repository.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/reports/data/sqlite_reports_service.dart';
import 'package:vp_silver_wholesale/features/returns/data/sqlite_return_repository.dart';
import 'package:vp_silver_wholesale/features/returns/domain/return_models.dart';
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
  late SqliteBillingRepository billingRepo;
  late SqlitePaymentRepository paymentRepo;
  late SqliteReturnRepository returnRepo;
  late SqliteFineSilverRepository fineSilverRepo;
  late SqliteReportsService reportsService;

  late ActiveBusinessSummary bizA;
  late ActiveBusinessSummary bizB;
  late Customer custA;
  late Product ringA;
  late InvoiceRecord finalizedInvA;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    final appSettings = SqliteAppSettingsRepository(appDb.db);
    businessRepo = SqliteBusinessRepository(appDb.db, appSettings);
    customerRepo = SqliteCustomerRepository(appDb.db);
    productRepo = SqliteProductRepository(appDb.db);
    rateRepo = SqliteSilverRateRepository(appDb.db);
    orderRepo = SqliteOrderRepository(appDb.db);
    billingRepo = SqliteBillingRepository(appDb.db);
    paymentRepo = SqlitePaymentRepository(appDb.db);
    returnRepo = SqliteReturnRepository(appDb.db);
    fineSilverRepo = SqliteFineSilverRepository(appDb.db);
    reportsService = SqliteReportsService(appDb.db);

    bizA = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'VP Silver Wholesale',
        ownerName: 'Vrushank',
        deviceCode: 'W1',
        deviceName: 'Office PC',
        platform: DevicePlatform.windows,
        state: 'Rajasthan',
        gstin: '08ABCDE1234F1Z5',
        gstEnabled: true,
        defaultSilverMarkupPctX10000: 20000,
      ),
    );
    bizB = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'Other Firm',
        ownerName: 'Ravi',
        deviceCode: 'W1',
        deviceName: 'Other PC',
        platform: DevicePlatform.windows,
      ),
    );
    custA = await customerRepo.createCustomer(
      businessId: bizA.business.id,
      input: const CustomerInput(
        name: 'Jodhpur Jewellers',
        phone: '9829012345',
        state: 'Rajasthan',
      ),
    );
    final catA = await productRepo.createCategory(
      businessId: bizA.business.id,
      input: const ProductCategoryInput(name: 'Rings'),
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
        fineDeductionBasis: FineDeductionBasis.finalValue,
        roundingMode: RoundingMode.halfUp,
      ),
    );

    final order = await orderRepo.createOrder(
      businessId: bizA.business.id,
      deviceCode: 'W1',
      includeFiscalYear: true,
      confirmImmediately: true,
      input: OrderInput(
        customerId: custA.id,
        orderDate: now,
        ratePolicy: OrderRatePolicy.atOrderConfirmation,
        silverRateId: rate.id,
        baseRatePaisePerKg: rate.baseRatePaisePerKg,
        markupPctX10000: rate.markupPctX10000,
        rateSource: rate.source,
        rateEffectiveAt: now,
        roundingMode: RoundingMode.halfUp,
        items: [
          OrderLineInput(
            productId: ringA.id,
            quantity: 10,
            grossWeightMg: 100000,
            touchX100: 92500,
            pricingBasis: ProductRateBasis.perGram,
          ),
        ],
      ),
    );

    final draftInv = await billingRepo.createDraftInvoice(
      businessId: bizA.business.id,
      actorRole: BusinessRole.owner,
      input: CreateInvoiceInput(
        orderId: order.id,
        invoiceType: InvoiceType.nonGst,
        taxMode: TaxMode.none,
        invoiceDate: now,
        paymentTermsDays: 10,
        lines: [
          CreateInvoiceLineInput(
            orderItemId: order.items.single.id,
            productId: ringA.id,
            quantity: 10,
            grossWeightMg: 100000,
            touchX100: 92500,
            pricingBasis: ProductRateBasis.perGram,
          ),
        ],
      ),
    );
    finalizedInvA = await billingRepo.finalizeInvoice(
      businessId: bizA.business.id,
      invoiceId: draftInv.id,
      deviceCode: 'W1',
      invoicePrefix: 'INV',
      includeFiscalYear: true,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  group('Migration v5 -> v6 upgrade', () {
    test('upgrades existing v5 database cleanly', () async {
      final db = await AppDatabase.openInMemory(
        customMigrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
          MigrationV5(),
        ],
        targetVersion: 5,
      );
      expect(await db.db.getVersion(), 5);
      await AppDatabase.runMigrations(db.db, fromVersion: 5, toVersion: 6);
      await db.db.setVersion(6);

      final tables = await db.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final names = tables.map((r) => r['name'] as String).toSet();
      expect(names, contains('sales_returns'));
      expect(names, contains('sales_return_items'));
      expect(names, contains('fine_silver_deposits'));
      expect(names, contains('fine_silver_movements'));
      await db.close();
    });
  });

  group('Sales Returns & Inspection', () {
    test(
      'partial returns, over-return block, inspection before stock, separate from credit notes',
      () async {
        final lines = await returnRepo.getReturnableLines(
          businessId: bizA.business.id,
          invoiceId: finalizedInvA.id,
        );
        final invItemId = lines.single.invoiceItemId;

        final stockBefore = (await appDb.db.query('stock_movements')).length;
        final cnBefore = (await appDb.db.query('credit_notes')).length;

        // First partial return: 4 pcs / 40 g
        var ret1 = await returnRepo.createReturn(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateReturnInput(
            invoiceId: finalizedInvA.id,
            returnDate: DateTime.utc(2026, 12, 22),
            customerReason: 'Size exchange',
            lines: [
              CreateReturnLineInput(
                invoiceItemId: invItemId,
                returnedQty: 4,
                returnedGrossWeightMg: 40000,
              ),
            ],
          ),
        );
        expect(ret1.returnNumber, 'RET-2627-W1-0001');
        // MUST NOT increase stock or create credit note before inspection!
        expect((await appDb.db.query('stock_movements')).length, stockBefore);
        expect((await appDb.db.query('credit_notes')).length, cnBefore);

        // Over-return (7 pcs when only 6 remain) is blocked.
        await expectLater(
          () => returnRepo.createReturn(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            input: CreateReturnInput(
              invoiceId: finalizedInvA.id,
              returnDate: DateTime.utc(2026, 12, 22),
              customerReason: 'Too many',
              lines: [
                CreateReturnLineInput(
                  invoiceItemId: invItemId,
                  returnedQty: 7,
                  returnedGrossWeightMg: 60000,
                ),
              ],
            ),
          ),
          throwsStateError,
        );

        // Inspect as RESTOCK -> creates finished_goods stock movement.
        ret1 = await returnRepo.inspectItem(
          businessId: bizA.business.id,
          returnId: ret1.id,
          input: InspectReturnItemInput(
            returnItemId: ret1.items.single.id,
            outcome: ReturnOutcome.restock,
            inspectedQty: 4,
            inspectedGrossWeightMg: 40000,
            inspectedTouchX100: 92500,
            decisionReason: 'Undamaged finished rings',
          ),
        );
        expect(ret1.status, ReturnStatus.completed);
        expect(ret1.items.single.stockMovementId, isNotNull);
        expect(
          (await appDb.db.query('stock_movements')).length,
          stockBefore + 1,
        );
        // Financial credit note still separate (0 created automatically).
        expect((await appDb.db.query('credit_notes')).length, cnBefore);

        // Second return rejected -> MUST NOT add stock.
        final movAfterRestock = (await appDb.db.query(
          'stock_movements',
        )).length;
        var ret2 = await returnRepo.createReturn(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateReturnInput(
            invoiceId: finalizedInvA.id,
            returnDate: DateTime.utc(2026, 12, 22),
            customerReason: 'Customer complaint',
            lines: [
              CreateReturnLineInput(
                invoiceItemId: invItemId,
                returnedQty: 2,
                returnedGrossWeightMg: 20000,
              ),
            ],
          ),
        );
        ret2 = await returnRepo.inspectItem(
          businessId: bizA.business.id,
          returnId: ret2.id,
          input: InspectReturnItemInput(
            returnItemId: ret2.items.single.id,
            outcome: ReturnOutcome.reject,
            inspectedQty: 2,
            inspectedGrossWeightMg: 20000,
            decisionReason: 'Damaged by external wear',
          ),
        );
        expect(ret2.status, ReturnStatus.rejected);
        expect(
          (await appDb.db.query('stock_movements')).length,
          movAfterRestock,
        );

        // Cross-business isolation.
        expect(
          await returnRepo.listReturns(businessId: bizB.business.id),
          isEmpty,
        );
      },
    );
  });

  group('Fine Silver Metal Account & FINE-03', () {
    test(
      '1,000 g @ 925 = 925 g fine; ₹138,750 - 2% = ₹135,975; ownership strictly separated',
      () async {
        final calc = FineSilverCalculator.calculate(
          grossWeightMg: 1000000,
          appliedTouchX100: 92500,
          appliedRateMicroInrPerG: 150000000, // ₹150/g
          valuationMode: FineValuationMode.formula,
          deductionBasis: FineDeductionBasis.finalValue,
          deductionPctX10000: 20000, // 2%
        );
        expect(calc.fineWeightMg, 925000);
        expect(calc.grossFineValuePaise, 13875000); // ₹138,750.00
        expect(calc.deductionAmountPaise, 277500); // ₹2,775.00
        expect(calc.acceptedValuePaise, 13597500); // ₹135,975.00 EXACT!

        final cashBefore = await customerRepo.computeOutstandingPaise(
          businessId: bizA.business.id,
          customerId: custA.id,
        );
        final stockBefore = (await appDb.db.query('stock_movements')).length;

        // Mode A: Customer-owned silver held by business.
        var lot = await fineSilverRepo.createDeposit(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateFineSilverDepositInput(
            customerId: custA.id,
            depositDate: DateTime.utc(2026, 12, 22),
            ownershipMode: FineSilverOwnershipMode.customerOwned,
            grossWeightMg: 1000000,
            declaredTouchX100: 93000, // customer claimed 930
            testedTouchX100: 92500, // tested 925 -> applied 925
            appliedRateMicroInrPerG: 150000000,
            rateSource: 'Manual Desk',
            rateEffectiveAt: DateTime.utc(2026, 12, 22),
            valuationMode: FineValuationMode.formula,
            deductionBasis: FineDeductionBasis.finalValue,
            deductionPctX10000: 20000,
          ),
        );
        expect(lot.declaredTouchX100, 93000);
        expect(lot.testedTouchX100, 92500);
        expect(lot.appliedTouchX100, 92500);
        expect(lot.appliedTouchBasis, TouchBasis.tested);
        expect(lot.acceptedValuePaise, 13597500);
        expect(lot.remainingFineMg, 925000);

        // Cash ledger and business stock MUST be completely untouched!
        expect(
          await customerRepo.computeOutstandingPaise(
            businessId: bizA.business.id,
            customerId: custA.id,
          ),
          cashBefore,
        );
        expect((await appDb.db.query('stock_movements')).length, stockBefore);

        // Partial usage: 300 g fine -> 625 g remaining.
        lot = await fineSilverRepo.recordLotUsage(
          businessId: bizA.business.id,
          depositId: lot.id,
          movementType: FineSilverMovementType.manufacturingConsumption,
          fineWeightMg: 300000,
          reason: 'Used in ring batch',
        );
        expect(lot.remainingFineMg, 625000);
        expect(lot.status, FineSilverLotStatus.partiallyUsed);

        // Overuse blocked (700 g > 625 g).
        await expectLater(
          () => fineSilverRepo.recordLotUsage(
            businessId: bizA.business.id,
            depositId: lot.id,
            movementType: FineSilverMovementType.partialUsage,
            fineWeightMg: 700000,
            reason: 'Too much',
          ),
          throwsStateError,
        );

        // Immutability triggers protect deposit valuation & movements.
        await expectLater(
          () => appDb.db.update(
            'fine_silver_deposits',
            {'accepted_value_paise': 1},
            where: 'id = ?',
            whereArgs: [lot.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Mode B: Outright purchase DOES update cash ledger & business stock explicitly.
        final purchase = await fineSilverRepo.createDeposit(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateFineSilverDepositInput(
            customerId: custA.id,
            depositDate: DateTime.utc(2026, 12, 22),
            ownershipMode: FineSilverOwnershipMode.outrightPurchase,
            grossWeightMg: 100000,
            declaredTouchX100: 99900,
            appliedRateMicroInrPerG: 150000000,
            rateSource: 'Manual Desk',
            rateEffectiveAt: DateTime.utc(2026, 12, 22),
            valuationMode: FineValuationMode.formula,
            deductionBasis: FineDeductionBasis.none,
            addPurchasedToBusinessStock: true,
          ),
        );
        expect(purchase.ledgerEntryId, isNotNull);
        expect(purchase.stockMovementId, isNotNull);
        expect(
          (await appDb.db.query('stock_movements')).length,
          stockBefore + 1,
        );
        // Customer-owned balance still excludes outright purchase!
        expect(
          await fineSilverRepo.getCustomerMetalBalanceFineMg(
            businessId: bizA.business.id,
            customerId: custA.id,
          ),
          625000,
        );
      },
    );
  });

  group('All 10 Reports + CSV/PDF Export', () {
    test(
      'runs all 10 reports accurately with isolation and PDF/CSV output',
      () async {
        await paymentRepo.recordPayment(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreatePaymentInput(
            customerId: custA.id,
            paymentDate: DateTime.utc(2026, 12, 22),
            amountPaise: 500000,
            method: PaymentMethod.cash,
            allocations: [
              PaymentAllocationInput(
                invoiceId: finalizedInvA.id,
                amountPaise: 500000,
              ),
            ],
          ),
        );

        for (final type in ReportType.values) {
          final reportA = await reportsService.generate(
            businessId: bizA.business.id,
            type: type,
          );
          expect(reportA.columns, isNotEmpty);
          expect(reportA.toCsv(), isNotEmpty);

          // Zero cross-business leakage on bizB.
          final reportB = await reportsService.generate(
            businessId: bizB.business.id,
            type: type,
          );
          expect(reportB.rows, isEmpty);
        }

        final sales = await reportsService.generate(
          businessId: bizA.business.id,
          type: ReportType.sales,
        );
        final pdfBytes = await sales.toPdf(businessName: 'VP Silver Wholesale');
        expect(latin1.decode(pdfBytes.take(5).toList()), '%PDF-');
      },
    );
  });

  group('Safe Local Backup & Restore', () {
    test(
      'creates valid backup, rejects corrupted/invalid files, creates safety backup on restore',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'vp_backup_test_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final livePath = p.join(tempDir.path, 'live.db');
        final backupPath = p.join(tempDir.path, 'backup.db');
        final safetyPath = p.join(tempDir.path, 'safety.db');
        final badPath = p.join(tempDir.path, 'corrupt.db');

        const service = BackupService();
        final live = await AppDatabase.open(customPath: livePath);
        await SqliteBusinessRepository(
          live.db,
          SqliteAppSettingsRepository(live.db),
        ).createLocalBusinessWithOwner(
          const CreateBusinessInput(
            businessName: 'Backup Test Firm',
            ownerName: 'Vrushank',
            deviceCode: 'W1',
            deviceName: 'PC',
            platform: DevicePlatform.windows,
          ),
        );

        final created = await service.createBackup(
          db: live.db,
          destinationPath: backupPath,
        );
        expect(created.isValid, isTrue);
        expect(created.schemaVersion, AppDatabase.latestSchemaVersion);
        expect(created.businessCount, 1);

        // Corrupted file rejected.
        await File(badPath).writeAsString('NOT A SQLITE DATABASE AT ALL' * 10);
        final badCheck = await service.validateBackupFile(badPath);
        expect(badCheck.isValid, isFalse);

        // Restore valid backup creates safety backup first.
        final restored = await service.restoreBackup(
          activeDb: live.db,
          activeDbPath: livePath,
          backupPath: backupPath,
          safetyBackupPath: safetyPath,
        );
        expect(restored.result.isValid, isTrue);
        expect(File(safetyPath).existsSync(), isTrue);

        // Re-open restored DB and confirm data survived intact.
        final reopened = await AppDatabase.open(customPath: livePath);
        final bizRows = await reopened.db.query('businesses');
        expect(bizRows.single['name'], 'Backup Test Firm');
        await reopened.close();
      },
    );
  });

  group('Manufacturing with Customer-Owned Fine Silver Lot (Migration v7)', () {
    test(
      'selects customer-owned lot in batch, blocks overuse & outright purchase, consumes via metal ledger only',
      () async {
        // Verify v6 -> v7 upgrade cleanly preserves tables.
        final v6db = await AppDatabase.openInMemory(
          customMigrations: const [
            MigrationV1(),
            MigrationV2(),
            MigrationV3(),
            MigrationV4(),
            MigrationV5(),
            MigrationV6(),
          ],
          targetVersion: 6,
        );
        await AppDatabase.runMigrations(v6db.db, fromVersion: 6, toVersion: 7);
        await v6db.db.setVersion(7);
        expect(await v6db.db.getVersion(), 7);
        await v6db.close();

        final mfgRepo = SqliteManufacturingRepository(appDb.db);

        final lot = await fineSilverRepo.createDeposit(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateFineSilverDepositInput(
            customerId: custA.id,
            depositDate: DateTime.utc(2026, 12, 22),
            ownershipMode: FineSilverOwnershipMode.customerOwned,
            grossWeightMg: 1000000, // 1,000 g @ 925 = 925 g fine
            declaredTouchX100: 92500,
            testedTouchX100: 92500,
            appliedRateMicroInrPerG: 150000000,
            rateSource: 'Manual',
            rateEffectiveAt: DateTime.utc(2026, 12, 22),
            valuationMode: FineValuationMode.formula,
            deductionBasis: FineDeductionBasis.none,
          ),
        );

        final purchaseLot = await fineSilverRepo.createDeposit(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateFineSilverDepositInput(
            customerId: custA.id,
            depositDate: DateTime.utc(2026, 12, 22),
            ownershipMode: FineSilverOwnershipMode.outrightPurchase,
            grossWeightMg: 200000,
            declaredTouchX100: 99900,
            appliedRateMicroInrPerG: 150000000,
            rateSource: 'Manual',
            rateEffectiveAt: DateTime.utc(2026, 12, 22),
            valuationMode: FineValuationMode.formula,
            deductionBasis: FineDeductionBasis.none,
            addPurchasedToBusinessStock: false,
          ),
        );

        var batch = await mfgRepo.createBatch(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateBatchInput(
            productId: ringA.id,
            plannedQty: 40,
            plannedGrossWeightMg: 400000,
          ),
        );

        // Outright-purchase lot must be blocked from customer-owned selector.
        await expectLater(
          () => mfgRepo.addInput(
            businessId: bizA.business.id,
            batchId: batch.id,
            input: AddBatchInputParams(
              fineSilverDepositId: purchaseLot.id,
              grossWeightMg: 100000,
              touchX100: 99900,
            ),
          ),
          throwsStateError,
        );

        // Overuse (> 925 g fine) must be blocked.
        await expectLater(
          () => mfgRepo.addInput(
            businessId: bizA.business.id,
            batchId: batch.id,
            input: AddBatchInputParams(
              fineSilverDepositId: lot.id,
              grossWeightMg: 1050000, // 971.25 g fine > 925 g available
              touchX100: 92500,
            ),
          ),
          throwsStateError,
        );

        // Add 400 g fine directly from customer-owned lot (432.432 g gross @ 925 = ~400 g fine).
        batch = await mfgRepo.addInput(
          businessId: bizA.business.id,
          batchId: batch.id,
          input: AddBatchInputParams(
            fineSilverDepositId: lot.id,
            grossWeightMg: 400000, // 400 g @ 925 = 370 g fine
            touchX100: 92500,
          ),
        );
        expect(batch.inputs.single.isCustomerOwned, isTrue);
        expect(batch.inputs.single.displayName, contains('Customer-Owned'));
        expect(batch.inputs.single.fineWeightMg, 370000);

        batch = await mfgRepo.addOutput(
          businessId: bizA.business.id,
          batchId: batch.id,
          output: AddBatchOutputParams(
            outputType: ProductionOutputType.finishedGoods,
            productId: ringA.id,
            quantity: 40,
            grossWeightMg: 400000,
            touchX100: 92500,
          ),
        );

        final rawStockMovementsBefore = (await appDb.db.query(
          'stock_movements',
          where: "business_id = ? AND stock_bucket = 'raw_silver'",
          whereArgs: [bizA.business.id],
        )).length;

        batch = await mfgRepo.completeBatch(
          businessId: bizA.business.id,
          batchId: batch.id,
          actorRole: BusinessRole.owner,
        );
        expect(batch.status, BatchStatus.completed);
        expect(batch.inputs.single.fineSilverMovementId, isNotNull);
        expect(batch.inputs.single.stockMovementId, isNull);

        // Raw silver business stock MUST NOT have any debit row added!
        final rawStockMovementsAfter = (await appDb.db.query(
          'stock_movements',
          where: "business_id = ? AND stock_bucket = 'raw_silver'",
          whereArgs: [bizA.business.id],
        )).length;
        expect(rawStockMovementsAfter, rawStockMovementsBefore);

        // Customer fine silver balance reduced strictly from 925 g to 555 g.
        final remFine = await fineSilverRepo.getCustomerMetalBalanceFineMg(
          businessId: bizA.business.id,
          customerId: custA.id,
        );
        expect(remFine, 555000);
        final updatedLot = await fineSilverRepo.getDepositById(
          businessId: bizA.business.id,
          depositId: lot.id,
        );
        expect(updatedLot!.status, FineSilverLotStatus.partiallyUsed);
      },
    );
  });
}
