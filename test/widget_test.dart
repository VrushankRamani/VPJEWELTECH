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
import 'package:silvershop_management/features/orders/application/order_providers.dart';
import 'package:silvershop_management/features/payments/application/payment_providers.dart';
import 'package:silvershop_management/features/reports/application/reports_providers.dart';
import 'package:silvershop_management/features/reports/data/sqlite_reports_repository.dart';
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
import 'package:silvershop_management/shared/models/stock_movement.dart';
import 'package:silvershop_management/shared/models/user_profile.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';

class _InMemoryBusinessRepository implements BusinessRepository {
  final List<Business> _businesses = [];
  final Map<String, BusinessSettings> _settings = {};
  final Map<String, String> _appSettings = {};
  UserProfile? _owner;
  int _auditCount = 0;

  @override
  Future<List<Business>> listBusinesses() async =>
      List.unmodifiable(_businesses);

  @override
  Future<Business?> getBusinessById(String businessId) async {
    for (final b in _businesses) {
      if (b.id == businessId) return b;
    }
    return null;
  }

  @override
  Future<BusinessSettings?> getSettings(String businessId) async =>
      _settings[businessId];

  @override
  Future<UserProfile?> getLocalOwnerProfile() async => _owner;

  @override
  Future<Business> createBusiness(CreateBusinessInput input) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final id = 'biz-${_businesses.length + 1}';
    _owner ??= UserProfile(
      id: 'owner-1',
      fullName: input.ownerName,
      createdAt: now,
      updatedAt: now,
    );
    final biz = Business(
      id: id,
      name: input.businessName,
      gstin: input.gstin,
      city: input.city,
      createdAt: now,
      updatedAt: now,
    );
    _businesses.add(biz);
    _settings[id] = BusinessSettings(
      businessId: id,
      defaultWeightUnit: input.defaultWeightUnit,
      enableGst: input.enableGst,
      defaultGstBps: input.defaultGstBps,
      defaultMarkupBps: input.defaultMarkupBps,
      roundingPolicy: input.roundingPolicy,
      invoicePrefix: input.invoicePrefix,
      createdAt: now,
      updatedAt: now,
    );
    _appSettings['active_business_id'] = id;
    _appSettings['device_series_code'] = input.deviceSeriesCode.toUpperCase();
    _auditCount++;
    return biz;
  }

  @override
  Future<Business> updateBusiness(
    Business business, {
    String? actorProfileId,
  }) async {
    final idx = _businesses.indexWhere((b) => b.id == business.id);
    if (idx >= 0) _businesses[idx] = business;
    _auditCount++;
    return business;
  }

  @override
  Future<BusinessSettings> updateSettings(
    BusinessSettings settings, {
    String? actorProfileId,
  }) async {
    _settings[settings.businessId] = settings;
    _auditCount++;
    return settings;
  }

  @override
  Future<String?> getAppSetting(String key) async => _appSettings[key];

  @override
  Future<void> setAppSetting(String key, String value) async {
    _appSettings[key] = value;
  }

  @override
  Future<String?> getActiveBusinessId() async =>
      _appSettings['active_business_id'];

  @override
  Future<void> setActiveBusinessId(String businessId) async {
    _appSettings['active_business_id'] = businessId;
  }

  @override
  Future<String> getDeviceSeriesCode() async =>
      _appSettings['device_series_code'] ?? 'D1';

  @override
  Future<void> setDeviceSeriesCode(String code) async {
    _appSettings['device_series_code'] = code.toUpperCase();
  }

  @override
  Future<SyncHealthSummary> getSyncHealth({String? businessId}) async =>
      const SyncHealthSummary(pendingCount: 3);

  @override
  Future<int> getAuditLogCount(String businessId) async => _auditCount;
}

void main() {
  testWidgets(
    'First-run redirects to setup, saves business, opens dashboard, and shows honest planned screen',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = _InMemoryBusinessRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(fakeRepo),
            customersListProvider.overrideWith((_) async => const <Customer>[]),
            ordersListProvider.overrideWith(
              (_) async => const <CustomerOrder>[],
            ),
            invoicesListProvider.overrideWith((_) async => const <Invoice>[]),
            stockSummaryProvider.overrideWith(
              (_) async => const <StockBucket, StockBalance>{},
            ),
            latestSilverRateProvider.overrideWith((_) async => null),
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
            activeReportDataProvider.overrideWith(
              (_) async => const ReportTableData(
                type: ReportType.salesByPeriod,
                title: 'Sales by Day',
                dateRangeLabel: 'All dates',
                headers: ['Period', 'Invoices', 'Total'],
                rows: [],
              ),
            ),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      // First run routes directly to local setup wizard.
      expect(find.text('Silver Wholesale Setup'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Business / Shop Name *'),
        'Shree Silver Works',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Owner Name *'),
        'Priyank Patel',
      );

      final submitBtn = find.widgetWithText(
        FilledButton,
        'Save & Open Dashboard',
      );
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      // Arrives at redesigned Dashboard displaying live local DB metrics.
      expect(find.text('Shree Silver Works'), findsWidgets);
      expect(find.text('Local SQLite v7'), findsOneWidget);
      expect(find.textContaining('Offline •'), findsOneWidget);

      // Scroll sidebar to Reports (live in Phase 8) and tap it cleanly.
      final sidebarList = find.byType(ListView).first;
      final reportsNav = find.text('Reports').first;
      await tester.drag(sidebarList, const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.tap(reportsNav);
      await tester.pumpAndSettle();
      expect(find.text('Select Report'), findsOneWidget);
      expect(find.text('Export CSV'), findsOneWidget);
    },
  );
}
