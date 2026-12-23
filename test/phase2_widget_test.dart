import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/app/app.dart';
import 'package:vp_silver_wholesale/core/providers/core_providers.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/features/customers/application/customer_providers.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_models.dart';
import 'package:vp_silver_wholesale/features/customers/domain/customer_repository.dart';
import 'package:vp_silver_wholesale/features/products/application/product_providers.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_models.dart';
import 'package:vp_silver_wholesale/features/products/domain/product_repository.dart';
import 'package:vp_silver_wholesale/features/silver_rates/application/silver_rate_providers.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_repository.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/repositories/audit_repository.dart';
import 'package:vp_silver_wholesale/shared/repositories/business_repository.dart';

class _FakeBusinessRepo implements BusinessRepository {
  _FakeBusinessRepo(this.active);
  ActiveBusinessSummary active;

  @override
  Future<int> countPendingOutbox(String businessId) async => 1;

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
  }) async {
    active = ActiveBusinessSummary(
      business: Business(
        id: businessId,
        name: input.businessName,
        createdAt: active.business.createdAt,
        updatedAt: '2026-12-22T16:00:00Z',
      ),
      profile: UserProfile(
        id: profileId,
        fullName: input.ownerName,
        createdAt: active.profile.createdAt,
        updatedAt: '2026-12-22T16:00:00Z',
      ),
      role: active.role,
      settings: BusinessSettings(
        id: active.settings.id,
        businessId: businessId,
        invoicePrefix: input.invoicePrefix,
        defaultSilverMarkupPctX10000: input.defaultSilverMarkupPctX10000,
        defaultFineDeductionPctX10000: input.defaultFineDeductionPctX10000,
        defaultFineDeductionBasis: input.defaultFineDeductionBasis,
        defaultFineValuationMode: input.defaultFineValuationMode,
        defaultMakingChargeMethod: input.defaultMakingChargeMethod,
        defaultMakingChargePaise: input.defaultMakingChargePaise,
        defaultWastageMethod: input.defaultWastageMethod,
        defaultWastagePctX10000: input.defaultWastagePctX10000,
        roundingMode: input.roundingMode,
        invoiceTotalRounding: input.invoiceTotalRounding,
        invoiceNumberIncludeFy: input.invoiceNumberIncludeFy,
        manualRateFallbackEnabled: input.manualRateFallbackEnabled,
        createdAt: active.settings.createdAt,
        updatedAt: '2026-12-22T16:00:00Z',
      ),
      device: active.device,
    );
    return active;
  }
}

class _FakeCustomerRepo implements CustomerRepository {
  @override
  Future<int> computeOutstandingPaise({
    required String businessId,
    required String customerId,
  }) async => 500000;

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
  }) async => Customer(
    id: customerId,
    businessId: businessId,
    name: 'Jodhpur Jewellers',
    phone: '9829012345',
    phoneNormalized: '9829012345',
    openingBalancePaise: 500000,
    outstandingPaise: 500000,
    createdAt: '2026-12-22T00:00:00Z',
    updatedAt: '2026-12-22T00:00:00Z',
  );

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

class _FakeProductRepo implements ProductRepository {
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
  }) async => const [
    ProductCategory(
      id: 'cat-1',
      businessId: 'biz-1',
      name: 'Silver Rings',
      nameNormalized: 'silver rings',
      createdAt: '2026-12-22T00:00:00Z',
      updatedAt: '2026-12-22T00:00:00Z',
    ),
  ];

  @override
  Future<List<Product>> listProducts({
    required String businessId,
    String searchQuery = '',
    String? categoryId,
    ProductStatusFilter statusFilter = ProductStatusFilter.active,
    ProductSortOption sortOption = ProductSortOption.nameAsc,
  }) async => const [
    Product(
      id: 'prod-1',
      businessId: 'biz-1',
      categoryId: 'cat-1',
      categoryName: 'Silver Rings',
      sku: 'SR-925-001',
      skuNormalized: 'SR-925-001',
      name: 'Classic Silver Ring',
      defaultTouchX100: 92500,
      createdAt: '2026-12-22T00:00:00Z',
      updatedAt: '2026-12-22T00:00:00Z',
    ),
  ];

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

class _FakeRateRepo implements SilverRateRepository {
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

class _FakeAuditRepo implements AuditRepository {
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
      name: 'Alpha Silver Co',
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
      defaultSilverMarkupPctX10000: 20000, // 2%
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
  testWidgets('Customers empty state and form validation on Windows width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          businessRepositoryProvider.overrideWithValue(
            _FakeBusinessRepo(_summary()),
          ),
          customerRepositoryProvider.overrideWithValue(_FakeCustomerRepo()),
          productRepositoryProvider.overrideWithValue(_FakeProductRepo()),
          silverRateRepositoryProvider.overrideWithValue(_FakeRateRepo()),
          auditRepositoryProvider.overrideWithValue(_FakeAuditRepo()),
        ],
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Customers'));
    await tester.pumpAndSettle();
    expect(find.text('No customers yet'), findsOneWidget);

    await tester.tap(find.text('Add Customer').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Create Customer'));
    await tester.tap(find.text('Create Customer'));
    await tester.pumpAndSettle();

    expect(find.text('Customer name is required.'), findsOneWidget);
    expect(find.text('Mobile number is required.'), findsOneWidget);
  });

  testWidgets('Products & Settings render cleanly on Android compact width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          businessRepositoryProvider.overrideWithValue(
            _FakeBusinessRepo(_summary()),
          ),
          customerRepositoryProvider.overrideWithValue(_FakeCustomerRepo()),
          productRepositoryProvider.overrideWithValue(_FakeProductRepo()),
          silverRateRepositoryProvider.overrideWithValue(_FakeRateRepo()),
          auditRepositoryProvider.overrideWithValue(_FakeAuditRepo()),
        ],
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.text('Business Profile'), findsOneWidget);
    expect(find.textContaining('₹1,53,000.00/kg'), findsOneWidget);
    expect(find.textContaining('₹1,35,975.00'), findsOneWidget);

    // Open drawer and navigate to Products
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Products'));
    await tester.pumpAndSettle();
    expect(find.text('Classic Silver Ring'), findsOneWidget);
    expect(find.text('Categories'), findsOneWidget);
  });
}
