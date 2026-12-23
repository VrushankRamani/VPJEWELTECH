import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/app/app.dart';
import 'package:silvershop_management/core/database/app_settings_keys.dart';
import 'package:silvershop_management/core/security/local_pin_lock_service.dart';
import 'package:silvershop_management/core/security/supabase_config.dart';
import 'package:silvershop_management/core/sync/sync_providers.dart';
import 'package:silvershop_management/features/auth/presentation/auth_screen.dart';
import 'package:silvershop_management/features/business_setup/application/business_providers.dart';
import 'package:silvershop_management/shared/models/business.dart';
import 'package:silvershop_management/shared/models/business_settings.dart';
import 'package:silvershop_management/shared/models/user_profile.dart';
import 'package:silvershop_management/shared/repositories/business_repository.dart';

class _InMemoryBizRepo implements BusinessRepository {
  final Map<String, String> settingsStore = {};
  final List<Business> bizList = [
    const Business(
      id: 'biz-1',
      name: 'VP Silver Works',
      createdAt: '2026-12-23T00:00:00Z',
      updatedAt: '2026-12-23T00:00:00Z',
    ),
  ];

  @override
  Future<String?> getAppSetting(String key) async => settingsStore[key];
  @override
  Future<void> setAppSetting(String key, String value) async =>
      settingsStore[key] = value;
  @override
  Future<List<Business>> listBusinesses() async => bizList;
  @override
  Future<Business?> getBusinessById(String businessId) async => bizList.first;
  @override
  Future<BusinessSettings?> getSettings(String businessId) async =>
      const BusinessSettings(
        businessId: 'biz-1',
        createdAt: '2026-12-23T00:00:00Z',
        updatedAt: '2026-12-23T00:00:00Z',
      );
  @override
  Future<UserProfile?> getLocalOwnerProfile() async => null;
  @override
  Future<String?> getActiveBusinessId() async => 'biz-1';
  @override
  Future<void> setActiveBusinessId(String businessId) async {}
  @override
  Future<String> getDeviceSeriesCode() async => 'D1';
  @override
  Future<void> setDeviceSeriesCode(String code) async {}
  @override
  Future<SyncHealthSummary> getSyncHealth({String? businessId}) async =>
      const SyncHealthSummary(pendingCount: 0, failedCount: 0, conflictCount: 0);
  @override
  Future<int> getAuditLogCount(String businessId) async => 0;
  @override
  Future<Business> createBusiness(CreateBusinessInput input) =>
      throw UnimplementedError();
  @override
  Future<Business> updateBusiness(Business business, {String? actorProfileId}) =>
      throw UnimplementedError();
  @override
  Future<BusinessSettings> updateSettings(
    BusinessSettings settings, {
    String? actorProfileId,
  }) => throw UnimplementedError();
}

void main() {
  group('LocalPinLockService', () {
    test('stores salted hash (never plaintext), verifies, and disables cleanly', () async {
      final repo = _InMemoryBizRepo();
      const service = LocalPinLockService(iterations: 100);
      expect(await service.isPinEnabled(repo), isFalse);
      expect(LocalPinLockService.validatePinFormat('12'), isNotNull);
      expect(LocalPinLockService.validatePinFormat('12a4'), isNotNull);
      expect(LocalPinLockService.validatePinFormat('123456'), isNull);

      await service.setPin(repo, '2580');
      expect(await service.isPinEnabled(repo), isTrue);
      expect(repo.settingsStore[AppSettingsKeys.localPinHash], isNot('2580'));
      expect(
        repo.settingsStore[AppSettingsKeys.localPinHash]!.contains('2580'),
        isFalse,
      );
      expect(await service.verifyPin(repo, '2580'), isTrue);
      expect(await service.verifyPin(repo, '9999'), isFalse);

      await service.disablePin(repo);
      expect(await service.isPinEnabled(repo), isFalse);
    });
  });

  group('VPJEWELTECH AuthScreen & launch gate', () {
    testWidgets('shows branded VPJEWELTECH Local Mode with PIN setup and Continue Offline', (
      tester,
    ) async {
      final repo = _InMemoryBizRepo();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(repo),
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

      expect(find.text('VPJEWELTECH'), findsOneWidget);
      expect(find.text('Local Mode (Supabase not configured)'), findsOneWidget);
      expect(find.text('Continue Offline'), findsOneWidget);
      expect(find.text('Set Offline PIN'), findsOneWidget);
    });

    testWidgets('redirects to /auth PIN unlock screen when local PIN is enabled and locked', (
      tester,
    ) async {
      final repo = _InMemoryBizRepo();
      const pinService = LocalPinLockService(iterations: 100);
      await pinService.setPin(repo, '4321');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            businessRepositoryProvider.overrideWithValue(repo),
            localPinLockServiceProvider.overrideWithValue(pinService),
            supabaseConfigProvider.overrideWithValue(
              const SupabaseConfig(url: '', anonKey: ''),
            ),
            supabaseInitializedProvider.overrideWithValue(false),
            supabaseClientProvider.overrideWithValue(null),
          ],
          child: const SilverWholesaleApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Unlock VPJEWELTECH'), findsOneWidget);
      expect(find.text('Sign in with Cloud Account instead'), findsNothing);
      expect(
        find.text('Forgot PIN? Reset with Account Password'),
        findsOneWidget,
      );

      // Tapping Forgot PIN opens the password-verification reset view cleanly.
      await tester.tap(find.text('Forgot PIN? Reset with Account Password'));
      await tester.pumpAndSettle();
      expect(find.text('Reset Offline PIN'), findsOneWidget);
      expect(find.text('Back to PIN Unlock'), findsOneWidget);
      await tester.tap(find.text('Back to PIN Unlock'));
      await tester.pumpAndSettle();
      expect(find.text('Unlock VPJEWELTECH'), findsOneWidget);

      // Wrong PIN stays locked with remaining attempts message.
      await tester.enterText(find.byType(TextField), '0000');
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Incorrect PIN'), findsOneWidget);
      expect(find.text('Unlock VPJEWELTECH'), findsOneWidget);

      // Correct PIN unlocks cleanly.
      await tester.enterText(find.byType(TextField), '4321');
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();
      expect(find.text('Unlock VPJEWELTECH'), findsNothing);
    });
  });
}
