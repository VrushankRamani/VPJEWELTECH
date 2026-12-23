import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/app/router/nav_destinations.dart';
import 'package:silvershop_management/core/widgets/app_shell.dart';
import 'package:silvershop_management/core/sync/sync_providers.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/customers/application/customer_providers.dart';
import 'package:silvershop_management/features/customers/presentation/customers_screen.dart';
import 'package:silvershop_management/features/reports/application/reports_providers.dart';
import 'package:silvershop_management/features/reports/data/sqlite_reports_repository.dart';
import 'package:silvershop_management/features/reports/presentation/reports_screen.dart';
import 'package:silvershop_management/features/settings/presentation/backup_restore_card.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/core/services/backup_providers.dart';
import 'package:silvershop_management/core/services/backup_service.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/customer.dart';
import 'package:silvershop_management/shared/models/user_profile.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';

class _FakeBizRepo implements BusinessRepository {
  final biz = const Business(
    id: 'biz-1',
    name: 'Test Silver Co',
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
  Future<int> getAuditLogCount(String businessId) async => 1;
}

void main() {
  test(
    'All 14+ navigation destinations are implemented (zero planned stubs)',
    () {
      for (final dest in appNavDestinations) {
        expect(
          dest.isImplemented,
          isTrue,
          reason: '${dest.label} should be implemented in Phase 8',
        );
      }
    },
  );

  testWidgets(
    'ReportsScreen displays report selector, summaries, and export actions',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const sampleReport = ReportTableData(
        type: ReportType.salesByPeriod,
        title: 'Sales by Day',
        dateRangeLabel: 'All dates',
        headers: ['Period', 'Invoices', 'Total'],
        rows: [
          ['2026-12-22', '2', 'Rs. 51500.00'],
        ],
        summary: [MapEntry('Total Sales', 'Rs. 51500.00')],
        footnote: 'Confirm GST format with your accountant.',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
            activeReportDataProvider.overrideWith((_) async => sampleReport),
          ],
          child: const MaterialApp(home: Scaffold(body: ReportsScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sales by Day (All dates)'), findsOneWidget);
      expect(find.text('Total Sales: Rs. 51500.00'), findsOneWidget);
      expect(find.text('Preview / Print'), findsOneWidget);
      expect(find.text('Save PDF'), findsOneWidget);
      expect(find.text('Share PDF'), findsOneWidget);
      expect(find.text('Export CSV'), findsOneWidget);
      expect(
        find.textContaining('Confirm GST format with your accountant'),
        findsOneWidget,
      );
    },
  );

  testWidgets('BackupRestoreCard displays offline warning & controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
          autoBackupConfigProvider.overrideWith(
            (_) async => const AutoBackupConfig(enabled: false),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: BackupRestoreCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Local Backup & Restore (Offline-Safe)'), findsOneWidget);
    expect(
      find.textContaining('Cloud sync is NOT a guaranteed backup'),
      findsOneWidget,
    );
    expect(find.text('Backup & Export'), findsOneWidget);
    expect(find.text('Restore Backup'), findsOneWidget);
  });

  testWidgets(
    'Narrow phone (360x480 keyboard open) has zero pixel overflow on Customers empty state and shows full title',
    (tester) async {
      tester.view.physicalSize = const Size(360, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
            activeBusinessSettingsProvider.overrideWith((_) async => null),
            latestSilverRateProvider.overrideWith((_) async => null),
            supabaseInitializedProvider.overrideWithValue(false),
            supabaseClientProvider.overrideWithValue(null),
            customersListProvider.overrideWith((_) async => const <Customer>[]),
          ],
          child: const MaterialApp(
            home: AppShell(location: '/customers', child: CustomersScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Customers'),
        ),
        findsOneWidget,
      );
      expect(find.text('No customers yet'), findsOneWidget);
    },
  );
}
