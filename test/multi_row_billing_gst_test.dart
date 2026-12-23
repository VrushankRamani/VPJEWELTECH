import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:silvershop_management/app/app.dart';
import 'package:silvershop_management/core/database/app_database.dart';
import 'package:silvershop_management/core/database/local_mutation_recorder.dart';
import 'package:silvershop_management/core/services/app_clock.dart';
import 'package:silvershop_management/core/services/id_generator.dart';
import 'package:silvershop_management/core/services/pdf_service.dart';
import 'package:silvershop_management/features/billing/application/billing_providers.dart';
import 'package:silvershop_management/features/billing/application/invoice_calculator.dart';
import 'package:silvershop_management/features/billing/data/sqlite_invoice_repository.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/business_setup/data/sqlite_business_repository.dart';
import 'package:silvershop_management/features/customers/application/customer_providers.dart';
import 'package:silvershop_management/features/customers/data/sqlite_customer_repository.dart';
import 'package:silvershop_management/features/fine_silver/application/fine_silver_providers.dart';
import 'package:silvershop_management/features/inventory/data/sqlite_inventory_repository.dart';
import 'package:silvershop_management/features/ledger/application/ledger_providers.dart';
import 'package:silvershop_management/features/orders/application/order_providers.dart';
import 'package:silvershop_management/features/orders/data/sqlite_order_repository.dart';
import 'package:silvershop_management/features/payments/application/payment_providers.dart';
import 'package:silvershop_management/features/products/application/product_providers.dart';
import 'package:silvershop_management/features/products/data/sqlite_product_repository.dart';
import 'package:silvershop_management/features/returns/application/returns_providers.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/features/silver_rates/data/sqlite_silver_rate_repository.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_enums.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/customer.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/fine_silver.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/product.dart';
import 'package:silvershop_management/shared/models/returns.dart';
import 'package:silvershop_management/shared/models/silver_rate.dart';
import 'package:silvershop_management/shared/models/stock_movement.dart';
import 'package:silvershop_management/shared/models/user_profile.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';
import 'package:silvershop_management/shared/repositories/customer_repository.dart';
import 'package:silvershop_management/shared/repositories/product_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _WidgetBizRepo implements BusinessRepository {
  final biz = const Business(
    id: 'biz-w',
    name: 'Test Silver Co',
    createdAt: '2026-12-23T00:00:00Z',
    updatedAt: '2026-12-23T00:00:00Z',
  );
  @override
  Future<List<Business>> listBusinesses() async => [biz];
  @override
  Future<Business?> getBusinessById(String id) async => biz;
  @override
  Future<BusinessSettings?> getSettings(String id) async => BusinessSettings(
    businessId: id,
    enableGst: true,
    gstMode: GstMode.intraState,
    defaultGstBps: 300,
    createdAt: '2026-12-23T00:00:00Z',
    updatedAt: '2026-12-23T00:00:00Z',
  );
  @override
  Future<UserProfile?> getLocalOwnerProfile() async => null;
  @override
  Future<Business> createBusiness(CreateBusinessInput input) async => biz;
  @override
  Future<Business> updateBusiness(
    Business business, {
    String? actorProfileId,
  }) async => business;
  @override
  Future<BusinessSettings> updateSettings(
    BusinessSettings settings, {
    String? actorProfileId,
  }) async => settings;
  @override
  Future<String?> getAppSetting(String key) async => null;
  @override
  Future<void> setAppSetting(String key, String value) async {}
  @override
  Future<String?> getActiveBusinessId() async => biz.id;
  @override
  Future<void> setActiveBusinessId(String businessId) async {}
  @override
  Future<String> getDeviceSeriesCode() async => 'D1';
  @override
  Future<void> setDeviceSeriesCode(String code) async {}
  @override
  Future<SyncHealthSummary> getSyncHealth({String? businessId}) async =>
      const SyncHealthSummary();
  @override
  Future<int> getAuditLogCount(String businessId) async => 1;
}

