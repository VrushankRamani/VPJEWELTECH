import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/app/app.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/billing/application/billing_providers.dart';
import 'package:silvershop_management/features/customers/application/customer_providers.dart';
import 'package:silvershop_management/features/fine_silver/application/fine_silver_providers.dart';
import 'package:silvershop_management/features/ledger/application/ledger_providers.dart';
import 'package:silvershop_management/features/orders/application/order_providers.dart';
import 'package:silvershop_management/features/payments/application/payment_providers.dart';
import 'package:silvershop_management/features/products/application/product_providers.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/customer.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/fine_silver.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/product.dart';
import 'package:silvershop_management/shared/models/silver_rate.dart';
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
  Future<Business?> getBusinessById(String id) async =>
      id == biz.id ? biz : null;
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
  final List<Customer> items = [
    const Customer(
      id: 'c1',
      businessId: 'biz-1',
      businessName: 'Jodhpur Jewellers',
      city: 'Jodhpur',
      isActive: true,
      createdAt: '2026-12-22T00:00:00Z',
      updatedAt: '2026-12-22T00:00:00Z',
    ),
    const Customer(
      id: 'c2',
      businessId: 'biz-1',
      businessName: 'Old Inactive Firm',
      city: 'Ajmer',
      isActive: false,
      createdAt: '2026-12-22T00:00:00Z',
      updatedAt: '2026-12-22T00:00:00Z',
    ),
  ];

  @override
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    bool? isActive,
  }) async {
    return items.where((c) {
      if (isActive != null && c.isActive != isActive) return false;
      if (searchQuery.trim().isNotEmpty &&
          !c.businessName.toLowerCase().contains(
            searchQuery.trim().toLowerCase(),
          )) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<Customer?> getCustomerById({
    required String businessId,
    required String customerId,
  }) async {
    for (final c in items) {
      if (c.id == customerId) return c;
    }
    return null;
  }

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
  }) async => const [];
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
    'Customer search/filter, honest detail placeholders, and product touch validation',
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
            latestSilverRateProvider.overrideWith(
              (_) async => null as SilverRate?,
            ),
            customerOrdersProvider.overrideWith(
              (_, _) async => const <CustomerOrder>[],
            ),
            customerFineSilverDepositsProvider.overrideWith(
              (_, _) async => const <FineSilverDeposit>[],
            ),
            customerInvoicesProvider.overrideWith(
              (_, _) async => const <Invoice>[],
            ),
            customerPaymentsProvider.overrideWith(
              (_, _) async => const <Payment>[],
            ),
            customerLedgerProvider.overrideWith(
              (_, _) async => const <LedgerEntry>[],
            ),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Open Customers
      await tester.tap(find.text('Customers').first);
      await tester.pumpAndSettle();
      expect(find.text('Jodhpur Jewellers'), findsOneWidget);
      expect(find.text('Old Inactive Firm'), findsNothing);

      // Filter Inactive
      await tester.tap(find.text('Inactive'));
      await tester.pumpAndSettle();
      expect(find.text('Old Inactive Firm'), findsOneWidget);

      // Back to Active and open Customer Detail
      await tester.tap(find.text('Active'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jodhpur Jewellers'));
      await tester.pumpAndSettle();
      expect(
        find.text('Fine Silver Account (Separate Metal Liability)'),
        findsOneWidget,
      );
      expect(find.text('Financial Ledger & Ageing'), findsOneWidget);

      // Open Products and validate touch out of range
      await tester.tap(find.text('Products').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Default Touch (0.01–1000)'),
        '1001',
      );
      await tester.tap(find.text('Save Product'));
      await tester.pumpAndSettle();

      expect(find.text('Product name is required.'), findsOneWidget);
      expect(
        find.text('Enter a touch value between 0.01 and 1000.'),
        findsOneWidget,
      );
    },
  );
}
