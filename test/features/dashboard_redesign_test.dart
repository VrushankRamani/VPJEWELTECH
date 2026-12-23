import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/app/router/nav_destinations.dart';
import 'package:silvershop_management/core/sync/sync_providers.dart';
import 'package:silvershop_management/core/widgets/app_shell.dart';
import 'package:silvershop_management/features/billing/application/billing_providers.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/customers/application/customer_providers.dart';
import 'package:silvershop_management/features/dashboard/presentation/dashboard_screen.dart';
import 'package:silvershop_management/features/fine_silver/application/fine_silver_providers.dart';
import 'package:silvershop_management/features/inventory/application/inventory_providers.dart';
import 'package:silvershop_management/features/ledger/application/ledger_providers.dart';
import 'package:silvershop_management/features/orders/application/order_providers.dart';
import 'package:silvershop_management/features/payments/application/payment_providers.dart';
import 'package:silvershop_management/features/returns/application/returns_providers.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/customer.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/fine_silver.dart';
import 'package:silvershop_management/shared/models/invoice.dart';
import 'package:silvershop_management/shared/models/order.dart';
import 'package:silvershop_management/shared/models/returns.dart';
import 'package:silvershop_management/shared/models/silver_rate.dart';
import 'package:silvershop_management/shared/models/stock_movement.dart';
import 'package:silvershop_management/shared/models/user_profile.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';

