import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/core/services/backup_service.dart';
import 'package:vp_silver_wholesale/core/services/statement_pdf_service.dart';
import 'package:vp_silver_wholesale/features/billing/data/sqlite_billing_repository.dart';
import 'package:vp_silver_wholesale/features/billing/domain/billing_models.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/customers/data/sqlite_customer_repository.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/dashboard/data/sqlite_dashboard_repository.dart';
import 'package:vp_silver_wholesale/features/fine_silver/data/sqlite_fine_silver_repository.dart';
import 'package:vp_silver_wholesale/features/fine_silver/domain/fine_silver_models.dart';
import 'package:vp_silver_wholesale/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:vp_silver_wholesale/features/inventory/domain/inventory_models.dart';
import 'package:vp_silver_wholesale/features/manufacturing/data/sqlite_manufacturing_repository.dart';
import 'package:vp_silver_wholesale/features/manufacturing/domain/manufacturing_models.dart';
import 'package:vp_silver_wholesale/features/orders/data/sqlite_order_repository.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_models.dart';
import 'package:vp_silver_wholesale/features/packing/data/sqlite_packing_repository.dart';
import 'package:vp_silver_wholesale/features/packing/domain/packing_models.dart';
import 'package:vp_silver_wholesale/features/payments/data/sqlite_payment_repository.dart';
import 'package:vp_silver_wholesale/features/payments/domain/payment_models.dart';
import 'package:vp_silver_wholesale/features/products/data/sqlite_product_repository.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/reports/data/sqlite_reports_service.dart';
import 'package:vp_silver_wholesale/features/silver_rates/data/sqlite_silver_rate_repository.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_models.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/models/precision_values.dart';

Future<ActiveBusinessSummary> _createBiz(
  AppDatabase appDb,
  String name,
  String deviceCode,
) async {
  final settings = SqliteAppSettingsRepository(appDb.db);
  final bizRepo = SqliteBusinessRepository(appDb.db, settings);
  return bizRepo.createLocalBusinessWithOwner(
    CreateBusinessInput(
      businessName: name,
      ownerName: 'Owner',
      deviceCode: deviceCode,
      deviceName: 'Test PC',
      platform: DevicePlatform.windows,
      city: 'Jodhpur',
      state: 'Rajasthan',
      gstin: '08AAAAA0000A1Z5',
      gstEnabled: true,
      defaultSilverMarkupPctX10000: 20000,
    ),
  );
}

