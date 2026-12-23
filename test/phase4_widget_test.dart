import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/app/app.dart';
import 'package:vp_silver_wholesale/core/providers/core_providers.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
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
import 'package:vp_silver_wholesale/features/products/application/product_providers.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_repository.dart';
import 'package:vp_silver_wholesale/features/silver_rates/application/silver_rate_providers.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_repository.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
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

class _FakeInventoryRepo implements InventoryRepository {
  final _items = const [
    StockItemBalance(
      id: 'stk-1',
      businessId: 'biz-1',
      stockBucket: StockBucket.rawSilver,
      itemCode: 'RAW-925',
      itemName: 'Silver Granules 925',
      defaultTouchX100: 92500,
      availableQty: 1,
      availableGrossMg: 1000000,
      availableFineMg: 925000,
      isActive: true,
    ),
  ];

  @override
  Future<StockItemBalance> createStockItem({
    required String businessId,
    required CreateStockItemInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => _items.first;

  @override
  Future<StockItemBalance?> getItemBalance({
    required String businessId,
    required String stockItemId,
  }) async => _items.first;

  @override
  Future<List<StockItemBalance>> listBalances({
    required String businessId,
    StockBucket? bucketFilter,
    String searchQuery = '',
    bool onlyLowStock = false,
    bool onlyOutOfStock = false,
  }) async => _items;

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

class _FakeMfgRepo implements ManufacturingRepository {
  final _batch = const ProductionBatch(
    id: 'bat-1',
    businessId: 'biz-1',
    batchNumber: 'BAT-2627-W1-0001',
    productId: 'prod-1',
    productName: 'Silver Ring 925',
    plannedQty: 100,
    plannedGrossWeightMg: 970000,
    plannedTouchX100: 95000,
    productionDate: '2026-12-22T10:00:00Z',
    status: BatchStatus.inProgress,
    reconciliationBasis: ReconciliationBasis.fineWeight,
    totalInputGrossMg: 1000000,
    totalInputFineMg: 925000,
    totalOutputGrossMg: 970000,
    totalOutputFineMg: 921500,
    recoverableScrapGrossMg: 3000,
    recoverableScrapFineMg: 2700,
    processLossGrossMg: 0,
    processLossFineMg: 0,
    otherAdjustmentGrossMg: 0,
    otherAdjustmentFineMg: 0,
    unexplainedGrossDiffMg: 27000,
    unexplainedFineDiffMg: 800,
  );

  @override
  Future<ProductionBatch> addInput({
    required String businessId,
    required String batchId,
    required AddBatchInputParams input,
    String? actorProfileId,
    String? deviceId,
  }) async => _batch;
  @override
  Future<ProductionBatch> addOutput({
    required String businessId,
    required String batchId,
    required AddBatchOutputParams output,
    String? actorProfileId,
    String? deviceId,
  }) async => _batch;
  @override
  Future<ProductionBatch> cancelBatch({
    required String businessId,
    required String batchId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  }) async => _batch;
  @override
  Future<ProductionBatch> completeBatch({
    required String businessId,
    required String batchId,
    required BusinessRole actorRole,
    bool allowOwnerNegativeOverride = false,
    String? overrideReason,
    String? actorProfileId,
    String? deviceId,
  }) async => _batch;
  @override
  Future<ProductionBatch> createBatch({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateBatchInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => _batch;
  @override
  Future<ProductionBatch?> getBatchById({
    required String businessId,
    required String batchId,
  }) async => _batch;
  @override
  Future<ManufacturingDashboardSummary> getSummary(String businessId) async =>
      const ManufacturingDashboardSummary(
        totalBatches: 1,
        plannedBatches: 0,
        inProgressBatches: 1,
        completedBatches: 0,
        cancelledBatches: 0,
        totalRawConsumedFineMg: 925000,
        totalFinishedGrossMg: 970000,
        totalRecoverableScrapFineMg: 2700,
      );
  @override
  Future<List<ProductionBatch>> listBatches({
    required String businessId,
    String searchQuery = '',
    BatchStatus? statusFilter,
  }) async => [_batch];
  @override
  Future<ProductionBatch> startBatch({
    required String businessId,
    required String batchId,
    String? actorProfileId,
    String? deviceId,
  }) async => _batch;
  @override
  Future<ProductionBatch> updateReconciliation({
    required String businessId,
    required String batchId,
    required ReconciliationClassification classification,
    String? actorProfileId,
    String? deviceId,
  }) async => _batch;
}

class _FakePackingRepo implements PackingRepository {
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
  ) async => const [
    PackableOutputSummary(
      outputId: 'out-1',
      batchId: 'bat-1',
      batchNumber: 'BAT-2627-W1-0001',
      productId: 'prod-1',
      productName: 'Silver Ring 925',
      manufacturedQty: 100,
      packedQty: 60,
      manufacturedWeightMg: 970000,
      packedWeightMg: 582000,
    ),
  ];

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
    inventoryRepositoryProvider.overrideWithValue(_FakeInventoryRepo()),
    manufacturingRepositoryProvider.overrideWithValue(_FakeMfgRepo()),
    packingRepositoryProvider.overrideWithValue(_FakePackingRepo()),
    silverRateRepositoryProvider.overrideWithValue(_EmptyRateRepo()),
    orderRepositoryProvider.overrideWithValue(_EmptyOrderRepo()),
    customerRepositoryProvider.overrideWithValue(_EmptyCustomerRepo()),
    productRepositoryProvider.overrideWithValue(_EmptyProductRepo()),
    auditRepositoryProvider.overrideWithValue(_EmptyAuditRepo()),
  ];

  testWidgets('Manufacturing, Inventory, Packing render cleanly on Windows', (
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

    final mfgNav = find.text('Manufacturing');
    await tester.scrollUntilVisible(
      mfgNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(mfgNav);
    await tester.pumpAndSettle();
    expect(find.text('BAT-2627-W1-0001'), findsOneWidget);

    await tester.tap(find.text('BAT-2627-W1-0001'));
    await tester.pumpAndSettle();
    expect(find.text('Unexplained Difference'), findsOneWidget);
    expect(find.text('Fine: 0.8 g'), findsOneWidget);
    expect(find.text('Classify'), findsOneWidget);

    final invNav = find.text('Inventory');
    await tester.scrollUntilVisible(
      invNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(invNav);
    await tester.pumpAndSettle();
    expect(find.text('Silver Granules 925'), findsOneWidget);

    final packNav = find.text('Packing');
    await tester.scrollUntilVisible(
      packNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(packNav);
    await tester.pumpAndSettle();
    expect(find.text('BAT-2627-W1-0001 • Silver Ring 925'), findsOneWidget);
    expect(find.text('Pack'), findsOneWidget);
  });

  testWidgets('Phase 4 screens render without overflow on Android width', (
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

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    final mfgNav = find.text('Manufacturing');
    await tester.scrollUntilVisible(
      mfgNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(mfgNav);
    await tester.pumpAndSettle();
    expect(find.text('BAT-2627-W1-0001 • Silver Ring 925'), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    final invNav = find.text('Inventory');
    await tester.scrollUntilVisible(
      invNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(invNav);
    await tester.pumpAndSettle();
    expect(find.text('Silver Granules 925'), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    final packNav = find.text('Packing');
    await tester.scrollUntilVisible(
      packNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(packNav);
    await tester.pumpAndSettle();
    expect(find.text('Pack'), findsOneWidget);
  });
}
