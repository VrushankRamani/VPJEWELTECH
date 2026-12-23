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
import 'package:silvershop_management/features/returns/application/returns_providers.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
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
    defaultMarkupBps: 200,
    staleRateThresholdMinutes: 60,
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

void main() {
  testWidgets(
    'Stale rate badge, manual silver-rate validation, and honest Phase 5 fine-silver placeholder',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final staleRate = SilverRate(
        id: 'r1',
        businessId: 'biz-1',
        sourceType: RateSourceType.manual,
        sourceName: 'Manual entry',
        baseRatePaisePerKg: 15000000,
        baseRateE4PerG: 1500000,
        markupBpsApplied: 200,
        effectiveSellingE4PerG: 1530000,
        fetchedAt: DateTime.now()
            .toUtc()
            .subtract(const Duration(hours: 5))
            .toIso8601String(),
        effectiveDate: '2026-12-22',
        createdAt: '2026-12-22T00:00:00Z',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
            ordersListProvider.overrideWith(
              (_) async => const <CustomerOrder>[],
            ),
            stockSummaryProvider.overrideWith(
              (_) async => const <StockBucket, StockBalance>{},
            ),
            latestSilverRateProvider.overrideWith((_) async => staleRate),
            silverRateHistoryProvider.overrideWith((_) async => [staleRate]),
            rateRulesProvider.overrideWith((_) async => const <RateRule>[]),
            rateLocksProvider.overrideWith((_) async => const <RateLock>[]),
            fineSilverSummaryProvider.overrideWith(
              (_) async => const FineSilverBalanceSummary(
                totalFineWeightMg: 925000,
                totalValuePaise: 13597500,
                lotCount: 1,
              ),
            ),
            fineSilverDepositsProvider.overrideWith(
              (_) async => const <FineSilverDeposit>[],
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
            customerRepositoryProvider.overrideWith(
              (_) => throw UnimplementedError(),
            ),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Header displays stale-rate warning badge.
      expect(find.textContaining('Stale: ₹153/g'), findsOneWidget);

      // Navigate to Silver Rates and validate negative rate rejection.
      await tester.tap(find.text('Silver Rates').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('STALE RATE'), findsOneWidget);
      await tester.tap(find.text('Enter Rate'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Base Rate (₹ / kg) *'),
        '-500',
      );
      await tester.tap(find.text('Save Rate'));
      await tester.pumpAndSettle();
      expect(find.text('Rate must be greater than zero.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Navigate to Fine Silver and check live Receipt PDF note.
      await tester.tap(find.text('Fine Silver').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('925.000 g'), findsOneWidget);
      expect(find.textContaining('Receipt PDF'), findsOneWidget);
    },
  );
}
