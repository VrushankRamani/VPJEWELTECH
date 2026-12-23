import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/app/app.dart';
import 'package:vp_silver_wholesale/core/providers/core_providers.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/features/customers/application/customer_providers.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_repository.dart';
import 'package:vp_silver_wholesale/features/orders/application/order_providers.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_models.dart';
import 'package:vp_silver_wholesale/features/orders/domain/order_repository.dart';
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

class _FakeRateRepo implements SilverRateRepository {
  final SilverRateRecord _rate = const SilverRateRecord(
    id: 'rate-1',
    businessId: 'biz-1',
    source: 'Manual Desk',
    entryType: RateEntryType.manual,
    baseRatePaisePerKg: 15000000,
    baseRateMicroInrPerG: 150000000,
    markupPctX10000: 20000,
    sellingRatePaisePerKg: 15300000,
    sellingRateMicroInrPerG: 153000000,
    fineDeductionPctX10000: 20000,
    fineDeductionBasis: FineDeductionBasis.rate,
    fineRatePaisePerKg: 14700000,
    fineRateMicroInrPerG: 147000000,
    roundingMode: RoundingMode.halfUp,
    effectiveAt: '2026-12-22T10:00:00Z',
    fetchedAt: '2026-12-22T10:00:00Z',
    status: 'active',
    createdAt: '2026-12-22T10:00:00Z',
    updatedAt: '2026-12-22T10:00:00Z',
  );

  @override
  Future<SilverRateRecord> addRate({
    required String businessId,
    required CreateSilverRateInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => _rate;

  @override
  Future<SilverRateRecord?> getCurrentRate(String businessId) async => _rate;

  @override
  Future<SilverRateDashboardSummary> getDashboardSummary({
    required String businessId,
    required int staleThresholdHours,
    DateTime? now,
  }) async => SilverRateDashboardSummary(
    currentRate: _rate,
    previousRate: null,
    freshness: RateFreshnessStatus.manual,
  );

  @override
  Future<List<SilverRateRecord>> listHistory({
    required String businessId,
    String? sourceQuery,
    DateTime? fromDate,
    DateTime? toDate,
  }) async => [_rate];
}

class _FakeOrderRepo implements OrderRepository {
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
  testWidgets('Silver Rates & Orders render cleanly on Windows width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          businessRepositoryProvider.overrideWithValue(
            _FakeBizRepo(_summary()),
          ),
          silverRateRepositoryProvider.overrideWithValue(_FakeRateRepo()),
          orderRepositoryProvider.overrideWithValue(_FakeOrderRepo()),
          customerRepositoryProvider.overrideWithValue(_EmptyCustomerRepo()),
          productRepositoryProvider.overrideWithValue(_EmptyProductRepo()),
          auditRepositoryProvider.overrideWithValue(_EmptyAuditRepo()),
        ],
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    final ratesNav = find.text('Silver Rates');
    await tester.scrollUntilVisible(
      ratesNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(ratesNav);
    await tester.pumpAndSettle();
    await tester.tap(ratesNav);
    await tester.pumpAndSettle();
    expect(find.text('₹1,50,000.00/kg'), findsOneWidget);
    expect(find.text('₹1,53,000.00/kg'), findsOneWidget);
    expect(find.text('₹1,47,000.00/kg'), findsOneWidget);

    final ordersNav = find.text('Orders');
    await tester.scrollUntilVisible(
      ordersNav,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(ordersNav);
    await tester.pumpAndSettle();
    expect(find.text('No wholesale orders yet'), findsOneWidget);
  });

  testWidgets('Silver Rates & Orders render cleanly on Android compact width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          businessRepositoryProvider.overrideWithValue(
            _FakeBizRepo(_summary()),
          ),
          silverRateRepositoryProvider.overrideWithValue(_FakeRateRepo()),
          orderRepositoryProvider.overrideWithValue(_FakeOrderRepo()),
          customerRepositoryProvider.overrideWithValue(_EmptyCustomerRepo()),
          productRepositoryProvider.overrideWithValue(_EmptyProductRepo()),
          auditRepositoryProvider.overrideWithValue(_EmptyAuditRepo()),
        ],
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Orders').last);
    await tester.pumpAndSettle();
    expect(find.text('No wholesale orders yet'), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Silver Rates'));
    await tester.pumpAndSettle();
    expect(find.text('₹1,53,000.00/kg'), findsOneWidget);
  });
}
