import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/app/app.dart';
import 'package:vp_silver_wholesale/core/providers/core_providers.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/features/billing/application/billing_providers.dart';
import 'package:vp_silver_wholesale/features/billing/domain/billing_models.dart';
import 'package:vp_silver_wholesale/features/billing/domain/billing_repository.dart';
import 'package:vp_silver_wholesale/features/customers/application/customer_providers.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_repository.dart';
import 'package:vp_silver_wholesale/features/inventory/application/inventory_providers.dart';
import 'package:vp_silver_wholesale/features/inventory/domain/inventory_models.dart';
import 'package:vp_silver_wholesale/features/inventory/domain/inventory_repository.dart';
import 'package:vp_silver_wholesale/features/manufacturing/application/manufacturing_providers.dart';
import 'package:vp_silver_wholesale/features/manufacturing/domain/manufacturing_models.dart';
import 'package:vp_silver_wholesale/features/manufacturing/domain/manufacturing_repository.dart';
import 'package:vp_silver_wholesale/features/orders/application/order_providers.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_models.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_repository.dart';
import 'package:vp_silver_wholesale/features/packing/application/packing_providers.dart';
import 'package:vp_silver_wholesale/features/packing/domain/packing_models.dart';
import 'package:vp_silver_wholesale/features/packing/domain/packing_repository.dart';
import 'package:vp_silver_wholesale/features/payments/application/payment_providers.dart';
import 'package:vp_silver_wholesale/features/payments/domain/payment_models.dart';
import 'package:vp_silver_wholesale/features/payments/domain/payment_repository.dart';
import 'package:vp_silver_wholesale/features/products/application/product_providers.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_repository.dart';
import 'package:vp_silver_wholesale/features/silver_rates/application/silver_rate_providers.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_repository.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/models/precision_values.dart';
import 'package:vp_silver_wholesale/shared/repositories/audit_repository.dart';
import 'package:vp_silver_wholesale/shared/repositories/business_repository.dart';

class _FakeBizRepo implements BusinessRepository {
  _FakeBizRepo(this.active);
  final ActiveBusinessSummary active;
  @override
  Future<int> countPendingOutbox(String businessId) async => 0;
  @override
  Future<ActiveBusinessSummary> createLocalBusinessWithOwner(
    CreateBusinessInput input,
  ) async => active;
  @override
  Future<RegisteredDevice?> getCurrentDevice(String businessId) async =>
      active.device;
  @override
  Future<BusinessSettings?> getSettings(String businessId) async =>
      active.settings;
  @override
  Future<List<Business>> listBusinesses() async => [active.business];
  @override
  Future<ActiveBusinessSummary?> loadActiveBusiness() async => active;
  @override
  Future<ActiveBusinessSummary> switchActiveBusiness(String businessId) async =>
      active;
  @override
  Future<ActiveBusinessSummary> updateBusinessAndSettings({
    required String businessId,
    required String profileId,
    required UpdateBusinessSettingsInput input,
    String? deviceId,
  }) async => active;
}

class _FakeBillingRepo implements BillingRepository {
  final _inv = const InvoiceRecord(
    id: 'inv-1',
    businessId: 'biz-1',
    invoiceNumber: 'INV-2627-W1-0001',
    customerId: 'c-1',
    invoiceType: InvoiceType.gst,
    status: InvoiceStatus.partiallyPaid,
    taxMode: TaxMode.cgstSgst,
    invoiceDate: '2026-12-22T00:00:00Z',
    dueDate: '2026-12-29T00:00:00Z',
    paymentTermsDays: 7,
    businessNameSnapshot: 'Shree Silver House',
    customerNameSnapshot: 'Jodhpur Jewellers',
    roundingMode: RoundingMode.halfUp,
    invoiceTotalRounding: 'none',
    totalQuantity: 10,
    totalGrossWeightMg: 100000,
    totalFineWeightMg: 92500,
    silverSubtotalPaise: 1530000,
    makingChargesTotalPaise: 0,
    wastageTotalPaise: 0,
    discountTotalPaise: 0,
    taxableTotalPaise: 1530000,
    cgstTotalPaise: 22950,
    sgstTotalPaise: 22950,
    igstTotalPaise: 0,
    taxTotalPaise: 45900,
    roundOffPaise: 0,
    grandTotalPaise: 1575900,
    amountInWords: 'Rupees Fifteen Thousand Seven Hundred Fifty Nine Only',
    paidAmountPaise: 1000000,
  );