class _FakeBizRepo implements BusinessRepository {
  final biz = const Business(
    id: 'biz-1',
    name: 'Shree Silver Mfg',
    createdAt: '2026-12-01T00:00:00Z',
    updatedAt: '2026-12-01T00:00:00Z',
  );
  @override
  Future<List<Business>> listBusinesses() async => [biz];
  @override
  Future<Business?> getBusinessById(String id) async => biz;
  @override
  Future<BusinessSettings?> getSettings(String id) async => BusinessSettings(
    businessId: id,
    createdAt: '2026-12-01T00:00:00Z',
    updatedAt: '2026-12-01T00:00:00Z',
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
  Future<int> getAuditLogCount(String businessId) async => 2;
}

ProviderScope _buildDashboardScope({
  required Widget child,
  List<Customer> customers = const [],
  List<CustomerOrder> orders = const [],
  List<Invoice> invoices = const [],
  List<Payment> payments = const [],
  SilverRate? latestRate,
}) {
  return ProviderScope(
    overrides: [
      businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
      supabaseInitializedProvider.overrideWithValue(false),
      supabaseClientProvider.overrideWithValue(null),
      customersListProvider.overrideWith((_) async => customers),
      ordersListProvider.overrideWith((_) async => orders),
      invoicesListProvider.overrideWith((_) async => invoices),
      paymentsListProvider.overrideWith((_) async => payments),
      returnsListProvider.overrideWith((_) async => const <ProductReturn>[]),
      customerDuesListProvider.overrideWith(
        (_) async => const <CustomerDueSummary>[],
      ),
      stockSummaryProvider.overrideWith(
        (_) async => const <StockBucket, StockBalance>{},
      ),
      latestSilverRateProvider.overrideWith((_) async => latestRate),
      fineSilverSummaryProvider.overrideWith(
        (_) async => const FineSilverBalanceSummary(
          totalFineWeightMg: 925000,
          totalValuePaise: 13597500,
          lotCount: 1,
        ),
      ),
      salesSummaryProvider.overrideWith(
        (_) async => const SalesSummary(
          todaySalesPaise: 4763750,
          periodSalesPaise: 4763750,
          todayBillCount: 1,
          periodBillCount: 1,
        ),
      ),
    ],
    child: MaterialApp(home: child),
  );
}

void main() {
  test('Navigation groups cover all 15 routes with 5 mobile bottom tabs', () {
    final mobileItems = appNavDestinations
        .where((i) => i.showInMobileBar)
        .toList();
    expect(mobileItems.map((i) => i.effectiveMobileLabel).toList(), [
      'Dashboard',
      'Customers',
      'Orders',
      'Billing',
      'Dues',
    ]);
    expect(appNavDestinations, hasLength(15));
    for (final section in NavSection.values) {
      expect(navItemsInSection(section), isNotEmpty);
    }
  });

  testWidgets(
    'Phone (360x480) Dashboard, 5-tab bottom bar & grouped Drawer have zero overflow',
    (tester) async {
      tester.view.physicalSize = const Size(360, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildDashboardScope(
          child: const AppShell(
            location: '/dashboard',
            child: DashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Offline • Local'), findsOneWidget);
      expect(find.text('Held Separately'), findsOneWidget);
      expect(find.text('Local SQLite v7'), findsOneWidget);
      expect(find.text('Load Demo Data'), findsOneWidget);
      expect(find.text('All caught up'), findsOneWidget);

      // Verify all 5 bottom navigation labels are present.
      for (final label in const [
        'Dashboard',
        'Customers',
        'Orders',
        'Billing',
        'Dues',
      ]) {
        expect(find.text(label), findsWidgets);
      }

      // Open grouped Drawer and verify section headers render cleanly.
      final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
      scaffoldState.openDrawer();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('OVERVIEW'), findsOneWidget);
      expect(find.text('SALES & ORDERS'), findsOneWidget);
      expect(find.text('SYSTEM'), findsOneWidget);
      expect(find.text('Settings'), findsWidgets);

      // Scroll grouped drawer to inspect lower sections.
      final drawerList = find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(ListView),
      );
      await tester.drag(drawerList, const Offset(0, -350));
      await tester.pumpAndSettle();
      expect(find.text('WORKSHOP & STOCK'), findsOneWidget);
      expect(find.text('METAL & RATES'), findsOneWidget);
      expect(find.text('ACCOUNTS & REPORTS'), findsOneWidget);
    },
  );

  testWidgets(
    'Desktop (1280x800) Dashboard renders 4x1 KPI row, zero overflow, and Recent Activity tabs switch cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sampleInvoice = Invoice(
        id: 'inv-1',
        businessId: 'biz-1',
        customerId: 'c-1',
        invoiceNumber: 'INV-D1-0001',
        invoiceDate: '2026-12-23',
        isGstInvoice: true,
        gstMode: InvoiceGstMode.intraState,
        status: InvoiceStatus.issued,
        businessSnapshotJson: '{}',
        customerSnapshotJson: '{}',
        rateSnapshotJson: '{}',
        subtotalPaise: 4625000,
        discountPaise: 0,
        taxableValuePaise: 4625000,
        cgstPaise: 69375,
        sgstPaise: 69375,
        igstPaise: 0,
        roundOffPaise: 0,
        totalPaise: 4763750,
        paymentTermsDays: 15,
        idempotencyKey: 'k-inv-1',
        createdAt: '2026-12-23T00:00:00Z',
        updatedAt: '2026-12-23T00:00:00Z',
      );
      final sampleOrder = CustomerOrder(
        id: 'ord-1',
        businessId: 'biz-1',
        customerId: 'c-1',
        orderNumber: 'ORD-D1-0001',
        orderDate: '2026-12-23',
        status: OrderStatus.confirmed,
        rateRuleType: RateRuleType.atBilling,
        createdAt: '2026-12-23T00:00:00Z',
        updatedAt: '2026-12-23T00:00:00Z',
        items: const [],
      );
      final samplePayment = Payment(
        id: 'pay-1',
        businessId: 'biz-1',
        customerId: 'c-1',
        paymentNumber: 'PAY-D1-0001',
        paymentDate: '2026-12-23',
        amountPaise: 2000000,
        method: PaymentMethod.upi,
        status: PaymentStatus.posted,
        idempotencyKey: 'k-pay-1',
        createdAt: '2026-12-23T00:00:00Z',
        updatedAt: '2026-12-23T00:00:00Z',
      );

      await tester.pumpWidget(
        _buildDashboardScope(
          invoices: [sampleInvoice],
          orders: [sampleOrder],
          payments: [samplePayment],
          child: const AppShell(
            location: '/dashboard',
            child: DashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('INV-D1-0001'), findsOneWidget);

      // Switch Recent Activity -> Orders
      final ordersTab = find.descendant(
        of: find.byType(SegmentedButton<Object?>),
        matching: find.text('Orders'),
      );
      final targetOrdersTab = ordersTab.evaluate().isNotEmpty
          ? ordersTab
          : find.text('Orders').last;
      await tester.ensureVisible(targetOrdersTab);
      await tester.tap(targetOrdersTab);
      await tester.pumpAndSettle();
      expect(find.text('ORD-D1-0001'), findsOneWidget);

      // Switch Recent Activity -> Payments
      final paymentsTab = find.text('Payments').last;
      await tester.ensureVisible(paymentsTab);
      await tester.tap(paymentsTab);
      await tester.pumpAndSettle();
      expect(find.text('PAY-D1-0001'), findsOneWidget);
    },
  );
}