void main() {
  group(
    'BackupService Phase 8 hardening (SHA-256, auto-backup, retention, reopen)',
    () {
      late Directory tempDir;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('vp_phase8_bk_');
      });

      tearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      test(
        'creates SHA-256 manifest, rejects 1-byte tamper, and rejects corrupt manifest',
        () async {
          final dbPath = p.join(tempDir.path, 'live.db');
          final appDb = await AppDatabase.open(customPath: dbPath);
          await _createBiz(appDb, 'VP Silver A', 'W1');

          const service = BackupService();
          final backupPath = p.join(
            tempDir.path,
            BackupService.generateFileName(kind: BackupKind.manual),
          );
          final res = await service.createBackup(
            db: appDb.db,
            destinationPath: backupPath,
            kind: BackupKind.manual,
          );
          expect(res.isValid, isTrue);
          expect(res.sha256Hex, isNotNull);
          expect(
            File(BackupService.manifestPathFor(backupPath)).existsSync(),
            isTrue,
          );

          // Tamper with 1 byte inside the backup file -> must fail SHA-256 check!
          final tamperedBytes = await File(backupPath).readAsBytes();
          tamperedBytes[tamperedBytes.length - 1] ^= 0xFF;
          await File(backupPath).writeAsBytes(tamperedBytes);

          final badCheck = await service.validateBackupFile(backupPath);
          expect(badCheck.isValid, isFalse);
          expect(badCheck.message, contains('SHA-256 checksum mismatch'));

          // Corrupt manifest JSON -> must also reject.
          await File(
            BackupService.manifestPathFor(backupPath),
          ).writeAsString('{broken-json');
          final badManifest = await service.validateBackupFile(backupPath);
          expect(badManifest.isValid, isFalse);
          expect(badManifest.message, contains('manifest'));

          await appDb.db.close();
        },
      );

      test(
        'daily auto-backup keeps last 7 auto backups and NEVER deletes manual or safety backups',
        () async {
          final dbPath = p.join(tempDir.path, 'auto_test.db');
          final backupDir = Directory(p.join(tempDir.path, 'backups'));
          await backupDir.create(recursive: true);

          final appDb = await AppDatabase.open(customPath: dbPath);
          await _createBiz(appDb, 'VP Auto Test', 'W1');
          final settings = SqliteAppSettingsRepository(appDb.db);
          const service = BackupService();

          // Create 1 manual and 1 safety backup first.
          final manualPath = p.join(
            backupDir.path,
            BackupService.generateFileName(
              kind: BackupKind.manual,
              now: DateTime.utc(2026, 1, 1, 10, 0),
            ),
          );
          final safetyPath = p.join(
            backupDir.path,
            BackupService.generateFileName(
              kind: BackupKind.safety,
              now: DateTime.utc(2026, 1, 1, 10, 1),
            ),
          );
          await service.createBackup(
            db: appDb.db,
            destinationPath: manualPath,
            kind: BackupKind.manual,
            now: DateTime.utc(2026, 1, 1, 10, 0),
          );
          await service.createBackup(
            db: appDb.db,
            destinationPath: safetyPath,
            kind: BackupKind.safety,
            now: DateTime.utc(2026, 1, 1, 10, 1),
          );

          // Simulate 9 consecutive daily auto-backups (default keepCount = 7).
          for (var day = 1; day <= 9; day++) {
            final now = DateTime.utc(2026, 12, day, 9, 0);
            final autoRes = await service.runAutoBackupIfDue(
              db: appDb.db,
              appSettings: settings,
              backupDir: backupDir,
              now: now,
            );
            expect(autoRes.ran, isTrue);
            expect(autoRes.success, isTrue);

            // Same day retry -> must skip cleanly!
            final skipped = await service.runAutoBackupIfDue(
              db: appDb.db,
              appSettings: settings,
              backupDir: backupDir,
              now: now.add(const Duration(hours: 2)),
            );
            expect(skipped.ran, isFalse);
          }

          final listed = await service.listBackups(backupDir);
          final autos = listed.where((b) => b.kind == BackupKind.auto).toList();
          final manuals = listed
              .where((b) => b.kind == BackupKind.manual)
              .toList();
          final safeties = listed
              .where((b) => b.kind == BackupKind.safety)
              .toList();

          expect(autos.length, 7); // Strictly last 7 successful auto-backups.
          expect(manuals.length, 1); // Never deleted!
          expect(safeties.length, 1); // Never deleted!

          // Confirm oldest (day 1 & day 2) were pruned and day 9 kept.
          expect(autos.first.fileName, contains('20261209'));
          expect(autos.last.fileName, contains('20261203'));

          await appDb.db.close();
        },
      );

      test(
        'restoreBackup creates safety backup and AppDatabase.reopen loads restored data',
        () async {
          final dbPath = p.join(tempDir.path, 'restore_live.db');
          final appDb = await AppDatabase.open(customPath: dbPath);
          final biz = await _createBiz(appDb, 'Original Silver', 'W1');
          final custRepo = SqliteCustomerRepository(appDb.db);
          await custRepo.createCustomer(
            businessId: biz.business.id,
            input: const CustomerInput(
              name: 'Customer Before Backup',
              phone: '9829000001',
            ),
          );

          const service = BackupService();
          final backupPath = p.join(tempDir.path, 'snapshot.db');
          final snap = await service.createBackup(
            db: appDb.db,
            destinationPath: backupPath,
          );
          expect(snap.isValid, isTrue);

          // Add a second customer AFTER the backup.
          await custRepo.createCustomer(
            businessId: biz.business.id,
            input: const CustomerInput(
              name: 'Customer After Backup',
              phone: '9829000002',
            ),
          );

          final safetyPath = p.join(
            tempDir.path,
            BackupService.generateFileName(kind: BackupKind.safety),
          );
          final restored = await service.restoreBackup(
            activeDb: appDb.db,
            activeDbPath: dbPath,
            backupPath: backupPath,
            safetyBackupPath: safetyPath,
          );
          expect(restored.result.isValid, isTrue);
          expect(File(safetyPath).existsSync(), isTrue);

          // Reopen safely and confirm restored snapshot is live!
          await appDb.reopen();
          final afterCustomers = await SqliteCustomerRepository(
            appDb.db,
          ).listCustomers(businessId: biz.business.id);
          expect(afterCustomers.length, 1);
          expect(afterCustomers.first.name, 'Customer Before Backup');

          final fkEnabled = await appDb.db.rawQuery('PRAGMA foreign_keys;');
          expect(fkEnabled.first.values.first, 1);

          await appDb.db.close();
        },
      );
    },
  );

  group('Phase 8 Live Dashboard, PDFs & Full Jodhpur Wholesale E2E Regression', () {
    test(
      'end-to-end wholesale flow reconciles dashboard, ledger, fine silver, manufacturing, packing, reports, and PDFs',
      () async {
        final appDb = await AppDatabase.openInMemory();
        final bizA = await _createBiz(appDb, 'Shree Silver House', 'W1');
        final bizB = await _createBiz(appDb, 'Other Firm B', 'W2');
        final bId = bizA.business.id;

        final custRepo = SqliteCustomerRepository(appDb.db);
        final prodRepo = SqliteProductRepository(appDb.db);
        final rateRepo = SqliteSilverRateRepository(appDb.db);
        final orderRepo = SqliteOrderRepository(appDb.db);
        final invRepo = SqliteInventoryRepository(appDb.db);
        final mfgRepo = SqliteManufacturingRepository(appDb.db);
        final packRepo = SqlitePackingRepository(appDb.db);
        final billRepo = SqliteBillingRepository(appDb.db);
        final payRepo = SqlitePaymentRepository(appDb.db);
        final fineRepo = SqliteFineSilverRepository(appDb.db);
        final dashRepo = SqliteDashboardRepository(appDb.db);
        final reportSvc = SqliteReportsService(appDb.db);
        final now = DateTime.now().toUtc();

        // 1. Customer with ₹15,000 opening balance (Dr).
        final cust = await custRepo.createCustomer(
          businessId: bId,
          input: const CustomerInput(
            name: 'Jodhpur Gems',
            phone: '9829012345',
            city: 'Jodhpur',
            state: 'Rajasthan',
            openingBalancePaise: 1500000, // Rs. 15,000.00 Dr
          ),
        );
        // Tenant isolation: add a customer in Business B.
        await custRepo.createCustomer(
          businessId: bizB.business.id,
          input: const CustomerInput(
            name: 'Secret Firm B Buyer',
            phone: '9000000000',
            openingBalancePaise: 9999900,
          ),
        );

        // 2. Category + Product (Silver Ring 925).
        final cat = await prodRepo.createCategory(
          businessId: bId,
          input: const ProductCategoryInput(name: 'Rings'),
        );
        final prod = await prodRepo.createProduct(
          businessId: bId,
          input: ProductInput(
            categoryId: cat.id,
            sku: 'RNG-925',
            name: 'Silver Ring 925',
            defaultTouchX100: 92500,
            rateBasis: ProductRateBasis.perGram,
          ),
        );
        final coinProd = await prodRepo.createProduct(
          businessId: bId,
          input: ProductInput(
            categoryId: cat.id,
            sku: 'COIN-999',
            name: 'Silver Coin',
            defaultTouchX100: 99900,
            rateBasis: ProductRateBasis.perPiece,
          ),
        );

        // 3. Silver rate ₹150,000/kg + 2% markup = ₹153,000/kg (₹153/g).
        final rate1 = await rateRepo.addRate(
          businessId: bId,
          input: CreateSilverRateInput(
            rateValue: 15000000,
            inputUnit: RateInputUnit.kg,
            source: 'Manual Desk Entry',
            effectiveAt: now,
            markupPctX10000: 20000,
            fineDeductionPctX10000: 20000,
            fineDeductionBasis: FineDeductionBasis.finalValue,
            roundingMode: RoundingMode.halfUp,
          ),
        );
        expect(rate1.sellingRatePaisePerKg, 15300000);

        // 4. Confirmed Wholesale Order: 5 kg = ₹7,65,000.00 locked at ₹153/g.
        final order = await orderRepo.createOrder(
          businessId: bId,
          deviceCode: 'W1',
          includeFiscalYear: true,
          confirmImmediately: true,
          input: OrderInput(
            customerId: cust.id,
            orderDate: now,
            ratePolicy: OrderRatePolicy.atOrderConfirmation,
            silverRateId: rate1.id,
            baseRatePaisePerKg: rate1.baseRatePaisePerKg,
            markupPctX10000: rate1.markupPctX10000,
            rateSource: rate1.source,
            rateEffectiveAt: now,
            roundingMode: RoundingMode.halfUp,
            items: [
              OrderLineInput(
                productId: prod.id,
                quantity: 100,
                grossWeightMg: 5000000, // 5 kg
                touchX100: 92500,
                pricingBasis: ProductRateBasis.perGram,
              ),
              OrderLineInput(
                productId: coinProd.id,
                quantity: 1,
                grossWeightMg: 10000,
                touchX100: 99900,
                pricingBasis: ProductRateBasis.perPiece,
                unitPricePaise: 300000, // Rs. 3,000.00
              ),
            ],
          ),
        );
        expect(order.orderTotalPaise, 76800000); // 7,65,000 + 3,000

        // Market rate jumps to ₹200,000/kg -> confirmed order remains unchanged!
        await rateRepo.addRate(
          businessId: bId,
          input: CreateSilverRateInput(
            rateValue: 20000000,
            inputUnit: RateInputUnit.kg,
            source: 'Manual Desk Entry',
            effectiveAt: now.add(const Duration(minutes: 1)),
            markupPctX10000: 20000,
            fineDeductionPctX10000: 20000,
            fineDeductionBasis: FineDeductionBasis.finalValue,
            roundingMode: RoundingMode.halfUp,
          ),
        );
        final reloadedOrder = await orderRepo.getOrderById(
          businessId: bId,
          orderId: order.id,
        );
        expect(reloadedOrder!.orderTotalPaise, 76800000);

        // 5. Fine Silver Deposit: FINE-03 (1,000 g @ 925, ₹150/g, 2% deduction = ₹135,975.00).
        final lot = await fineRepo.createDeposit(
          businessId: bId,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateFineSilverDepositInput(
            customerId: cust.id,
            depositDate: now,
            ownershipMode: FineSilverOwnershipMode.customerOwned,
            grossWeightMg: 1000000,
            declaredTouchX100: 93000,
            testedTouchX100: 92500,
            appliedRateMicroInrPerG: 150000000,
            rateSource: 'Agreed Lock',
            rateEffectiveAt: now,
            valuationMode: FineValuationMode.formula,
            deductionBasis: FineDeductionBasis.finalValue,
            deductionPctX10000: 20000,
          ),
        );
        expect(lot.fineWeightMg, 925000);
        expect(lot.acceptedValuePaise, 13597500);

        // 6. Manufacturing reconciliation regression (925 - 921.5 - 2.7 = 0.8 g).
        final rawItem = await invRepo.createStockItem(
          businessId: bId,
          input: const CreateStockItemInput(
            stockBucket: StockBucket.rawSilver,
            itemCode: 'RAW-925',
            itemName: 'Silver Granules 925',
            defaultTouchX100: 92500,
            openingQty: 0,
            openingGrossWeightMg: 1000000, // 1,000 g
          ),
        );
        var batch = await mfgRepo.createBatch(
          businessId: bId,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreateBatchInput(
            orderId: order.id,
            productId: prod.id,
            plannedQty: 100,
            plannedGrossWeightMg: 970000,
            plannedTouchX100: 95000,
            reconciliationBasis: ReconciliationBasis.fineWeight,
          ),
          actorProfileId: bizA.profile.id,
        );
        batch = await mfgRepo.startBatch(
          businessId: bId,
          batchId: batch.id,
          actorProfileId: bizA.profile.id,
        );
        batch = await mfgRepo.addInput(
          businessId: bId,
          batchId: batch.id,
          input: AddBatchInputParams(
            stockItemId: rawItem.id,
            grossWeightMg: 1000000,
            touchX100: 92500,
          ),
        );
        batch = await mfgRepo.addOutput(
          businessId: bId,
          batchId: batch.id,
          output: AddBatchOutputParams(
            outputType: ProductionOutputType.finishedGoods,
            productId: prod.id,
            quantity: 100,
            grossWeightMg: 970000,
            touchX100: 95000,
          ),
        );
        batch = await mfgRepo.addOutput(
          businessId: bId,
          batchId: batch.id,
          output: const AddBatchOutputParams(
            outputType: ProductionOutputType.recoverableScrap,
            quantity: 0,
            grossWeightMg: 3000,
            touchX100: 90000,
          ),
        );
        expect(batch.unexplainedFineDiffMg, 800); // 0.8 g!
        final finishedOut = batch.outputs.singleWhere(
          (o) => o.outputType == ProductionOutputType.finishedGoods,
        );

        await mfgRepo.updateReconciliation(
          businessId: bId,
          batchId: batch.id,
          classification: const ReconciliationClassification(
            processLossGrossMg: 27000,
            processLossFineMg: 800,
            reason: 'Verified melting loss',
          ),
          actorProfileId: bizA.profile.id,
        );
        await mfgRepo.completeBatch(
          businessId: bId,
          batchId: batch.id,
          actorRole: BusinessRole.owner,
          actorProfileId: bizA.profile.id,
        );

        // 7. Packing 60 of 100 pcs (40 pcs remaining; zero stock mutation).
        await packRepo.createPackingRecord(
          businessId: bId,
          input: CreatePackingInput(
            productionOutputId: finishedOut.id,
            packedQty: 60,
            packedGrossWeightMg: 582000,
            packetCount: 2,
          ),
        );

        // 8. Finalize Non-GST invoice for Rs. 3,000.00 (no double subtraction!).
        final coinLine = order.items.singleWhere(
          (i) => i.productId == coinProd.id,
        );
        var inv = await billRepo.createDraftInvoice(
          businessId: bId,
          actorRole: BusinessRole.owner,
          input: CreateInvoiceInput(
            orderId: order.id,
            invoiceType: InvoiceType.nonGst,
            taxMode: TaxMode.none,
            invoiceDate: now,
            paymentTermsDays: 15,
            lines: [
              CreateInvoiceLineInput(
                orderItemId: coinLine.id,
                productId: coinProd.id,
                quantity: 1,
                grossWeightMg: 10000,
                pricingBasis: ProductRateBasis.perPiece,
                unitPricePaise: 300000, // Rs. 3,000.00
              ),
            ],
          ),
        );
        inv = await billRepo.finalizeInvoice(
          businessId: bId,
          invoiceId: inv.id,
          deviceCode: 'W1',
          invoicePrefix: 'INV',
          includeFiscalYear: true,
        );
        expect(inv.grandTotalPaise, 300000);

        // 9. Receive Rs. 2,000.00 allocated to that invoice -> Closing = Rs. 16,000.00!
        await payRepo.recordPayment(
          businessId: bId,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreatePaymentInput(
            customerId: cust.id,
            paymentDate: now,
            amountPaise: 200000,
            method: PaymentMethod.upi,
            allocations: [
              PaymentAllocationInput(invoiceId: inv.id, amountPaise: 200000),
            ],
          ),
        );

        // 10. Dashboard KPIs reconcile EXACTLY with business isolation!
        final summary = await dashRepo.loadSummary(
          businessId: bId,
          fromDate: now.subtract(const Duration(days: 7)),
          toDate: now.add(const Duration(days: 1)),
          now: now,
        );
        expect(
          summary.totalOutstandingPaise,
          1600000,
        ); // Rs. 16,000.00 (NOT 14k!)
        expect(summary.todaySalesPaise, 300000); // Rs. 3,000.00
        expect(summary.paymentsReceivedPaise, 200000); // Rs. 2,000.00
        expect(summary.finishedStockGrossMg, 970000); // 970 g business finished
        expect(summary.finishedStockQty, 100); // Packing did NOT reduce stock
        expect(summary.rawSilverGrossMg, 0); // 1,000 g consumed
        expect(summary.customerOwnedFineMg, 925000); // Separate metal balance!
        expect(
          summary.ordersAwaitingPacking,
          1,
        ); // Only 60/100 packed -> not complete

        // 11. Customer Statement & Fine-Silver Receipt PDFs generate valid PDF bytes!
        final ledger = await custRepo.listLedgerEntries(
          businessId: bId,
          customerId: cust.id,
        );
        final stmtBytes = await StatementPdfService.buildCustomerStatementPdf(
          businessName: bizA.business.name,
          businessGstin: bizA.business.gstin,
          customer: cust,
          entries: ledger,
        );
        expect(ascii.decode(stmtBytes.sublist(0, 5)), '%PDF-');

        final receiptBytes =
            await StatementPdfService.buildFineSilverReceiptPdf(
              businessName: bizA.business.name,
              businessGstin: bizA.business.gstin,
              lot: lot,
            );
        expect(ascii.decode(receiptBytes.sublist(0, 5)), '%PDF-');

        // 12. All 10 Reports run cleanly & Business B stays isolated.
        for (final type in ReportType.values) {
          final report = await reportSvc.generate(businessId: bId, type: type);
          expect(report.columns.isNotEmpty, isTrue);
          expect(report.toCsv().contains('Secret Firm B Buyer'), isFalse);
        }

        await appDb.db.close();
      },
    );
  });
}