class _WidgetCustomerRepo implements CustomerRepository {
  final customer = const Customer(
    id: 'cust-w',
    businessId: 'biz-w',
    businessName: 'Rajkot Buyers',
    phone: '9825011111',
    createdAt: '2026-12-23T00:00:00Z',
    updatedAt: '2026-12-23T00:00:00Z',
  );
  @override
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    bool? isActive,
  }) async => [customer];
  @override
  Future<Customer?> getCustomerById({
    required String businessId,
    required String customerId,
  }) async => customer;
  @override
  Future<Customer> createCustomer(
    CustomerInput input, {
    String? actorProfileId,
  }) async => customer;
  @override
  Future<Customer> updateCustomer(
    Customer customer, {
    String? actorProfileId,
  }) async => customer;
  @override
  Future<Customer> setCustomerActive({
    required String businessId,
    required String customerId,
    required bool isActive,
    String? actorProfileId,
  }) async => customer;
  @override
  Future<bool> hasLinkedTransactions({
    required String businessId,
    required String customerId,
  }) async => false;
}

class _WidgetProductRepo implements ProductRepository {
  final ring = const Product(
    id: 'prod-1',
    businessId: 'biz-w',
    name: 'Ring 925',
    sku: 'RNG-925',
    defaultUnit: ProductUnit.piece,
    defaultPieceWeightMg: 100000,
    defaultTouchScaled: 92500,
    weightBasis: WeightBasis.fine,
    defaultRateBasis: RateBasis.perGram,
    createdAt: '2026-12-23T00:00:00Z',
    updatedAt: '2026-12-23T00:00:00Z',
  );
  final coin = const Product(
    id: 'prod-2',
    businessId: 'biz-w',
    name: 'Coin 1000',
    sku: 'CON-1000',
    defaultUnit: ProductUnit.piece,
    defaultPieceWeightMg: 50000,
    defaultTouchScaled: 100000,
    weightBasis: WeightBasis.fine,
    defaultRateBasis: RateBasis.perGram,
    createdAt: '2026-12-23T00:00:00Z',
    updatedAt: '2026-12-23T00:00:00Z',
  );
  @override
  Future<List<ProductCategory>> listCategories({
    required String businessId,
    bool? isActive,
  }) async => const [];
  @override
  Future<ProductCategory> createCategory(
    ProductCategoryInput input, {
    String? actorProfileId,
  }) => throw UnimplementedError();
  @override
  Future<ProductCategory> updateCategory(
    ProductCategory category, {
    String? actorProfileId,
  }) => throw UnimplementedError();
  @override
  Future<ProductCategory> setCategoryActive({
    required String businessId,
    required String categoryId,
    required bool isActive,
    String? actorProfileId,
  }) => throw UnimplementedError();
  @override
  Future<List<Product>> listProducts({
    required String businessId,
    String? categoryId,
    String searchQuery = '',
    bool? isActive,
  }) async => [ring, coin];
  @override
  Future<Product?> getProductById({
    required String businessId,
    required String productId,
  }) async => ring;
  @override
  Future<Product> createProduct(
    ProductInput input, {
    String? actorProfileId,
  }) async => ring;
  @override
  Future<Product> updateProduct(
    Product product, {
    String? actorProfileId,
  }) async => product;
  @override
  Future<Product> setProductActive({
    required String businessId,
    required String productId,
    required bool isActive,
    String? actorProfileId,
  }) async => ring;
}

