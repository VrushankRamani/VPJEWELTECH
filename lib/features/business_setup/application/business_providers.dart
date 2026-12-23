import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/business.dart';
import '../../../shared/models/business_settings.dart';
import '../../../shared/models/user_profile.dart';
import '../../../shared/repositories/business_repository.dart';
import '../data/sqlite_business_repository.dart';

/// Overridden at app startup with the opened SQLite [AppDatabase].
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError(
    'appDatabaseProvider must be overridden in ProviderScope.',
  );
});

final idGeneratorProvider = Provider<IdGenerator>((ref) => IdGenerator());

final appClockProvider = Provider<AppClock>((ref) => const AppClock());

final mutationRecorderProvider = Provider<LocalMutationRecorder>((ref) {
  return LocalMutationRecorder(
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
  );
});

final businessRepositoryProvider = Provider<BusinessRepository>((ref) {
  return SqliteBusinessRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

/// Holds all active local businesses and supports creating/switching them.
final businessesProvider =
    AsyncNotifierProvider<BusinessesNotifier, List<Business>>(
      BusinessesNotifier.new,
    );

class BusinessesNotifier extends AsyncNotifier<List<Business>> {
  @override
  Future<List<Business>> build() {
    return ref.watch(businessRepositoryProvider).listBusinesses();
  }

  Future<Business> createBusiness(CreateBusinessInput input) async {
    final repo = ref.read(businessRepositoryProvider);
    final created = await repo.createBusiness(input);
    final updatedList = await repo.listBusinesses();
    state = AsyncData(updatedList);
    ref.read(activeBusinessIdProvider.notifier).setId(created.id);
    ref.invalidate(activeBusinessSettingsProvider);
    ref.invalidate(syncHealthProvider);
    ref.invalidate(deviceSeriesCodeProvider);
    ref.invalidate(localOwnerProfileProvider);
    return created;
  }

  Future<Business> updateBusiness(Business business) async {
    final repo = ref.read(businessRepositoryProvider);
    final owner = await repo.getLocalOwnerProfile();
    final updated = await repo.updateBusiness(
      business,
      actorProfileId: owner?.id,
    );
    final updatedList = await repo.listBusinesses();
    state = AsyncData(updatedList);
    ref.invalidate(syncHealthProvider);
    return updated;
  }
}

/// Holds the currently selected active business ID persisted in `app_settings`.
final activeBusinessIdProvider =
    AsyncNotifierProvider<ActiveBusinessIdNotifier, String?>(
      ActiveBusinessIdNotifier.new,
    );

class ActiveBusinessIdNotifier extends AsyncNotifier<String?> {
  @override
  Future<String?> build() async {
    final repo = ref.watch(businessRepositoryProvider);
    final saved = await repo.getActiveBusinessId();
    if (saved != null) {
      final business = await repo.getBusinessById(saved);
      if (business != null && business.isActive) return saved;
    }
    final all = await repo.listBusinesses();
    if (all.isNotEmpty) {
      await repo.setActiveBusinessId(all.first.id);
      return all.first.id;
    }
    return null;
  }

  void setId(String businessId) {
    state = AsyncData(businessId);
  }

  Future<void> switchTo(String businessId) async {
    await ref.read(businessRepositoryProvider).setActiveBusinessId(businessId);
    state = AsyncData(businessId);
    ref.invalidate(activeBusinessSettingsProvider);
    ref.invalidate(syncHealthProvider);
  }
}

final activeBusinessProvider = Provider<Business?>((ref) {
  final id = ref.watch(activeBusinessIdProvider).value;
  final list = ref.watch(businessesProvider).value;
  if (id == null || list == null) return null;
  for (final business in list) {
    if (business.id == id) return business;
  }
  return list.isNotEmpty ? list.first : null;
});

final activeBusinessSettingsProvider = FutureProvider<BusinessSettings?>((
  ref,
) async {
  final id = ref.watch(activeBusinessIdProvider).value;
  if (id == null) return null;
  return ref.watch(businessRepositoryProvider).getSettings(id);
});

final localOwnerProfileProvider = FutureProvider<UserProfile?>((ref) async {
  return ref.watch(businessRepositoryProvider).getLocalOwnerProfile();
});

final deviceSeriesCodeProvider = FutureProvider<String>((ref) async {
  return ref.watch(businessRepositoryProvider).getDeviceSeriesCode();
});

final syncHealthProvider = FutureProvider<SyncHealthSummary>((ref) async {
  final id = ref.watch(activeBusinessIdProvider).value;
  return ref.watch(businessRepositoryProvider).getSyncHealth(businessId: id);
});

final auditLogCountProvider = FutureProvider<int>((ref) async {
  final id = ref.watch(activeBusinessIdProvider).value;
  if (id == null) return 0;
  return ref.watch(businessRepositoryProvider).getAuditLogCount(id);
});