  @override
  Future<InvoiceRecord> cancelInvoice({
    required String businessId,
    required String invoiceId,
    required String reason,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async => _inv;
  @override
  Future<InvoiceRecord> createDraftInvoice({
    required String businessId,
    required CreateInvoiceInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async => _inv;
  @override
  Future<InvoiceRecord> finalizeInvoice({
    required String businessId,
    required String invoiceId,
    required String deviceCode,
    required String invoicePrefix,
    required bool includeFiscalYear,
    String? actorProfileId,
    String? deviceId,
  }) async => _inv;
  @override
  Future<InvoiceRecord?> getInvoiceById({
    required String businessId,
    required String invoiceId,
  }) async => _inv;
  @override
  Future<List<OrderItemEligibility>> getOrderEligibility({
    required String businessId,
    required String orderId,
  }) async => const [];
  @override
  Future<BillingDashboardSummary> getSummary(String businessId) async =>
      const BillingDashboardSummary(
        totalInvoices: 1,
        todayInvoices: 1,
        draftInvoices: 0,
        overdueInvoices: 0,
        totalInvoicedPaise: 1575900,
        totalCollectedPaise: 1000000,
        outstandingPaise: 575900,
      );
  @override
  Future<CreditNoteRecord> issueCreditNote({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateCreditNoteInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<List<InvoiceRecord>> listInvoices({
    required String businessId,
    String searchQuery = '',
    InvoiceType? typeFilter,
    InvoiceStatus? statusFilter,
    String? customerId,
    DateTime? fromDate,
    DateTime? toDate,
  }) async => [_inv];
  @override
  Future<void> refreshInvoiceStatuses(String businessId) async {}
}

class _FakePaymentRepo implements PaymentRepository {
  @override
  Future<void> allocateAdvance({
    required String businessId,
    required String paymentId,
    required String invoiceId,
    required int amountPaise,
    String? actorProfileId,
    String? deviceId,
  }) async {}
  @override
  Future<List<CustomerDueSummary>> listCustomerDues({
    required String businessId,
    String searchQuery = '',
    CustomerDueStatus? statusFilter,
  }) async => const [
    CustomerDueSummary(
      customerId: 'c-1',
      customerName: 'Jodhpur Jewellers',
      phone: '9829012345',
      creditLimitPaise: 5000000,
      totalBilledPaise: 300000,
      totalCollectedPaise: 200000,
      outstandingPaise: 1600000,
      overduePaise: 0,
    ),
  ];
  @override
  Future<List<PaymentRecord>> listPayments({
    required String businessId,
    String? customerId,
    String searchQuery = '',
  }) async => const [
    PaymentRecord(
      id: 'pay-1',
      businessId: 'biz-1',
      paymentNumber: 'PAY-2627-W1-0001',
      customerId: 'c-1',
      customerName: 'Jodhpur Jewellers',
      paymentDate: '2026-12-22T00:00:00Z',
      amountPaise: 1000000,
      allocatedAmountPaise: 1000000,
      method: PaymentMethod.upi,
      status: PaymentStatus.posted,
    ),
  ];
  @override
  Future<PaymentRecord> recordPayment({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreatePaymentInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<PaymentRecord> reversePayment({
    required String businessId,
    required String paymentId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
}

class _EmptyRateRepo implements SilverRateRepository {
  @override
  Future<SilverRateRecord> addRate({
    required String businessId,
    required CreateSilverRateInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<SilverRateRecord?> getCurrentRate(String businessId) async => null;
  @override
  Future<SilverRateDashboardSummary> getDashboardSummary({
    required String businessId,
    required int staleThresholdHours,
    DateTime? now,
  }) async => const SilverRateDashboardSummary(
    currentRate: null,
    previousRate: null,
    freshness: RateFreshnessStatus.unavailable,
  );
  @override
  Future<List<SilverRateRecord>> listHistory({
    required String businessId,
    String? sourceQuery,
    DateTime? fromDate,
    DateTime? toDate,
  }) async => const [];
}

class _EmptyOrderRepo implements OrderRepository {
  @override
  Future<WholesaleOrder> cancelOrder({
    required String businessId,
    required String orderId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<WholesaleOrder> confirmOrder({
    required String businessId,
    required String orderId,
    required String deviceCode,
    required bool includeFiscalYear,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<WholesaleOrder> createOrder({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required OrderInput input,
    required bool confirmImmediately,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<WholesaleOrder?> getOrderById({
    required String businessId,
    required String orderId,
  }) async => null;
  @override
  Future<List<WholesaleOrder>> listOrders({
    required String businessId,
    String searchQuery = '',
    OrderStatusFilter statusFilter = OrderStatusFilter.all,
    OrderSortOption sortOption = OrderSortOption.dateDesc,
    DateTime? fromDate,
    DateTime? toDate,
  }) async => const [];
  @override
  Future<WholesaleOrder> updateDraftOrder({
    required String businessId,
    required String orderId,
    required OrderInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
}

class _EmptyCustomerRepo implements CustomerRepository {
  @override
  Future<int> computeOutstandingPaise({
    required String businessId,
    required String customerId,
  }) async => 0;
  @override
  Future<Customer> createCustomer({
    required String businessId,
    required CustomerInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<void> deleteIfUnused({
    required String businessId,
    required String customerId,
  }) async {}
  @override
  Future<List<DuplicateCustomerMatch>> findDuplicates({
    required String businessId,
    required String phone,
    String? gstin,
    String? excludeCustomerId,
  }) async => const [];
  @override
  Future<Customer?> getById({
    required String businessId,
    required String customerId,
  }) async => null;
  @override
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    CustomerStatusFilter statusFilter = CustomerStatusFilter.active,
    CustomerSortOption sortOption = CustomerSortOption.nameAsc,
  }) async => const [];
  @override
  Future<List<CustomerLedgerEntry>> listLedgerEntries({
    required String businessId,
    required String customerId,
  }) async => const [];
  @override
  Future<Customer> setCustomerActive({
    required String businessId,
    required String customerId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<Customer> updateCustomer({
    required String businessId,
    required String customerId,
    required CustomerInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
}

class _EmptyProductRepo implements ProductRepository {
  @override
  Future<ProductCategory> createCategory({
    required String businessId,
    required ProductCategoryInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<Product> createProduct({
    required String businessId,
    required ProductInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<void> deleteCategoryIfUnused({
    required String businessId,
    required String categoryId,
  }) async {}
  @override
  Future<void> deleteProductIfUnused({
    required String businessId,
    required String productId,
  }) async {}
  @override
  Future<Product?> getProductById({
    required String businessId,
    required String productId,
  }) async => null;
  @override
  Future<List<ProductCategory>> listCategories({
    required String businessId,
    bool includeInactive = true,
  }) async => const [];
  @override
  Future<List<Product>> listProducts({
    required String businessId,
    String searchQuery = '',
    String? categoryId,
    ProductStatusFilter statusFilter = ProductStatusFilter.active,
    ProductSortOption sortOption = ProductSortOption.nameAsc,
  }) async => const [];
  @override
  Future<ProductCategory> setCategoryActive({
    required String businessId,
    required String categoryId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<Product> setProductActive({
    required String businessId,
    required String productId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<ProductCategory> updateCategory({
    required String businessId,
    required String categoryId,
    required ProductCategoryInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<Product> updateProduct({
    required String businessId,
    required String productId,
    required ProductInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
}

class _EmptyInvRepo implements InventoryRepository {
  @override
  Future<StockItemBalance> createStockItem({
    required String businessId,
    required CreateStockItemInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<StockItemBalance?> getItemBalance({
    required String businessId,
    required String stockItemId,
  }) async => null;
  @override
  Future<List<StockItemBalance>> listBalances({
    required String businessId,
    StockBucket? bucketFilter,
    String searchQuery = '',
    bool onlyLowStock = false,
    bool onlyOutOfStock = false,
  }) async => const [];
  @override
  Future<List<StockMovementRecord>> listMovements({
    required String businessId,
    required String stockItemId,
  }) async => const [];
  @override
  Future<StockMovementRecord> recordMovement({
    required String businessId,
    required StockAdjustmentInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
}

class _EmptyMfgRepo implements ManufacturingRepository {
  @override
  Future<ProductionBatch> addInput({
    required String businessId,
    required String batchId,
    required AddBatchInputParams input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<ProductionBatch> addOutput({
    required String businessId,
    required String batchId,
    required AddBatchOutputParams output,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<ProductionBatch> cancelBatch({
    required String businessId,
    required String batchId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<ProductionBatch> completeBatch({
    required String businessId,
    required String batchId,
    required BusinessRole actorRole,
    bool allowOwnerNegativeOverride = false,
    String? overrideReason,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<ProductionBatch> createBatch({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateBatchInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<ProductionBatch?> getBatchById({
    required String businessId,
    required String batchId,
  }) async => null;
  @override
  Future<ManufacturingDashboardSummary> getSummary(String businessId) async =>
      const ManufacturingDashboardSummary(
        totalBatches: 0,
        plannedBatches: 0,
        inProgressBatches: 0,
        completedBatches: 0,
        cancelledBatches: 0,
        totalRawConsumedFineMg: 0,
        totalFinishedGrossMg: 0,
        totalRecoverableScrapFineMg: 0,
      );
  @override
  Future<List<ProductionBatch>> listBatches({
    required String businessId,
    String searchQuery = '',
    BatchStatus? statusFilter,
  }) async => const [];
  @override
  Future<ProductionBatch> startBatch({
    required String businessId,
    required String batchId,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<ProductionBatch> updateReconciliation({
    required String businessId,
    required String batchId,
    required ReconciliationClassification classification,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
}

class _EmptyPackRepo implements PackingRepository {
  @override
  Future<PackingRecord> createPackingRecord({
    required String businessId,
    required CreatePackingInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<List<PackableOutputSummary>> listPackableOutputs(
    String businessId,
  ) async => const [];
  @override
  Future<List<PackingRecord>> listPackingRecords({
    required String businessId,
    String? batchId,
  }) async => const [];
  @override
  Future<PackingRecord> updatePackingStatus({
    required String businessId,
    required String packingId,
    required PackingStatus status,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
}

class _EmptyAuditRepo implements AuditRepository {
  @override
  Future<List<AuditLogEntry>> listForBusiness(
    String businessId, {
    int limit = 50,
  }) async => const [];
  @override
  Future<void> record({
    required String businessId,
    String? actorProfileId,
    String? deviceId,
    required String action,
    required String entityType,
    required String entityId,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
    String? reason,
  }) async {}
}

ActiveBusinessSummary _summary() {
  const now = '2026-12-22T00:00:00Z';
  return const ActiveBusinessSummary(
    business: Business(
      id: 'biz-1',
      name: 'Shree Silver House',
      createdAt: now,
      updatedAt: now,
    ),
    profile: UserProfile(
      id: 'prof-1',
      fullName: 'Vrushank',
      createdAt: now,
      updatedAt: now,
    ),
    role: BusinessRole.owner,
    settings: BusinessSettings(
      id: 'set-1',
      businessId: 'biz-1',
      defaultSilverMarkupPctX10000: 20000,
      gstEnabled: true,
      createdAt: now,
      updatedAt: now,
    ),
    device: RegisteredDevice(
      id: 'dev-1',
      businessId: 'biz-1',
      deviceUuid: 'uuid-1',
      deviceCode: 'W1',
      deviceName: 'PC',
      platform: DevicePlatform.windows,
      createdAt: now,
      updatedAt: now,
    ),
  );
}

void main() {
  List<dynamic> overrides() => [
    businessRepositoryProvider.overrideWithValue(_FakeBizRepo(_summary())),
    billingRepositoryProvider.overrideWithValue(_FakeBillingRepo()),
    paymentRepositoryProvider.overrideWithValue(_FakePaymentRepo()),
    silverRateRepositoryProvider.overrideWithValue(_EmptyRateRepo()),
    orderRepositoryProvider.overrideWithValue(_EmptyOrderRepo()),
    customerRepositoryProvider.overrideWithValue(_EmptyCustomerRepo()),
    productRepositoryProvider.overrideWithValue(_EmptyProductRepo()),
    inventoryRepositoryProvider.overrideWithValue(_EmptyInvRepo()),
    manufacturingRepositoryProvider.overrideWithValue(_EmptyMfgRepo()),
    packingRepositoryProvider.overrideWithValue(_EmptyPackRepo()),
    auditRepositoryProvider.overrideWithValue(_EmptyAuditRepo()),
  ];

  testWidgets('Billing, Payments & Customer Dues render cleanly on Windows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides().cast(),
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Billing'));
    await tester.pumpAndSettle();
    expect(find.text('INV-2627-W1-0001'), findsOneWidget);

    // Clicking row on desktop opens the Master-Detail side panel first.
    await tester.tap(find.text('INV-2627-W1-0001'));
    await tester.pumpAndSettle();
    expect(find.text('Open Invoice & PDF'), findsOneWidget);

    await tester.tap(find.text('Open Invoice & PDF'));
    await tester.pumpAndSettle();
    expect(find.text('Print / PDF'), findsOneWidget);
    expect(find.text('Credit Note'), findsOneWidget);

    final duesNav = find.text('Customer Dues');
    await tester.scrollUntilVisible(
      duesNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(duesNav);
    await tester.pumpAndSettle();
    expect(find.text('₹16,000.00'), findsOneWidget);

    final payNav = find.text('Payments');
    await tester.scrollUntilVisible(
      payNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(payNav);
    await tester.pumpAndSettle();
    expect(find.textContaining('PAY-2627-W1-0001'), findsOneWidget);
  });

  testWidgets('Phase 5 screens render without overflow on Android width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides().cast(),
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Billing').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('INV-2627-W1-0001'), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customer Dues'));
    await tester.pumpAndSettle();
    expect(find.text('₹16,000.00'), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Payments'));
    await tester.pumpAndSettle();
    expect(find.textContaining('PAY-2627-W1-0001'), findsOneWidget);
  });
}