class _WidgetOrderRepo extends Fake implements SqliteOrderRepository {
  @override
  Future<List<CustomerOrder>> listOrders({
    required String businessId,
    String? customerId,
    OrderStatus? status,
    String searchQuery = '',
  }) async => const [];
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Multi-Row Billing & Per-Row GST Calculations', () {
    test(
      'Exact 2-row intra-state GST (3%) case matches spec to the exact paisa',
      () {
        final row1 = InvoiceCalculator.calculateLine(
          quantity: 1,
          grossWeightMg: 100000, // 100 g
          touchScaled: 92500, // 925 touch -> 92.5 g fine
          weightBasis: WeightBasis.fine,
          rateBasis: RateBasis.perGram,
          appliedRateE4PerG: 1500000, // Rs. 150.00/g
          makingChargePaise: 50000, // Rs. 500.00
          wastageChargePaise: 12500, // Rs. 125.00
          otherChargePaise: 0,
          discountPaise: 0,
          isGstInvoice: true,
          gstBps: 300, // 3%
        );
        expect(row1.fineWeightMg, 92500);
        expect(row1.metalValuePaise, 1387500); // Rs. 13,875.00
        expect(row1.taxableValuePaise, 1450000); // Rs. 14,500.00
        expect(row1.gstPaise, 43500); // Rs. 435.00
        expect(row1.lineTotalPaise, 1493500); // Rs. 14,935.00

        final row2 = InvoiceCalculator.calculateLine(
          quantity: 1,
          grossWeightMg: 50000, // 50 g
          touchScaled: 100000, // 1000 touch -> 50 g fine
          weightBasis: WeightBasis.fine,
          rateBasis: RateBasis.perGram,
          appliedRateE4PerG: 1500000, // Rs. 150.00/g
          makingChargePaise: 0,
          wastageChargePaise: 0,
          otherChargePaise: 0,
          discountPaise: 50000, // Rs. 500.00
          isGstInvoice: true,
          gstBps: 300, // 3%
        );
        expect(row2.fineWeightMg, 50000);
        expect(row2.metalValuePaise, 750000); // Rs. 7,500.00
        expect(row2.taxableValuePaise, 700000); // Rs. 7,000.00
        expect(row2.gstPaise, 21000); // Rs. 210.00
        expect(row2.lineTotalPaise, 721000); // Rs. 7,210.00

        final totals = InvoiceCalculator.calculateTotals(
          lines: [row1, row2],
          totalDiscountPaise: row1.discountPaise + row2.discountPaise,
          gstMode: InvoiceGstMode.intraState,
        );
        expect(totals.metalTotalPaise, 2137500);
        expect(totals.makingTotalPaise, 50000);
        expect(totals.wastageOtherTotalPaise, 12500);
        expect(totals.discountPaise, 50000);
        expect(totals.taxableValuePaise, 2150000); // Rs. 21,500.00
        expect(totals.cgstPaise, 32250); // Rs. 322.50
        expect(totals.sgstPaise, 32250); // Rs. 322.50
        expect(totals.igstPaise, 0);
        expect(totals.totalPaise, 2214500); // Rs. 22,145.00
      },
    );

