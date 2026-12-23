import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/app/app.dart';
import 'package:vp_silver_wholesale/core/providers/core_providers.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/features/fine_silver/application/fine_silver_providers.dart';
import 'package:vp_silver_wholesale/features/fine_silver/domain/fine_silver_models.dart';
import 'package:vp_silver_wholesale/features/fine_silver/domain/fine_silver_repository.dart';
import 'package:vp_silver_wholesale/features/reports/application/reports_providers.dart';
import 'package:vp_silver_wholesale/features/reports/data/sqlite_reports_service.dart';
import 'package:vp_silver_wholesale/features/returns/application/return_providers.dart';
import 'package:vp_silver_wholesale/features/returns/domain/return_models.dart';
import 'package:vp_silver_wholesale/features/returns/domain/return_repository.dart';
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

class _FakeReturnRepo implements ReturnRepository {
  @override
  Future<SalesReturnRecord> createReturn({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateReturnInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<SalesReturnRecord?> getReturnById({
    required String businessId,
    required String returnId,
  }) async => null;
  @override
  Future<List<ReturnableInvoiceLine>> getReturnableLines({
    required String businessId,
    required String invoiceId,
  }) async => const [];
  @override
  Future<SalesReturnRecord> inspectItem({
    required String businessId,
    required String returnId,
    required InspectReturnItemInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<List<SalesReturnRecord>> listReturns({
    required String businessId,
    String? customerId,
    String? invoiceId,
    ReturnStatus? statusFilter,
  }) async => const [
    SalesReturnRecord(
      id: 'ret-1',
      businessId: 'biz-1',
      returnNumber: 'RET-2627-W1-0001',
      invoiceId: 'inv-1',
      invoiceNumber: 'INV-2627-W1-0001',
      customerId: 'c-1',
      customerName: 'Jodhpur Jewellers',
      returnDate: '2026-12-22T00:00:00Z',
      customerReason: 'Size issue',
      status: ReturnStatus.received,
    ),
  ];
}

class _FakeFineSilverRepo implements FineSilverRepository {
  @override
  Future<FineSilverDepositLot> createDeposit({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateFineSilverDepositInput input,
    String? actorProfileId,
    String? deviceId,
  }) async => throw UnimplementedError();
  @override
  Future<int> getCustomerMetalBalanceFineMg({
    required String businessId,
    required String customerId,
  }) async => 925000;
  @override
  Future<FineSilverDepositLot?> getDepositById({
    required String businessId,
    required String depositId,
  }) async => null;
  @override
  Future<List<FineSilverDepositLot>> listDeposits({
    required String businessId,
    String? customerId,
    FineSilverOwnershipMode? ownershipFilter,
  }) async => const [
    FineSilverDepositLot(
      id: 'dep-1',
      businessId: 'biz-1',
      depositNumber: 'FSR-2627-W1-0001',
      customerId: 'c-1',
      customerName: 'Jodhpur Jewellers',
      depositDate: '2026-12-22T00:00:00Z',
      ownershipMode: FineSilverOwnershipMode.customerOwned,
      grossWeightMg: 1000000,
      declaredTouchX100: 92500,
      appliedTouchX100: 92500,
      appliedTouchBasis: TouchBasis.tested,
      touchVerificationStatus: 'verified',
      fineWeightMg: 925000,
      appliedRateMicroInrPerG: 150000000,
      rateSource: 'Manual',
      rateEffectiveAt: '2026-12-22T00:00:00Z',
      valuationMode: FineValuationMode.formula,
      deductionBasis: FineDeductionBasis.finalValue,
      deductionPctX10000: 20000,
      grossFineValuePaise: 13875000,
      deductionAmountPaise: 277500,
      acceptedFineWeightMg: 925000,
      acceptedValuePaise: 13597500,
      status: FineSilverLotStatus.available,
      remainingFineMg: 925000,
    ),
  ];
  @override
  Future<List<FineSilverMovementRecord>> listMovements({
    required String businessId,
    String? depositId,
    String? customerId,
  }) async => const [];
  @override
  Future<FineSilverDepositLot> recordLotUsage({
    required String businessId,
    required String depositId,
    required FineSilverMovementType movementType,
    required int fineWeightMg,
    String? sourceType,
    String? sourceId,
    required String reason,
    String? notes,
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
    returnRepositoryProvider.overrideWithValue(_FakeReturnRepo()),
    fineSilverRepositoryProvider.overrideWithValue(_FakeFineSilverRepo()),
    silverRateRepositoryProvider.overrideWithValue(_EmptyRateRepo()),
    auditRepositoryProvider.overrideWithValue(_EmptyAuditRepo()),
    reportDataProvider.overrideWith(
      (ref, q) async => ReportTableData(
        title: q.type.label,
        columns: const ['Item', 'Amount'],
        rows: const [
          ['Sales Total', '₹1,35,975.00'],
        ],
        summaryNote: 'Invoices: 1 | Total Sales: ₹1,35,975.00',
      ),
    ),
  ];

  testWidgets('Returns, Fine Silver & Reports render cleanly on Windows', (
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

    final sidebar = find.byType(Scrollable).first;
    await tester.drag(sidebar, const Offset(0, -300));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Returns'));
    await tester.pumpAndSettle();
    expect(find.textContaining('RET-2627-W1-0001'), findsOneWidget);

    final fineNav = find.text('Fine Silver');
    await tester.scrollUntilVisible(
      fineNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(fineNav);
    await tester.pumpAndSettle();
    expect(find.textContaining('FSR-2627-W1-0001'), findsOneWidget);
    expect(find.textContaining('₹1,35,975.00'), findsOneWidget);

    final repNav = find.text('Reports');
    await tester.scrollUntilVisible(
      repNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(repNav);
    await tester.pumpAndSettle();
    expect(find.text('Sales Total'), findsOneWidget);
  });

  testWidgets('Phase 6 screens render without overflow on Android width', (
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
    await tester.drag(find.byType(ListView).first, const Offset(0, -250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Returns'));
    await tester.pumpAndSettle();
    expect(find.textContaining('RET-2627-W1-0001'), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -250));
    await tester.pumpAndSettle();
    final fineNav = find.text('Fine Silver');
    await tester.scrollUntilVisible(
      fineNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(fineNav);
    await tester.pumpAndSettle();
    expect(find.textContaining('FSR-2627-W1-0001'), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -350));
    await tester.pumpAndSettle();
    final repNav = find.text('Reports');
    await tester.scrollUntilVisible(
      repNav,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(repNav);
    await tester.pumpAndSettle();
    expect(find.text('Item: Sales Total'), findsOneWidget);
  });
}
