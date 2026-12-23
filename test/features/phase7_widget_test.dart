import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/core/security/supabase_config.dart';
import 'package:silvershop_management/core/sync/sync_engine.dart';
import 'package:silvershop_management/core/sync/sync_providers.dart';
import 'package:silvershop_management/core/sync/sync_transport.dart';
import 'package:silvershop_management/core/widgets/app_shell.dart';
import 'package:silvershop_management/features/auth/presentation/auth_screen.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/features/settings/presentation/settings_screen.dart';
import 'package:silvershop_management/features/settings/presentation/sync_conflicts_screen.dart';
import 'package:silvershop_management/features/silver_rates/application/silver_rate_providers.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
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
  Future<UserProfile?> getLocalOwnerProfile() async => const UserProfile(
    id: 'owner-1',
    fullName: 'Owner',
    createdAt: '2026-12-01T00:00:00Z',
    updatedAt: '2026-12-01T00:00:00Z',
  );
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

class _FakeConflictEngine implements SyncEngine {
  String? resolvedId;
  String? resolvedChoice;
  String? resolvedNotes;

  @override
  Future<void> resolveConflict({
    required String businessId,
    required String conflictId,
    required String resolution,
    required String notes,
    String? actorProfileId,
  }) async {
    resolvedId = conflictId;
    resolvedChoice = resolution;
    resolvedNotes = notes;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('AppShell shows honest Local only / Conflict sync badges', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('local-scope'),
        overrides: [
          businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
          activeBusinessSettingsProvider.overrideWith((_) async => null),
          latestSilverRateProvider.overrideWith((_) async => null),
          supabaseInitializedProvider.overrideWithValue(false),
          supabaseClientProvider.overrideWithValue(null),
          syncHealthProvider.overrideWith(
            (_) async => const SyncHealthSummary(
              pendingCount: 3,
              failedCount: 0,
              conflictCount: 0,
            ),
          ),
        ],
        child: const MaterialApp(
          home: AppShell(location: '/dashboard', child: SizedBox()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Local only • 3'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('conflict-scope'),
        overrides: [
          businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
          activeBusinessSettingsProvider.overrideWith((_) async => null),
          latestSilverRateProvider.overrideWith((_) async => null),
          supabaseInitializedProvider.overrideWithValue(false),
          supabaseClientProvider.overrideWithValue(null),
          syncHealthProvider.overrideWith(
            (_) async => const SyncHealthSummary(
              pendingCount: 1,
              failedCount: 0,
              conflictCount: 2,
            ),
          ),
        ],
        child: const MaterialApp(
          home: AppShell(location: '/dashboard', child: SizedBox()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Conflict (2)'), findsOneWidget);
  });

  testWidgets('SettingsScreen Sync now shows honest local-mode feedback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('conflict-scope'),
        overrides: [
          businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
          supabaseInitializedProvider.overrideWithValue(false),
          supabaseClientProvider.overrideWithValue(null),
          syncTransportProvider.overrideWithValue(null),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );
    await tester.pumpAndSettle();

    final syncBtn = find.text('Sync now');
    await tester.ensureVisible(syncBtn);
    await tester.tap(syncBtn);
    await tester.pumpAndSettle();

    expect(find.textContaining('Running in local mode'), findsOneWidget);
    expect(find.text('Conflict Review (0)'), findsOneWidget);
    expect(find.text('Cloud Account'), findsOneWidget);
  });

  testWidgets('AuthScreen shows Local Mode when Supabase is unconfigured', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('conflict-scope'),
        overrides: [
          businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
          supabaseConfigProvider.overrideWithValue(
            const SupabaseConfig(url: '', anonKey: ''),
          ),
          supabaseInitializedProvider.overrideWithValue(false),
          supabaseClientProvider.overrideWithValue(null),
        ],
        child: const MaterialApp(home: AuthScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Local Mode (Supabase not configured)'), findsOneWidget);
    expect(find.textContaining('--dart-define=SUPABASE_URL='), findsOneWidget);
  });

  testWidgets(
    'SyncConflictsScreen displays both payloads and resolves with audit notes',
    (tester) async {
      final fakeEngine = _FakeConflictEngine();
      final conflict = SyncConflictRecord(
        id: 'cf-1',
        businessId: 'biz-1',
        entityType: 'customers',
        entityId: 'cust-1',
        localPayloadJson: jsonEncode({'business_name': 'Local Name'}),
        serverPayloadJson: jsonEncode({'business_name': 'Server Name'}),
        conflictReason: 'server_version_diverged',
        status: 'open',
        createdAt: '2026-12-22T09:00:00Z',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(_FakeBizRepo()),
            syncConflictsProvider.overrideWith((_) async => [conflict]),
            syncEngineProvider.overrideWithValue(fakeEngine),
            syncHealthProvider.overrideWith(
              (_) async => const SyncHealthSummary(
                pendingCount: 0,
                failedCount: 0,
                conflictCount: 1,
              ),
            ),
            auditLogCountProvider.overrideWith((_) async => 1),
          ],
          child: const MaterialApp(home: SyncConflictsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Local Name'), findsOneWidget);
      expect(find.textContaining('Server Name'), findsOneWidget);

      await tester.tap(find.text('Keep Local'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField),
        'Confirmed latest phone name with owner',
      );
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(fakeEngine.resolvedId, 'cf-1');
      expect(fakeEngine.resolvedChoice, 'local');
      expect(
        fakeEngine.resolvedNotes,
        'Confirmed latest phone name with owner',
      );
    },
  );
}