    test(
      'Mixed GST rate rows (3% HSN 7113 + 5% SAC 9988) group cleanly and preserve odd paisa',
      () {
        final jewellery = InvoiceCalculator.calculateLine(
          grossWeightMg: 100000,
          touchScaled: 92500,
          appliedRateE4PerG: 1500000, // metal 13,875.00
          makingChargePaise: 33333, // taxable 14,208.33
          wastageChargePaise: 0,
          otherChargePaise: 0,
          discountPaise: 0,
          isGstInvoice: true,
          gstBps: 300, // 3% -> 426.2499 -> 426.25 (odd paisa!)
        );
        final jobWork = InvoiceCalculator.calculateLine(
          grossWeightMg: 0,
          touchScaled: null,
          appliedRateE4PerG: 0,
          makingChargePaise: 100000, // Rs. 1,000.00
          wastageChargePaise: 0,
          otherChargePaise: 0,
          discountPaise: 0,
          isGstInvoice: true,
          gstBps: 500, // 5% -> Rs. 50.00
        );
        expect(jewellery.gstPaise, 42625);
        expect(jobWork.gstPaise, 5000);

        final totals = InvoiceCalculator.calculateTotals(
          lines: [jewellery, jobWork],
          totalDiscountPaise: 0,
          gstMode: InvoiceGstMode.intraState,
        );
        expect(totals.cgstPaise + totals.sgstPaise, 47625);
        expect((totals.sgstPaise - totals.cgstPaise).abs(), 1);

        final summary = InvoiceCalculator.summarizeGstByHsnAndRate(
          items: [
            InvoiceItem(
              id: 'i1',
              businessId: 'b',
              invoiceId: 'inv',
              productId: 'p1',
              productNameSnapshot: 'Ring 925',
              hsnCode: '7113',
              taxableValuePaise: jewellery.taxableValuePaise,
              gstBps: 300,
              gstPaise: jewellery.gstPaise,
              lineTotalPaise: jewellery.lineTotalPaise,
              rateRuleSnapshotJson: '{}',
              createdAt: '2026-12-23T00:00:00Z',
              updatedAt: '2026-12-23T00:00:00Z',
            ),
            InvoiceItem(
              id: 'i2',
              businessId: 'b',
              invoiceId: 'inv',
              productId: 'p2',
              productNameSnapshot: 'Job Work',
              hsnCode: '9988',
              taxableValuePaise: jobWork.taxableValuePaise,
              gstBps: 500,
              gstPaise: jobWork.gstPaise,
              lineTotalPaise: jobWork.lineTotalPaise,
              rateRuleSnapshotJson: '{}',
              createdAt: '2026-12-23T00:00:00Z',
              updatedAt: '2026-12-23T00:00:00Z',
            ),
          ],
          gstMode: InvoiceGstMode.intraState,
        );

        expect(summary.length, 2);
        expect(summary[0].hsnCode, '7113');
        expect(summary[0].gstBps, 300);
        expect(summary[0].totalGstPaise, 42625);
        expect(summary[0].cgstPaise + summary[0].sgstPaise, 42625);
        expect(summary[1].hsnCode, '9988');
        expect(summary[1].gstBps, 500);
        expect(summary[1].totalGstPaise, 5000);
        expect(summary[1].cgstPaise, 2500);
        expect(summary[1].sgstPaise, 2500);
      },
    );

    test('Inter-state (IGST) and Non-GST modes calculate correctly', () {
      final line = InvoiceCalculator.calculateLine(
        grossWeightMg: 50000,
        touchScaled: 100000,
        appliedRateE4PerG: 1500000,
        makingChargePaise: 0,
        wastageChargePaise: 0,
        otherChargePaise: 0,
        discountPaise: 50000,
        isGstInvoice: true,
        gstBps: 300,
      );
      final interTotals = InvoiceCalculator.calculateTotals(
        lines: [line],
        totalDiscountPaise: 50000,
        gstMode: InvoiceGstMode.interState,
      );
      expect(interTotals.cgstPaise, 0);
      expect(interTotals.sgstPaise, 0);
      expect(interTotals.igstPaise, 21000);
      expect(interTotals.totalPaise, 721000);

      final nonGstLine = InvoiceCalculator.calculateLine(
        grossWeightMg: 50000,
        touchScaled: 100000,
        appliedRateE4PerG: 1500000,
        makingChargePaise: 0,
        wastageChargePaise: 0,
        otherChargePaise: 0,
        discountPaise: 50000,
        isGstInvoice: false,
        gstBps: 300,
      );
      expect(nonGstLine.gstPaise, 0);
      expect(nonGstLine.lineTotalPaise, 700000);
      final nonGstTotals = InvoiceCalculator.calculateTotals(
        lines: [nonGstLine],
        totalDiscountPaise: 50000,
        gstMode: InvoiceGstMode.none,
      );
      expect(nonGstTotals.cgstPaise, 0);
      expect(nonGstTotals.sgstPaise, 0);
      expect(nonGstTotals.igstPaise, 0);
      expect(nonGstTotals.totalPaise, 700000);
    });

