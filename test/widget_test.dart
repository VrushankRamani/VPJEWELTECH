import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/app/app.dart';
import 'package:vp_silver_wholesale/core/providers/core_providers.dart';
import 'package:vp_silver_wholesale/core/security/roles.dart';
import 'package:vp_silver_wholesale/features/dashboard/application/dashboard_providers.dart';
import 'package:vp_silver_wholesale/features/dashboard/data/sqlite_dashboard_repository.dart';
import 'package:vp_silver_wholesale/features/dashboard/domain/dashboard_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/application/silver_rate_providers.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_models.dart';
import 'package:vp_silver_wholesale/features/silver_rates/domain/silver_rate_repository.dart';
import 'package:vp_silver_wholesale/shared/models/business_models.dart';
import 'package:vp_silver_wholesale/shared/repositories/audit_repository.dart';
import 'package:vp_silver_wholesale/shared/repositories/business_repository.dart';

class _FakeBusinessRepository implements BusinessRepository {
  _FakeBusinessRepository({this.active});

  ActiveBusinessSummary? active;

  @override
  Future<int> countPendingOutbox(String businessId) async => 2;

  @override
  Future<ActiveBusinessSummary> createLocalBusinessWithOwner(
    CreateBusinessInput input,
  ) async {
    throw UnimplementedError();
  }

  @override
  Future<RegisteredDevice?> getCurrentDevice(String businessId) async =>
      active?.device;

  @override
  Future<BusinessSettings?> getSettings(String businessId) async =>
      active?.settings;

  @override
  Future<List<Business>> listBusinesses() async =>
      active == null ? const [] : [active!.business];

  @override
  Future<ActiveBusinessSummary?> loadActiveBusiness() async => active;

  @override
  Future<ActiveBusinessSummary> switchActiveBusiness(String businessId) async {
    return active!;
  }

  @override
  Future<ActiveBusinessSummary> updateBusinessAndSettings({
    required String businessId,
    required String profileId,
    required UpdateBusinessSettingsInput input,
    String? deviceId,
  }) async {
    return active!;
  }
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

class _FakeDashboardRepo implements DashboardRepository {
  @override
  Future<DashboardSummary> loadSummary({
    required String businessId,
    required DateTime fromDate,
    required DateTime toDate,
    DateTime? now,
  }) async => DashboardSummary.empty;
}

class _FakeAuditRepository implements AuditRepository {
  @override
  Future<List<AuditLogEntry>> listForBusiness(
    String businessId, {
    int limit = 50,
  }) async {
    return [
      AuditLogEntry(
        id: 'audit-1',
        businessId: businessId,
        action: 'business.created',
        entityType: 'businesses',
        entityId: businessId,
        createdAt: '2026-12-22T04:00:00Z',
      ),
    ];
  }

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

ActiveBusinessSummary _sampleSummary(String name, String deviceCode) {
  const now = '2026-12-22T04:00:00Z';
  return ActiveBusinessSummary(
    business: Business(
      id: 'biz-1',
      name: name,
      city: 'Jodhpur',
      createdAt: now,
      updatedAt: now,
    ),
    profile: const UserProfile(
      id: 'prof-1',
      fullName: 'Vrushank',
      createdAt: now,
      updatedAt: now,
    ),
    role: BusinessRole.owner,
    settings: const BusinessSettings(
      id: 'set-1',
      businessId: 'biz-1',
      createdAt: now,
      updatedAt: now,
    ),
    device: RegisteredDevice(
      id: 'dev-1',
      businessId: 'biz-1',
      deviceUuid: 'uuid-1',
      deviceCode: deviceCode,
      deviceName: 'Test Device',
      platform: DevicePlatform.windows,
      createdAt: now,
      updatedAt: now,
    ),
  );
}

void main() {
  testWidgets('redirects to local business setup when database is empty', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          businessRepositoryProvider.overrideWithValue(
            _FakeBusinessRepository(),
          ),
          silverRateRepositoryProvider.overrideWithValue(_FakeRateRepo()),
          auditRepositoryProvider.overrideWithValue(_FakeAuditRepository()),
        ],
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Local Business Setup'), findsOneWidget);
    expect(find.text('Save & Enter Workspace'), findsOneWidget);
  });

  testWidgets(
    'Windows wide layout shows sidebar with 14 modules and no Suppliers item',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(
              _FakeBusinessRepository(
                active: _sampleSummary('Shree Silver House', 'W1'),
              ),
            ),
            dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepo()),
            silverRateRepositoryProvider.overrideWithValue(_FakeRateRepo()),
            auditRepositoryProvider.overrideWithValue(_FakeAuditRepository()),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Shree Silver House'), findsWidgets);
      expect(find.text("Today's Sales"), findsOneWidget);
      expect(find.text('Outstanding Dues'), findsOneWidget);
      expect(find.text('Stock / Customer Metal'), findsOneWidget);
      expect(find.text('Orders in Queue'), findsOneWidget);
      expect(find.text('Needs Attention'), findsOneWidget);
      expect(find.text('Update Rate'), findsWidgets);
      expect(find.text('Suppliers'), findsNothing);
      expect(find.text('SALES & BILLING'), findsOneWidget);
      expect(find.text('KARKHANA & STOCK'), findsOneWidget);
      expect(find.text('Billing'), findsOneWidget);

      final settingsNav = find.text('Settings');
      await tester.scrollUntilVisible(
        settingsNav,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(settingsNav);
      await tester.pumpAndSettle();
      expect(find.text('Local Backup & Restore'), findsOneWidget);
    },
  );

  testWidgets('Android compact layout renders bottom navigation bar cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          businessRepositoryProvider.overrideWithValue(
            _FakeBusinessRepository(
              active: _sampleSummary('Mobile Silver Co', 'A1'),
            ),
          ),
          dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepo()),
          silverRateRepositoryProvider.overrideWithValue(_FakeRateRepo()),
          auditRepositoryProvider.overrideWithValue(_FakeAuditRepository()),
        ],
        child: const SilverWholesaleApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text("Today's Sales"), findsOneWidget);
  });
}
