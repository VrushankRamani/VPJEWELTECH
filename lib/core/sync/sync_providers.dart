import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/business_setup/application/business_providers.dart';
import '../../shared/models/user_role.dart';
import '../security/supabase_config.dart';
import 'supabase_sync_transport.dart';
import 'sync_engine.dart';
import 'sync_transport.dart';

/// Overridden in `main.dart` with `--dart-define` Supabase configuration.
final supabaseConfigProvider = Provider<SupabaseConfig>(
  (ref) => SupabaseConfig.fromEnvironment(),
);

/// True only if `Supabase.initialize(...)` completed cleanly at startup.
final supabaseInitializedProvider = Provider<bool>((ref) => false);

/// Holds any non-fatal error encountered while attempting optional Supabase init.
final supabaseInitErrorProvider = Provider<String?>((ref) => null);

/// Returns the active [SupabaseClient] when configured and initialized.
final supabaseClientProvider = Provider<SupabaseClient?>((ref) {
  final initialized = ref.watch(supabaseInitializedProvider);
  if (!initialized) return null;
  try {
    return Supabase.instance.client;
  } catch (_) {
    return null;
  }
});

/// Emits current authenticated Supabase user (or null in local mode).
final supabaseAuthUserProvider = StreamProvider<User?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return const Stream<User?>.empty();
  return client.auth.onAuthStateChange
      .map((state) => state.session?.user)
      .distinct();
});

/// Returns a [SyncTransport] when Supabase is initialized and user is signed in.
final syncTransportProvider = Provider<SyncTransport?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return null;
  final user =
      ref.watch(supabaseAuthUserProvider).value ?? client.auth.currentUser;
  if (user == null) return null;
  return SupabaseSyncTransport(client: client);
});

/// Resolves the active user's [BusinessRole] for the selected business.
///
/// - In local-only mode (no cloud user signed in), returns [BusinessRole.owner].
/// - When signed in to Supabase, reads `business_members.role` for the active
///   business. If no cloud membership row exists yet (pre-bootstrap), returns
///   [BusinessRole.owner] so local setup remains usable; if lookup errors,
///   fails closed to [BusinessRole.employee] for privileged settings actions.
final activeBusinessRoleProvider = FutureProvider<BusinessRole>((ref) async {
  final client = ref.watch(supabaseClientProvider);
  final user =
      ref.watch(supabaseAuthUserProvider).value ?? client?.auth.currentUser;
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (client == null || user == null || businessId == null) {
    return BusinessRole.owner;
  }
  try {
    final row = await client
        .from('business_members')
        .select('role, is_active')
        .eq('business_id', businessId)
        .eq('profile_id', user.id)
        .maybeSingle();
    if (row == null) return BusinessRole.owner;
    if (row['is_active'] == false) return BusinessRole.employee;
    return BusinessRole.fromDb(row['role'] as String?);
  } catch (_) {
    return BusinessRole.employee;
  }
});

/// Provides the local-first [SyncEngine].
final syncEngineProvider = Provider<SyncEngine>((ref) {
  return SyncEngine(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

/// Tracks network hint changes only (actual sync is always probe-gated).
final connectivityHintProvider = StreamProvider<List<ConnectivityResult>>((
  ref,
) {
  return Connectivity().onConnectivityChanged;
});

/// Lists sync conflicts for the currently active business.
final syncConflictsProvider = FutureProvider<List<SyncConflictRecord>>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref.watch(syncEngineProvider).listConflicts(businessId);
});

/// High-level status label shown in the top app bar and Settings.
enum SyncBadgeState { localOnly, pending, synced, failed, conflict, syncing }

class SyncController extends Notifier<SyncRunReport?> {
  bool _isSyncing = false;

  bool get isSyncing => _isSyncing;

  @override
  SyncRunReport? build() => null;

  /// Triggers a manual sync cycle for the active business.
  Future<SyncRunReport> syncNow({bool ignoreBackoff = true}) async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    final transport = ref.read(syncTransportProvider);
    final clock = ref.read(appClockProvider);

    if (businessId == null) {
      final report = SyncRunReport(
        probed: false,
        errorMessage: 'No active business selected.',
        completedAt: clock.nowIsoUtc(),
      );
      state = report;
      return report;
    }

    if (transport == null) {
      final report = SyncRunReport(
        probed: false,
        errorMessage:
            'Running in local mode (Supabase not configured or not signed in).',
        completedAt: clock.nowIsoUtc(),
      );
      state = report;
      return report;
    }

    if (_isSyncing) {
      return state ??
          SyncRunReport(
            probed: true,
            errorMessage: 'Sync already in progress.',
            completedAt: clock.nowIsoUtc(),
          );
    }

    _isSyncing = true;
    try {
      final report = await ref
          .read(syncEngineProvider)
          .syncBusiness(
            businessId: businessId,
            transport: transport,
            ignoreBackoff: ignoreBackoff,
          );
      state = report;
      ref.invalidate(syncHealthProvider);
      ref.invalidate(syncConflictsProvider);
      ref.invalidate(auditLogCountProvider);
      return report;
    } finally {
      _isSyncing = false;
    }
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncRunReport?>(
  SyncController.new,
);
