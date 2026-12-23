import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/app/app.dart';
import 'package:silvershop_management/features/billing/application/billing_providers.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/customers/application/customer_providers.dart';
import 'package:silvershop_management/features/fine_silver/application/fine_silver_providers.dart';
import 'package:silvershop_management/features/inventory/application/inventory_providers.dart';
import 'package:silvershop_management/features/ledger/application/ledger_providers.dart';
import 'package:silvershop_management/features/manufacturing/application/manufacturing_providers.dart';
import 'package:silvershop_management/features/orders/application/order_providers.dart';
import 'package:silvershop_management/features/packing/application/packing_providers.dart';
import 'package:silvershop_management/features/payments/application/payment_providers.dart';
import 'package:silvershop_management/features/products/application/product_providers.dart';
import 'package:silvershop_management/features/returns/application/returns_providers.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/customer.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/fine_silver.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/manufacturing.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/packing_record.dart';
import 'package:silvershop_management/shared/models/product.dart';
import 'package:silvershop_management/shared/models/returns.dart';
import 'package:silvershop_management/shared/models/silver_rate.dart';
import 'package:silvershop_management/shared/models/stock_movement.dart';
import 'package:silvershop_management/shared/models/user_profile.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';
import 'package:silvershop_management/shared/repositories/customer_repository.dart';
import 'package:silvershop_management/shared/repositories/product_repository.dart';

class _FakeBizRepo implements BusinessRepository {
  final biz = const Business(
    id: 'biz-1',
    name: 'Test Silver Co',
    createdAt: '2026-12-22T00:00:00Z',
    updatedAt: '2026-12-22T00:00:00Z',
  );
  @override
  Future<List<Business>> listBusinesses() async => [biz];
  @override
  Future<Business?> getBusinessById(String id) async => biz;
  @override
  Future<BusinessSettings?> getSettings(String id) async => BusinessSettings(
    businessId: id,
    createdAt: '2026-12-22T00:00:00Z',
    updatedAt: '2026-12-22T00:00:00Z',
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

class _FakeCustRepo implements CustomerRepository {
  @override
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    bool? isActive,
  }) async => const [
    Customer(
      id: 'c1',
      businessId: 'biz-1',
      businessName: 'Jodhpur Jewellers',
      createdAt: '2026-12-22T00:00:00Z',
      updatedAt: '2026-12-22T00:00:00Z',
    ),
  ];
  @override
  Future<Customer?> getCustomerById({
    required String businessId,
    required String customerId,
  }) async => null;
  @override
  Future<Customer> createCustomer(
    CustomerInput input, {
    String? actorProfileId,
  }) => throw UnimplementedError();
  @override
  Future<Customer> updateCustomer(
    Customer customer, {
    String? actorProfileId,
  }) => throw UnimplementedError();
  @override
  Future<Customer> setCustomerActive({
    required String businessId,
    required String customerId,
    required bool isActive,
    String? actorProfileId,
  }) => throw UnimplementedError();
  @override
  Future<bool> hasLinkedTransactions({
    required String businessId,
    required String customerId,
  }) async => false;
}

class _FakeProdRepo implements ProductRepository {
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
    String searchQuery = '',
    String? categoryId,
    bool? isActive,
  }) async => const [
    Product(
      id: 'p1',
      businessId: 'biz-1',
      name: 'Silver Ring',
      defaultTouchScaled: 92500,
      createdAt: '2026-12-22T00:00:00Z',
      updatedAt: '2026-12-22T00:00:00Z',
    ),
  ];
  @override
  Future<Product?> getProductById({
    required String businessId,
    required String productId,
  }) async => null;
  @override
  Future<Product> createProduct(ProductInput input, {String? actorProfileId}) =>
      throw UnimplementedError();
  @override
  Future<Product> updateProduct(Product product, {String? actorProfileId}) =>
      throw UnimplementedError();
  @override
  Future<Product> setProductActive({
    required String businessId,
    required String productId,
    required bool isActive,
    String? actorProfileId,
  }) => throw UnimplementedError();
}

void main() {
  testWidgets(
    'Phase 3 screens: honest packing (no logistics), orders list, manufacturing recon, and inventory fine-silver placeholder',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
            customerRepositoryProvider.overrideWithValue(_FakeCustRepo()),
            productRepositoryProvider.overrideWithValue(_FakeProdRepo()),
            ordersListProvider.overrideWith(
              (_) async => const <CustomerOrder>[],
            ),
            productionBatchesProvider.overrideWith(
              (_) async => const <ProductionBatch>[
                ProductionBatch(
                  id: 'b1',
                  businessId: 'biz-1',
                  batchNumber: 'BAT-D1-0001',
                  productionDate: '2026-12-22',
                  status: BatchStatus.completed,
                  totalInputMg: 1000000,
                  totalOutputMg: 900000,
                  recoverableScrapMg: 70000,
                  processLossMg: 20000,
                  unexplainedDiffMg: 10000,
                  createdAt: '2026-12-22T00:00:00Z',
                  updatedAt: '2026-12-22T00:00:00Z',
                ),
              ],
            ),
            stockSummaryProvider.overrideWith(
              (_) async => const <StockBucket, StockBalance>{},
            ),
            finishedStockByProductProvider.overrideWith(
              (_) async => const <StockBalance>[],
            ),
            stockMovementsProvider.overrideWith(
              (_) async => const <StockMovement>[],
            ),
            packingRecordsProvider.overrideWith(
              (_) async => const <PackingRecord>[],
            ),
            latestSilverRateProvider.overrideWith(
              (_) async => null as SilverRate?,
            ),
            fineSilverSummaryProvider.overrideWith(
              (_) async => const FineSilverBalanceSummary(
                totalFineWeightMg: 0,
                totalValuePaise: 0,
                lotCount: 0,
              ),
            ),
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
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Manufacturing reconciliation display
      await tester.tap(find.text('Manufacturing').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('BAT-D1-0001'), findsOneWidget);
      expect(find.textContaining('Unexplained: 10.000 g'), findsOneWidget);

      // Inventory shows Customer Fine Silver derived separately from shop buckets
      await tester.tap(find.text('Inventory').first);
      await tester.pumpAndSettle();
      expect(find.text('Customer Fine Silver'), findsOneWidget);
      expect(find.textContaining('Separate account'), findsOneWidget);

      // Packing explicitly has no transporter/LR/courier/GPS inputs
      await tester.tap(find.text('Packing').first);
      await tester.pumpAndSettle();
      expect(find.text('Packing & Ready Status'), findsOneWidget);
      expect(
        find.textContaining('no transporter, LR, or delivery tracking'),
        findsOneWidget,
      );
      expect(find.text('Transporter'), findsNothing);
      expect(find.text('LR Number'), findsNothing);
      expect(find.text('Courier'), findsNothing);
    },
  );
}
