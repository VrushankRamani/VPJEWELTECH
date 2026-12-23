import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/app/app.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/fine_silver/application/fine_silver_providers.dart';
import 'package:silvershop_management/features/ledger/application/ledger_providers.dart';
import 'package:silvershop_management/features/payments/application/payment_providers.dart';
import 'package:silvershop_management/features/returns/application/returns_providers.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/finance.dart';
import 'package:silvershop_management/shared/models/fine_silver.dart';
import 'package:silvershop_management/shared/models/returns.dart';
import 'package:silvershop_management/shared/models/silver_rate.dart';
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
    'Customer Dues filters, Returns inspection notice, and Fine Silver Settle to Cash action',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
            latestSilverRateProvider.overrideWith(
              (_) async => null as SilverRate?,
            ),
            customerDuesListProvider.overrideWith(
              (_) async => const [
                CustomerDueSummary(
                  customerId: 'c1',
                  customerName: 'Overdue Buyer',
                  totalBilledPaise: 1000000,
                  totalPaymentsPaise: 0,
                  creditNotesAndAdjPaise: 0,
                  outstandingPaise: 1000000,
                  daysOverdue: 15,
                  paymentTermsDays: 7,
                  status: DueStatus.overdue,
                ),
                CustomerDueSummary(
                  customerId: 'c2',
                  customerName: 'Clear Buyer',
                  totalBilledPaise: 500000,
                  totalPaymentsPaise: 500000,
                  creditNotesAndAdjPaise: 0,
                  outstandingPaise: 0,
                  daysOverdue: 0,
                  paymentTermsDays: 7,
                  status: DueStatus.clear,
                ),
              ],
            ),
            paymentsListProvider.overrideWith((_) async => const <Payment>[]),
            returnsListProvider.overrideWith(
              (_) async => const <ProductReturn>[],
            ),
            fineSilverSummaryProvider.overrideWith(
              (_) async => const FineSilverBalanceSummary(
                totalFineWeightMg: 100000,
                totalValuePaise: 1500000,
                lotCount: 1,
              ),
            ),
            fineSilverDepositsProvider.overrideWith(
              (_) async => const [
                FineSilverDeposit(
                  id: 'lot-1',
                  businessId: 'biz-1',
                  customerId: 'c1',
                  customerName: 'Overdue Buyer',
                  receiptNumber: 'FSD-D1-0001',
                  receivedAt: '2026-12-22T00:00:00Z',
                  grossWeightMg: 100000,
                  touchScaled: 92500,
                  fineWeightMg: 92500,
                  remainingFineWeightMg: 92500,
                  remainingValuePaise: 1387500,
                  acceptedValuePaise: 1387500,
                  idempotencyKey: 'k1',
                  createdAt: '2026-12-22T00:00:00Z',
                  updatedAt: '2026-12-22T00:00:00Z',
                ),
              ],
            ),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Customer Dues filter (scroll grouped sidebar down cleanly first)
      final sidebar = find.byType(ListView).first;
      await tester.drag(sidebar, const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Customer Dues').first);
      await tester.pumpAndSettle();
      expect(find.text('Overdue Buyer'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Overdue'));
      await tester.pumpAndSettle();
      expect(find.text('Overdue Buyer'), findsOneWidget);
      expect(find.text('Clear Buyer'), findsNothing);

      // Returns notice (scroll sidebar back up)
      await tester.drag(sidebar, const Offset(0, 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Returns').first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('never auto-refund or restock'),
        findsOneWidget,
      );

      // Fine Silver Settle to Cash action
      final fineNav = find.text('Fine Silver').first;
      await tester.ensureVisible(fineNav);
      await tester.pumpAndSettle();
      await tester.tap(fineNav);
      await tester.pumpAndSettle();
      expect(find.text('Settle to Cash'), findsOneWidget);
    },
  );
}