    test('Negative taxable value (discount exceeding charges) is rejected', () {
      expect(
        () => InvoiceCalculator.calculateLine(
          grossWeightMg: 10000,
          touchScaled: 100000,
          appliedRateE4PerG: 1000000, // metal Rs. 1,000.00
          makingChargePaise: 0,
          wastageChargePaise: 0,
          otherChargePaise: 0,
          discountPaise: 100001, // Rs. 1,000.01 -> negative!
          isGstInvoice: true,
          gstBps: 300,
        ),
        throwsArgumentError,
      );
      expect(
        () => InvoiceCalculator.calculateLine(
          grossWeightMg: 10000,
          touchScaled: 100000,
          appliedRateE4PerG: 1000000,
          makingChargePaise: 0,
          wastageChargePaise: 0,
          otherChargePaise: 0,
          discountPaise: -100,
          isGstInvoice: true,
          gstBps: 300,
        ),
        throwsArgumentError,
      );
    });

    test(
      'Draft edit preserves weightBasis, issued invoice rejects edits, and multi-row PDFs preserve frozen snapshots',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('silver_mr_');
        addTearDown(() async {
          if (tempDir.existsSync()) await tempDir.delete(recursive: true);
        });
        final db = await AppDatabase.openAtPath(
          p.join(tempDir.path, 'mr.db'),
          enableWal: true,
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
        final custRepo = SqliteCustomerRepository(
          database: db,
          idGenerator: idGen,
          clock: clock,
          mutationRecorder: rec,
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
        final rateRepo = SqliteSilverRateRepository(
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
        );

        final biz = await bizRepo.createBusiness(
          const CreateBusinessInput(
            businessName: 'Brand Silver Works',
            ownerName: 'Priyank',
            address: 'Soni Bazar',
            city: 'Rajkot',
            state: 'Gujarat',
            pinCode: '360001',
            phone: '9800000000',
            gstin: '24AAAAA0000A1Z5',
          ),
        );
        final cust = await custRepo.createCustomer(
          CustomerInput(
            businessId: biz.id,
            businessName: 'Heritage Jewellers',
            phone: '9825011111',
            city: 'Rajkot',
            state: 'Gujarat',
          ),
        );
        final ring = await prodRepo.createProduct(
          ProductInput(
            businessId: biz.id,
            name: 'Ring 925',
            sku: 'RNG-925',
            defaultUnit: ProductUnit.piece,
            defaultPieceWeightMg: 100000,
            defaultTouchScaled: 92500,
            weightBasis: WeightBasis.fine,
          ),
        );
        final coin = await prodRepo.createProduct(
          ProductInput(
            businessId: biz.id,
            name: 'Coin 1000',
            sku: 'CON-1000',
            defaultUnit: ProductUnit.piece,
            defaultPieceWeightMg: 50000,
            defaultTouchScaled: 100000,
            weightBasis: WeightBasis.fine,
          ),
        );

        // Stock enough for 2-row + 18-row invoices
        await invRepo.postMovement(
          PostStockMovementInput(
            businessId: biz.id,
            movementDate: '2026-12-23',
            stockBucket: StockBucket.finishedGoods,
            productId: ring.id,
            movementType: StockMovementType.opening,
            direction: MovementDirection.stockIn,
            quantity: 50,
            weightMg: 5000000,
            touchScaled: 92500,
            notes: 'Opening ring stock',
          ),
        );
        await invRepo.postMovement(
          PostStockMovementInput(
            businessId: biz.id,
            movementDate: '2026-12-23',
            stockBucket: StockBucket.finishedGoods,
            productId: coin.id,
            movementType: StockMovementType.opening,
            direction: MovementDirection.stockIn,
            quantity: 50,
            weightMg: 2500000,
            touchScaled: 100000,
            notes: 'Opening coin stock',
          ),
        );

        // Save draft, then edit it (must keep gross weightBasis in snapshot)
        final draft = await billRepo.createInvoice(
          CreateInvoiceInput(
            businessId: biz.id,
            customerId: cust.id,
            invoiceDate: '2026-12-23',
            isGstInvoice: true,
            gstMode: InvoiceGstMode.intraState,
            issueImmediately: false,
            items: [
              InvoiceItemInput(
                productId: ring.id,
                hsnCode: '7113',
                quantity: 1,
                grossWeightMg: 100000,
                touchScaled: 92500,
                weightBasis: WeightBasis.gross,
                baseRateE4PerG: 1500000,
                appliedRateE4PerG: 1500000,
                gstBps: 300,
              ),
            ],
          ),
        );
        final updatedDraft = await billRepo.updateDraftInvoice(
          invoiceId: draft.id,
          input: CreateInvoiceInput(
            businessId: biz.id,
            customerId: cust.id,
            invoiceDate: '2026-12-23',
            isGstInvoice: true,
            gstMode: InvoiceGstMode.intraState,
            items: [
              InvoiceItemInput(
                productId: ring.id,
                hsnCode: '7113',
                quantity: 1,
                grossWeightMg: 100000,
                touchScaled: 92500,
                weightBasis: WeightBasis.fine,
                baseRateE4PerG: 1500000,
                appliedRateE4PerG: 1500000,
                makingChargePaise: 50000,
                wastageChargePaise: 12500,
                gstBps: 300,
              ),
              InvoiceItemInput(
                productId: coin.id,
                hsnCode: '7118',
                quantity: 1,
                grossWeightMg: 50000,
                touchScaled: 100000,
                weightBasis: WeightBasis.fine,
                baseRateE4PerG: 1500000,
                appliedRateE4PerG: 1500000,
                discountPaise: 50000,
                gstBps: 300,
              ),
            ],
          ),
        );
        expect(updatedDraft.items.length, 2);
        expect(updatedDraft.taxableValuePaise, 2150000);
        expect(updatedDraft.cgstPaise, 32250);
        expect(updatedDraft.sgstPaise, 32250);
        expect(updatedDraft.totalPaise, 2214500);
        final snap =
            jsonDecode(updatedDraft.items.first.rateRuleSnapshotJson)
                as Map<String, Object?>;
        expect(snap['weight_basis'], 'fine');

        // Issue it -> editing must now be rejected (BILL-06)
        final issued = await billRepo.issueDraftInvoice(
          businessId: biz.id,
          invoiceId: updatedDraft.id,
        );
        await expectLater(
          billRepo.updateDraftInvoice(
            invoiceId: issued.id,
            input: CreateInvoiceInput(
              businessId: biz.id,
              customerId: cust.id,
              invoiceDate: '2026-12-23',
              items: [
                InvoiceItemInput(
                  productId: ring.id,
                  quantity: 1,
                  grossWeightMg: 100000,
                  baseRateE4PerG: 1000000,
                  appliedRateE4PerG: 1000000,
                ),
              ],
            ),
          ),
          throwsA(isA<StateError>()),
        );

        // Mutate live customer & silver rate after issuing
        await custRepo.updateCustomer(cust.copyWith(phone: '9999999999'));
        await rateRepo.recordRate(
          RecordSilverRateInput(
            businessId: biz.id,
            baseRatePaisePerKg: 25000000, // Rs. 2,50,000/kg
            overrideReason: 'Post-issue market jump',
          ),
        );

        // Reload snapshot -> must be completely untouched
        final reloaded = await billRepo.getInvoiceById(
          businessId: biz.id,
          invoiceId: issued.id,
        );
        expect(reloaded!.customerSnapshot['phone'], '9825011111');
        expect(reloaded.totalPaise, 2214500);

        const pdfService = PdfService();
        final pdf2Row = await pdfService.buildInvoicePdf(reloaded);
        expect(pdf2Row.length, greaterThan(1500));
        expect(ascii.decode(pdf2Row.sublist(0, 5)), '%PDF-');

        // Multi-page 18-row GST PDF (exercises repeating header & page breaks)
        final manyRowsInv = await billRepo.createInvoice(
          CreateInvoiceInput(
            businessId: biz.id,
            customerId: cust.id,
            invoiceDate: '2026-12-23',
            isGstInvoice: true,
            gstMode: InvoiceGstMode.intraState,
            issueImmediately: true,
            items: [
              for (var i = 0; i < 18; i++)
                InvoiceItemInput(
                  productId: i.isEven ? ring.id : coin.id,
                  hsnCode: i % 3 == 0 ? '9988' : '7113',
                  quantity: 1,
                  grossWeightMg: 50000,
                  touchScaled: i.isEven ? 92500 : 100000,
                  baseRateE4PerG: 1500000,
                  appliedRateE4PerG: 1500000,
                  makingChargePaise: 20000,
                  wastageChargePaise: 5000,
                  discountPaise: 2500,
                  gstBps: i % 3 == 0 ? 500 : 300,
                ),
            ],
          ),
        );
        final pdf18 = await pdfService.buildInvoicePdf(manyRowsInv);
        expect(pdf18.length, greaterThan(2000));
        expect(ascii.decode(pdf18.sublist(0, 5)), '%PDF-');

        // Non-GST PDF check
        final nonGstInv = await billRepo.createInvoice(
          CreateInvoiceInput(
            businessId: biz.id,
            customerId: cust.id,
            invoiceDate: '2026-12-23',
            isGstInvoice: false,
            gstMode: InvoiceGstMode.none,
            issueImmediately: true,
            items: [
              InvoiceItemInput(
                productId: coin.id,
                quantity: 1,
                grossWeightMg: 50000,
                touchScaled: 100000,
                baseRateE4PerG: 1500000,
                appliedRateE4PerG: 1500000,
              ),
            ],
          ),
        );
        final pdfNonGst = await pdfService.buildInvoicePdf(nonGstInv);
        expect(pdfNonGst.length, greaterThan(1000));
        expect(ascii.decode(pdfNonGst.sublist(0, 5)), '%PDF-');
      },
    );
  });

  testWidgets(
    'Multi-row invoice builder adds/removes rows and renders live GST preview on 360x480 phone with zero overflow',
    (tester) async {
      tester.view.physicalSize = const Size(360, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_WidgetBizRepo()),
            customerRepositoryProvider.overrideWithValue(_WidgetCustomerRepo()),
            productRepositoryProvider.overrideWithValue(_WidgetProductRepo()),
            orderRepositoryProvider.overrideWithValue(_WidgetOrderRepo()),
            latestSilverRateProvider.overrideWith(
              (_) async => const SilverRate(
                id: 'r1',
                businessId: 'biz-w',
                sourceType: RateSourceType.manual,
                sourceName: 'Manual entry',
                baseRatePaisePerKg: 15000000,
                baseRateE4PerG: 1500000,
                effectiveSellingE4PerG: 1500000,
                fetchedAt: '2026-12-23T00:00:00Z',
                effectiveDate: '2026-12-23',
                createdAt: '2026-12-23T00:00:00Z',
              ),
            ),
            invoicesListProvider.overrideWith((_) async => const <Invoice>[]),
            salesSummaryProvider.overrideWith(
              (_) async => const SalesSummary(
                todaySalesPaise: 0,
                periodSalesPaise: 0,
                todayBillCount: 0,
                periodBillCount: 0,
              ),
            ),
            customerDuesListProvider.overrideWith(
              (_) async => const <CustomerDueSummary>[],
            ),
            paymentsListProvider.overrideWith((_) async => const <Payment>[]),
            returnsListProvider.overrideWith(
              (_) async => const <ProductReturn>[],
            ),
            fineSilverSummaryProvider.overrideWith(
              (_) async => const FineSilverBalanceSummary(
                totalFineWeightMg: 0,
                totalValuePaise: 0,
                lotCount: 0,
              ),
            ),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Billing').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('New Invoice'));
      await tester.pumpAndSettle();

      expect(find.text('Item Rows (1)'), findsOneWidget);
      expect(find.textContaining('GST:'), findsOneWidget);

      await tester.ensureVisible(find.text('Add Row'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Row'));
      await tester.pumpAndSettle();
      expect(find.text('Item Rows (2)'), findsOneWidget);
      expect(find.text('Row #2'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('Remove row').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove row').first);
      await tester.pumpAndSettle();
      expect(find.text('Item Rows (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
