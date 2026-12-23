import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/app/app.dart';
import 'package:silvershop_management/features/billing/application/billing_providers.dart';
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
import 'package:silvershop_management/shared/models/invoice.dart';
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
    'Issued invoice view has no Edit/Delete, shows honest share notice, and Fine Silver has Receipt PDF button',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final issued = Invoice(
        id: 'inv-1',
        businessId: 'biz-1',
        customerId: 'cust-1',
        invoiceNumber: 'INV-D1-0001',
        invoiceDate: '2026-12-22',
        status: InvoiceStatus.issued,
        businessSnapshotJson: jsonEncode({'name': 'Frozen Silver Co'}),
        customerSnapshotJson: jsonEncode({'business_name': 'Frozen Buyer'}),
        rateSnapshotJson: jsonEncode({'description': 'Manual'}),
        totalPaise: 1500000,
        idempotencyKey: 'k1',
        createdAt: '2026-12-22T00:00:00Z',
        updatedAt: '2026-12-22T00:00:00Z',
      );

      final lot = FineSilverDeposit(
        id: 'lot-1',
        businessId: 'biz-1',
        customerId: 'cust-1',
        customerName: 'Buyer',
        receiptNumber: 'FSD-D1-0001',
        receivedAt: '2026-12-22T00:00:00Z',
        grossWeightMg: 1000000,
        touchScaled: 92500,
        fineWeightMg: 925000,
        remainingFineWeightMg: 925000,
        acceptedValuePaise: 13597500,
        idempotencyKey: 'k2',
        createdAt: '2026-12-22T00:00:00Z',
        updatedAt: '2026-12-22T00:00:00Z',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
            latestSilverRateProvider.overrideWith(
              (_) async => null as SilverRate?,
            ),
            invoicesListProvider.overrideWith((_) async => [issued]),
            salesSummaryProvider.overrideWith(
              (_) async => const SalesSummary(
                todaySalesPaise: 1500000,
                periodSalesPaise: 1500000,
                todayBillCount: 1,
                periodBillCount: 1,
              ),
            ),
            customerDuesListProvider.overrideWith(
              (_) async => const <CustomerDueSummary>[],
            ),
            paymentsListProvider.overrideWith((_) async => const <Payment>[]),
            returnsListProvider.overrideWith(
              (_) async => const <ProductReturn>[],
            ),
            fineSilverSummaryProvider.overrideWith(
              (_) async => const FineSilverBalanceSummary(
                totalFineWeightMg: 925000,
                totalValuePaise: 13597500,
                lotCount: 1,
              ),
            ),
            fineSilverDepositsProvider.overrideWith((_) async => [lot]),
            invoicePaymentSummaryProvider.overrideWith(
              (_, _) async => const InvoicePaymentSummary(
                invoiceTotalPaise: 1500000,
                amountPaidPaise: 0,
                creditNotesAppliedPaise: 0,
              ),
            ),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Billing').first);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('INV-D1-0001'));
      await tester.pumpAndSettle();

      expect(find.text('Edit'), findsNothing);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Cancel Invoice'), findsOneWidget);
      expect(find.text('Share PDF'), findsOneWidget);
      expect(
        find.textContaining('WhatsApp is not sent automatically'),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Fine Silver').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Receipt PDF'), findsOneWidget);
    },
  );
}
