import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vp_silver_wholesale/core/database/app_database.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v1.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v2.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v3.dart';
import 'package:vp_silver_wholesale/core/database/migrations/migration_v4.dart';
import 'package:vp_silver_wholesale/core/database/repositories/sqlite_app_settings_repository.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/features/billing/data/invoice_pdf_service.dart';
import 'package:vp_silver_wholesale/features/billing/data/sqlite_billing_repository.dart';
import 'package:vp_silver_wholesale/features/billing/domain/amount_in_words.dart';
import 'package:vp_silver_wholesale/features/billing/domain/billing_models.dart';
import 'package:vp_silver_wholesale/features/billing/domain/invoice_calculator.dart';
import 'package:vp_silver_wholesale/features/business_setup/data/sqlite_business_repository.dart';
import 'package:vp_silver_wholesale/features/customers/data/sqlite_customer_repository.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/orders/data/sqlite_order_repository.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_models.dart';
import 'package:vp_silver_wholesale/features/payments/data/sqlite_payment_repository.dart';
import 'package:vp_silver_wholesale/features/payments/domain/payment_models.dart';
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
  late SqliteBillingRepository billingRepo;
  late SqlitePaymentRepository paymentRepo;

  late ActiveBusinessSummary bizA;
  late ActiveBusinessSummary bizB;
  late Customer custA;
  late Product ringA;
  late Product coinA;
  late WholesaleOrder confirmedOrderA;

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

    bizA = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'VP Silver Exports',
        ownerName: 'Vrushank',
        deviceCode: 'W1',
        deviceName: 'Office PC',
        platform: DevicePlatform.windows,
        city: 'Jodhpur',
        state: 'Rajasthan',
        gstin: '08ABCDE1234F1Z5',
        gstEnabled: true,
        defaultSilverMarkupPctX10000: 20000, // 2%
      ),
    );
    bizB = await businessRepo.createLocalBusinessWithOwner(
      const CreateBusinessInput(
        businessName: 'Other Silver Firm',
        ownerName: 'Kiran',
        deviceCode: 'W1',
        deviceName: 'Other PC',
        platform: DevicePlatform.windows,
        gstEnabled: false,
      ),
    );

    custA = await customerRepo.createCustomer(
      businessId: bizA.business.id,
      input: const CustomerInput(
        name: 'Jodhpur Jewellers',
        phone: '9829012345',
        city: 'Jodhpur',
        state: 'Rajasthan',
        gstin: '08AABCU9603R1ZM',
      ),
    );

    final catA = await productRepo.createCategory(
      businessId: bizA.business.id,
      input: const ProductCategoryInput(name: 'Silver Jewellery'),
    );
    ringA = await productRepo.createProduct(
      businessId: bizA.business.id,
      input: ProductInput(
        categoryId: catA.id,
        sku: 'SR-925',
        name: 'Silver Ring 925',
        defaultTouchX100: 92500,
        rateBasis: ProductRateBasis.perGram,
        hsnCode: '7113',
      ),
    );
    coinA = await productRepo.createProduct(
      businessId: bizA.business.id,
      input: ProductInput(
        categoryId: catA.id,
        sku: 'SC-999',
        name: 'Silver Coin 10g',
        defaultTouchX100: 99900,
        rateBasis: ProductRateBasis.perPiece,
        hsnCode: '7118',
      ),
    );

    final now = DateTime.utc(2026, 12, 22, 10, 0);
    final rate = await rateRepo.addRate(
      businessId: bizA.business.id,
      input: CreateSilverRateInput(
        rateValue: 15000000, // ₹1,50,000/kg -> selling ₹1,53,000/kg
        inputUnit: RateInputUnit.kg,
        source: 'Desk',
        effectiveAt: now,
        markupPctX10000: 20000,
        fineDeductionPctX10000: 20000,
        fineDeductionBasis: FineDeductionBasis.rate,
        roundingMode: RoundingMode.halfUp,
      ),
    );

    confirmedOrderA = await orderRepo.createOrder(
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
        fineRateMicroInrPerG: rate.fineRateMicroInrPerG,
        rateSource: rate.source,
        rateEffectiveAt: now,
        roundingMode: RoundingMode.halfUp,
        items: [
          OrderLineInput(
            productId: ringA.id,
            quantity: 10,
            grossWeightMg: 100000, // 100 g @ ₹153/g = ₹15,300
            touchX100: 92500,
            pricingBasis: ProductRateBasis.perGram,
          ),
          OrderLineInput(
            productId: coinA.id,
            quantity: 5,
            grossWeightMg: 50000,
            touchX100: 99900,
            pricingBasis: ProductRateBasis.perPiece,
            unitPricePaise: 200000, // ₹2,000/pc -> ₹10,000
          ),
        ],
      ),
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  group('Migration v4 -> v5 upgrade', () {
    test('upgrades existing v4 database cleanly with Phase 5 tables', () async {
      final db = await AppDatabase.openInMemory(
        customMigrations: const [
          MigrationV1(),
          MigrationV2(),
          MigrationV3(),
          MigrationV4(),
        ],
        targetVersion: 4,
      );
      expect(await db.db.getVersion(), 4);

      await AppDatabase.runMigrations(db.db, fromVersion: 4, toVersion: 5);
      await db.db.setVersion(5);

      final tables = await db.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final names = tables.map((r) => r['name'] as String).toSet();
      expect(names, contains('invoices'));
      expect(names, contains('invoice_items'));
      expect(names, contains('payments'));
      expect(names, contains('payment_allocations'));
      expect(names, contains('credit_notes'));
      expect(names, contains('credit_note_items'));
      await db.close();
    });
  });

  group('InvoiceCalculator pure math', () {
    test(
      'calculates making, wastage, discount, odd-paisa CGST/SGST, IGST & words',
      () {
        // 100 g @ ₹153/g = ₹15,300.00 + ₹10/g making (₹1,000) + 1% wastage (₹153) - ₹53 discount = ₹16,400.00
        final gstLine = InvoiceCalculator.calculateLine(
          quantity: 10,
          grossWeightMg: 100000,
          touchX100: 92500,
          pricingBasis: ProductRateBasis.perGram,
          appliedRateMicroInrPerG: 153000000,
          makingChargeBasis: 'per_gram',
          makingChargeRatePaise: 1000,
          wastagePctX10000: 10000,
          discountPaise: 5300,
          invoiceType: InvoiceType.gst,
          taxMode: TaxMode.cgstSgst,
          gstRatePctX10000: 30000, // 3%
        );
        expect(gstLine.silverValuePaise, 1530000);
        expect(gstLine.makingChargePaise, 100000);
        expect(gstLine.wastageValuePaise, 15300);
        expect(gstLine.taxableValuePaise, 1640000);
        expect(
          gstLine.cgstPaise + gstLine.sgstPaise,
          49200,
        ); // 3% of 16,400 = 492
        expect(gstLine.igstPaise, 0);
        expect(gstLine.lineTotalPaise, 1689200);

        // Odd-paisa CGST+SGST split invariant: cgst + sgst == totalTax.
        final oddTax = InvoiceCalculator.calculateTaxSplit(
          taxableAmountPaise: 3350, // 3% = 100.5 -> 101 paise
          invoiceType: InvoiceType.gst,
          taxMode: TaxMode.cgstSgst,
          gstRatePctX10000: 30000,
        );
        expect(oddTax.cgstPaise, 50);
        expect(oddTax.sgstPaise, 51);
        expect(oddTax.cgstPaise + oddTax.sgstPaise, 101);

        // IGST mode
        final igstTax = InvoiceCalculator.calculateTaxSplit(
          taxableAmountPaise: 100000,
          invoiceType: InvoiceType.gst,
          taxMode: TaxMode.igst,
          gstRatePctX10000: 30000,
        );
        expect(igstTax.igstPaise, 3000);
        expect(igstTax.cgstPaise, 0);
        expect(igstTax.sgstPaise, 0);

        // Non-GST invoice charges zero GST.
        final nonGstTax = InvoiceCalculator.calculateTaxSplit(
          taxableAmountPaise: 100000,
          invoiceType: InvoiceType.nonGst,
          taxMode: TaxMode.cgstSgst,
          gstRatePctX10000: 30000,
        );
        expect(
          nonGstTax.cgstPaise + nonGstTax.sgstPaise + nonGstTax.igstPaise,
          0,
        );

        expect(
          formatInrInWords(13597500),
          'Rupees One Lakh Thirty Five Thousand Nine Hundred Seventy Five Only',
        );
      },
    );
  });

  group('Billing, Partial Invoicing & Immutable Snapshots', () {
    test(
      'supports partial invoicing, blocks overbilling, freezes snapshot, enforces triggers',
      () async {
        final elig = await billingRepo.getOrderEligibility(
          businessId: bizA.business.id,
          orderId: confirmedOrderA.id,
        );
        final ringLine = elig.firstWhere((e) => e.productId == ringA.id);

        // Partial invoice: 40 g / 4 pcs of 100 g / 10 pcs.
        final draft1 = await billingRepo.createDraftInvoice(
          businessId: bizA.business.id,
          actorRole: BusinessRole.owner,
          input: CreateInvoiceInput(
            orderId: confirmedOrderA.id,
            invoiceType: InvoiceType.gst,
            taxMode: TaxMode.cgstSgst,
            placeOfSupply: 'Rajasthan',
            invoiceDate: DateTime.utc(2026, 12, 22),
            paymentTermsDays: 15,
            lines: [
              CreateInvoiceLineInput(
                orderItemId: ringLine.orderItemId,
                productId: ringA.id,
                quantity: 4,
                grossWeightMg: 40000,
                touchX100: 92500,
                pricingBasis: ProductRateBasis.perGram,
                gstRatePctX10000: 30000,
              ),
            ],
          ),
        );
        expect(draft1.status, InvoiceStatus.draft);
        expect(draft1.invoiceNumber, startsWith('DRAFT-'));

        // Finalize assigns sequential number and posts ledger debit.
        final inv1 = await billingRepo.finalizeInvoice(
          businessId: bizA.business.id,
          invoiceId: draft1.id,
          deviceCode: 'W1',
          invoicePrefix: 'INV',
          includeFiscalYear: true,
        );
        expect(inv1.invoiceNumber, 'INV-2627-W1-0001');
        expect(inv1.status, InvoiceStatus.finalized);
        expect(inv1.documentSnapshotJson, isNotNull);

        // Duplicate finalization rejected.
        await expectLater(
          () => billingRepo.finalizeInvoice(
            businessId: bizA.business.id,
            invoiceId: inv1.id,
            deviceCode: 'W1',
            invoicePrefix: 'INV',
            includeFiscalYear: true,
          ),
          throwsStateError,
        );

        // Overbilling (70 g when only 60 g remains) is blocked.
        await expectLater(
          () => billingRepo.createDraftInvoice(
            businessId: bizA.business.id,
            actorRole: BusinessRole.owner,
            input: CreateInvoiceInput(
              orderId: confirmedOrderA.id,
              invoiceType: InvoiceType.nonGst,
              taxMode: TaxMode.none,
              invoiceDate: DateTime.utc(2026, 12, 22),
              paymentTermsDays: 0,
              lines: [
                CreateInvoiceLineInput(
                  orderItemId: ringLine.orderItemId,
                  productId: ringA.id,
                  quantity: 6,
                  grossWeightMg: 70000,
                  pricingBasis: ProductRateBasis.perGram,
                ),
              ],
            ),
          ),
          throwsStateError,
        );

        // Mutating customer name later MUST NOT alter frozen invoice snapshot.
        await customerRepo.updateCustomer(
          businessId: bizA.business.id,
          customerId: custA.id,
          input: const CustomerInput(
            name: 'Renamed Customer Ltd',
            phone: '9829012345',
            gstin: '08ZZZZZ9999Z1Z1',
          ),
        );
        final reloaded = await billingRepo.getInvoiceById(
          businessId: bizA.business.id,
          invoiceId: inv1.id,
        );
        expect(reloaded!.customerNameSnapshot, 'Jodhpur Jewellers');
        expect(reloaded.customerGstinSnapshot, '08AABCU9603R1ZM');

        // SQLite triggers block delete and business-column edits on finalized invoice.
        await expectLater(
          () => appDb.db.delete(
            'invoices',
            where: 'id = ?',
            whereArgs: [inv1.id],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          () => appDb.db.update(
            'invoices',
            {'grand_total_paise': 999},
            where: 'id = ?',
            whereArgs: [inv1.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Sync metadata updates remain allowed.
        final syncedCount = await appDb.db.update(
          'invoices',
          {
            'sync_status': 'synced',
            'server_updated_at': '2026-12-22T12:00:00Z',
          },
          where: 'id = ?',
          whereArgs: [inv1.id],
        );
        expect(syncedCount, 1);

        // GST invoice blocked for business without GSTIN.
        await expectLater(
          () => billingRepo.createDraftInvoice(
            businessId: bizB.business.id,
            actorRole: BusinessRole.owner,
            input: CreateInvoiceInput(
              orderId: confirmedOrderA.id,
              invoiceType: InvoiceType.gst,
              taxMode: TaxMode.cgstSgst,
              invoiceDate: DateTime.utc(2026, 12, 22),
              paymentTermsDays: 0,
              lines: [
                CreateInvoiceLineInput(
                  productId: ringA.id,
                  quantity: 1,
                  grossWeightMg: 1000,
                  pricingBasis: ProductRateBasis.perGram,
                ),
              ],
            ),
          ),
          throwsStateError,
        );
      },
    );
  });

  group('CRITICAL Ledger, Payments & Credit Note Regression', () {
    test(
      'Opening ₹15,000 + Invoice ₹3,000 - Payment ₹2,000 = ₹16,000 (NO double deduction)',
      () async {
        final cust = await customerRepo.createCustomer(
          businessId: bizA.business.id,
          input: const CustomerInput(
            name: 'Marwar Silver Mart',
            phone: '9829099999',
            openingBalancePaise: 1500000, // ₹15,000.00 Dr
          ),
        );

        final now = DateTime.utc(2026, 12, 22, 11, 0);
        final rate = await rateRepo.getCurrentRate(bizA.business.id);
        final order = await orderRepo.createOrder(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          confirmImmediately: true,
          input: OrderInput(
            customerId: cust.id,
            orderDate: now,
            ratePolicy: OrderRatePolicy.atOrderConfirmation,
            silverRateId: rate!.id,
            baseRatePaisePerKg: rate.baseRatePaisePerKg,
            markupPctX10000: rate.markupPctX10000,
            rateSource: rate.source,
            rateEffectiveAt: now,
            roundingMode: RoundingMode.halfUp,
            items: [
              OrderLineInput(
                productId: coinA.id,
                quantity: 1,
                grossWeightMg: 10000,
                pricingBasis: ProductRateBasis.perPiece,
                unitPricePaise: 300000, // ₹3,000.00
              ),
            ],
          ),
        );

        // Non-GST invoice for ₹3,000.00
        var inv = await billingRepo.createDraftInvoice(
          businessId: bizA.business.id,
          actorRole: BusinessRole.owner,
          input: CreateInvoiceInput(
            orderId: order.id,
            invoiceType: InvoiceType.nonGst,
            taxMode: TaxMode.none,
            invoiceDate: now,
            paymentTermsDays: 7,
            lines: [
              CreateInvoiceLineInput(
                orderItemId: order.items.single.id,
                productId: coinA.id,
                quantity: 1,
                grossWeightMg: 10000,
                pricingBasis: ProductRateBasis.perPiece,
                unitPricePaise: 300000,
              ),
            ],
          ),
        );
        inv = await billingRepo.finalizeInvoice(
          businessId: bizA.business.id,
          invoiceId: inv.id,
          deviceCode: 'W1',
          invoicePrefix: 'INV',
          includeFiscalYear: true,
        );
        expect(inv.grandTotalPaise, 300000);

        // Receive ₹2,000.00 payment and allocate it directly to this ₹3,000 invoice.
        final pay = await paymentRepo.recordPayment(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          input: CreatePaymentInput(
            customerId: cust.id,
            paymentDate: now,
            amountPaise: 200000, // ₹2,000.00
            method: PaymentMethod.upi,
            referenceNumber: 'UPI-123',
            allocations: [
              PaymentAllocationInput(invoiceId: inv.id, amountPaise: 200000),
            ],
          ),
        );
        expect(pay.paymentNumber, 'PAY-2627-W1-0001');

        // CRITICAL CHECK: Overall balance MUST be ₹15,000 + ₹3,000 - ₹2,000 = ₹16,000 (NOT ₹14,000!)
        final bal = await customerRepo.computeOutstandingPaise(
          businessId: bizA.business.id,
          customerId: cust.id,
        );
        expect(bal, 1600000);

        final dues = (await paymentRepo.listCustomerDues(
          businessId: bizA.business.id,
        )).singleWhere((d) => d.customerId == cust.id);
        expect(dues.outstandingPaise, 1600000);
        expect(dues.dueStatus, CustomerDueStatus.due);

        final invAfterPay = await billingRepo.getInvoiceById(
          businessId: bizA.business.id,
          invoiceId: inv.id,
        );
        expect(invAfterPay!.status, InvoiceStatus.partiallyPaid);
        expect(invAfterPay.balanceDuePaise, 100000); // ₹1,000 due on invoice

        // Over-allocation blocked.
        await expectLater(
          () => paymentRepo.recordPayment(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            input: CreatePaymentInput(
              customerId: cust.id,
              paymentDate: now,
              amountPaise: 50000,
              method: PaymentMethod.cash,
              allocations: [
                PaymentAllocationInput(invoiceId: inv.id, amountPaise: 60000),
              ],
            ),
          ),
          throwsStateError,
        );

        // Credit Note ₹500 (financial only — must NOT touch stock_movements).
        final stockBefore = (await appDb.db.query('stock_movements')).length;
        final cn = await billingRepo.issueCreditNote(
          businessId: bizA.business.id,
          deviceCode: 'W1',
          includeFiscalYear: true,
          actorRole: BusinessRole.owner,
          input: CreateCreditNoteInput(
            invoiceId: inv.id,
            creditDate: now,
            reason: 'Weight adjustment',
            lines: const [
              CreateCreditNoteLineInput(
                description: 'Rate difference credit',
                taxableAmountPaise: 50000,
              ),
            ],
          ),
        );
        expect(cn.creditNoteNumber, 'CN-2627-W1-0001');
        expect((await appDb.db.query('stock_movements')).length, stockBefore);
        expect(
          await customerRepo.computeOutstandingPaise(
            businessId: bizA.business.id,
            customerId: cust.id,
          ),
          1550000, // ₹16,000 - ₹500 = ₹15,500
        );

        // Excess credit note rejected.
        await expectLater(
          () => billingRepo.issueCreditNote(
            businessId: bizA.business.id,
            deviceCode: 'W1',
            includeFiscalYear: true,
            actorRole: BusinessRole.owner,
            input: CreateCreditNoteInput(
              invoiceId: inv.id,
              creditDate: now,
              reason: 'Too large',
              lines: const [
                CreateCreditNoteLineInput(
                  description: 'Excess',
                  taxableAmountPaise: 300000,
                ),
              ],
            ),
          ),
          throwsStateError,
        );

        // Reverse payment -> restores balance by +₹2,000 (₹15,500 + ₹2,000 = ₹17,500).
        await paymentRepo.reversePayment(
          businessId: bizA.business.id,
          paymentId: pay.id,
          reason: 'UPI failed',
        );
        expect(
          await customerRepo.computeOutstandingPaise(
            businessId: bizA.business.id,
            customerId: cust.id,
          ),
          1750000,
        );

        // Payment delete trigger blocks deletion.
        await expectLater(
          () =>
              appDb.db.delete('payments', where: 'id = ?', whereArgs: [pay.id]),
          throwsA(isA<DatabaseException>()),
        );

        // Cross-business isolation.
        expect(
          await billingRepo.listInvoices(businessId: bizB.business.id),
          isEmpty,
        );
        expect(
          await paymentRepo.listPayments(businessId: bizB.business.id),
          isEmpty,
        );
      },
    );
  });

  group('Invoice PDF generation', () {
    test('generates valid GST, Non-GST, and multi-page PDF bytes', () async {
      final elig = await billingRepo.getOrderEligibility(
        businessId: bizA.business.id,
        orderId: confirmedOrderA.id,
      );
      final draftGst = await billingRepo.createDraftInvoice(
        businessId: bizA.business.id,
        actorRole: BusinessRole.owner,
        input: CreateInvoiceInput(
          orderId: confirmedOrderA.id,
          invoiceType: InvoiceType.gst,
          taxMode: TaxMode.cgstSgst,
          placeOfSupply: 'Rajasthan',
          invoiceDate: DateTime.utc(2026, 12, 22),
          paymentTermsDays: 10,
          lines: [
            CreateInvoiceLineInput(
              orderItemId: elig.first.orderItemId,
              productId: elig.first.productId,
              quantity: 2,
              grossWeightMg: 20000,
              touchX100: 92500,
              pricingBasis: ProductRateBasis.perGram,
              gstRatePctX10000: 30000,
            ),
          ],
        ),
      );
      final gstInv = await billingRepo.finalizeInvoice(
        businessId: bizA.business.id,
        invoiceId: draftGst.id,
        deviceCode: 'W1',
        invoicePrefix: 'INV',
        includeFiscalYear: true,
      );
      final gstBytes = await InvoicePdfService.buildInvoicePdf(gstInv);
      expect(latin1.decode(gstBytes.take(5).toList()), '%PDF-');

      // Multi-page Non-GST invoice test (35 items forces page break cleanly).
      final manyItems = List.generate(
        35,
        (i) => InvoiceItemRecord(
          id: 'item-$i',
          invoiceId: 'inv-mp',
          productId: 'prod-$i',
          productName: 'Silver Ornament Lot #${i + 1}',
          sku: 'SO-${i + 1}',
          quantity: 1,
          grossWeightMg: 10000,
          touchX100: 92500,
          fineWeightMg: 9250,
          pricingBasis: ProductRateBasis.perGram,
          lockedBaseRatePaisePerKg: 15000000,
          markupPctX10000: 20000,
          originalRateMicroInrPerG: 153000000,
          appliedRateMicroInrPerG: 153000000,
          silverValuePaise: 153000,
          makingChargeBasis: 'none',
          makingChargeRatePaise: 0,
          makingChargePaise: 0,
          wastagePctX10000: 0,
          wastageValuePaise: 0,
          discountPaise: 0,
          taxableValuePaise: 153000,
          gstRatePctX10000: 0,
          cgstPaise: 0,
          sgstPaise: 0,
          igstPaise: 0,
          lineTotalPaise: 153000,
        ),
      );
      final mpInv = InvoiceRecord(
        id: 'inv-mp',
        businessId: bizA.business.id,
        invoiceNumber: 'INV-MP-0001',
        customerId: custA.id,
        invoiceType: InvoiceType.nonGst,
        status: InvoiceStatus.finalized,
        taxMode: TaxMode.none,
        invoiceDate: '2026-12-22T00:00:00Z',
        dueDate: '2026-12-29T00:00:00Z',
        paymentTermsDays: 7,
        businessNameSnapshot: 'VP Silver Exports',
        customerNameSnapshot: 'Jodhpur Jewellers',
        roundingMode: RoundingMode.halfUp,
        invoiceTotalRounding: 'none',
        totalQuantity: 35,
        totalGrossWeightMg: 350000,
        totalFineWeightMg: 323750,
        silverSubtotalPaise: 5355000,
        makingChargesTotalPaise: 0,
        wastageTotalPaise: 0,
        discountTotalPaise: 0,
        taxableTotalPaise: 5355000,
        cgstTotalPaise: 0,
        sgstTotalPaise: 0,
        igstTotalPaise: 0,
        taxTotalPaise: 0,
        roundOffPaise: 0,
        grandTotalPaise: 5355000,
        amountInWords: formatInrInWords(5355000),
        items: manyItems,
      );
      final mpBytes = await InvoicePdfService.buildInvoicePdf(mpInv);
      expect(latin1.decode(mpBytes.take(5).toList()), '%PDF-');
      expect(mpBytes.length, greaterThan(gstBytes.length));
    });
  });
}
