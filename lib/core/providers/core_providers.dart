import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/business_setup/data/sqlite_business_repository.dart';
import '../../shared/models/business_models.dart';
import '../../shared/repositories/app_settings_repository.dart';
import '../../shared/repositories/audit_repository.dart';
import '../../shared/repositories/business_repository.dart';
import '../../shared/repositories/sequence_repository.dart';
import '../database/app_database.dart';
import '../database/repositories/sqlite_app_settings_repository.dart';
import '../database/repositories/sqlite_audit_repository.dart';
import '../database/repositories/sqlite_sequence_repository.dart';
import '../services/logo_storage_service.dart';

/// Root SQLite database instance. Overridden at startup in `main()` and in tests.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError(
    'appDatabaseProvider must be overridden with an opened AppDatabase',
  );
});

final appSettingsRepositoryProvider = Provider<AppSettingsRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteAppSettingsRepository(db.db);
});

final businessRepositoryProvider = Provider<BusinessRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final appSettings = ref.watch(appSettingsRepositoryProvider);
  return SqliteBusinessRepository(db.db, appSettings);
});

final sequenceRepositoryProvider = Provider<SequenceRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteSequenceRepository(db.db);
});

final logoStorageServiceProvider = Provider<LogoStorageService>((ref) {
  return const LogoStorageService();
});

final auditRepositoryProvider = Provider<AuditRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteAuditRepository(db.db);
});

/// Manages the currently selected local business. Switching businesses updates
/// this state and forces dependent providers to reload strictly for the new
/// `business_id`.
class ActiveBusinessController extends AsyncNotifier<ActiveBusinessSummary?> {
  @override
  Future<ActiveBusinessSummary?> build() {
    return ref.watch(businessRepositoryProvider).loadActiveBusiness();
  }

  Future<ActiveBusinessSummary> createBusiness(
    CreateBusinessInput input,
  ) async {
    final repo = ref.read(businessRepositoryProvider);
    final created = await repo.createLocalBusinessWithOwner(input);
    state = AsyncData(created);
    ref.invalidate(businessesListProvider);
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
    return created;
  }

  Future<ActiveBusinessSummary> updateSettings(
    UpdateBusinessSettingsInput input,
  ) async {
    final current = state.value;
    if (current == null) {
      throw StateError('No active business selected.');
    }
    final repo = ref.read(businessRepositoryProvider);
    final deviceId = await ref
        .read(appSettingsRepositoryProvider)
        .getValue(AppSettingsRepository.keyDeviceId);
    final updated = await repo.updateBusinessAndSettings(
      businessId: current.business.id,
      profileId: current.profile.id,
      input: input,
      deviceId: deviceId,
    );
    state = AsyncData(updated);
    ref.invalidate(businessesListProvider);
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
    return updated;
  }

  Future<ActiveBusinessSummary> switchBusiness(String businessId) async {
    final repo = ref.read(businessRepositoryProvider);
    final switched = await repo.switchActiveBusiness(businessId);
    state = AsyncData(switched);
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
    return switched;
  }
}

final activeBusinessProvider =
    AsyncNotifierProvider<ActiveBusinessController, ActiveBusinessSummary?>(
      ActiveBusinessController.new,
    );

final businessesListProvider = FutureProvider<List<Business>>((ref) {
  return ref.watch(businessRepositoryProvider).listBusinesses();
});

final pendingOutboxCountProvider = FutureProvider<int>((ref) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) return 0;
  return ref
      .watch(businessRepositoryProvider)
      .countPendingOutbox(active.business.id);
});

final businessAuditLogsProvider = FutureProvider<List<AuditLogEntry>>((
  ref,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) return const [];
  return ref
      .watch(auditRepositoryProvider)
      .listForBusiness(active.business.id, limit: 20);
});
