import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/auth/application/auth_controller.dart';
import '../providers/core_providers.dart';
import 'sync_engine.dart';
import 'sync_models.dart';
import 'sync_transport.dart';

final syncTransportProvider = Provider<SyncTransport>((ref) {
  final auth = ref.watch(cloudAuthControllerProvider);
  if (!auth.isSignedIn) {
    return const NoopSyncTransport();
  }
  try {
    return SupabaseSyncTransport(Supabase.instance.client);
  } catch (_) {
    return const NoopSyncTransport();
  }
});

final syncEngineProvider = Provider<SyncEngine>((ref) {
  return SyncEngine(
    ref.watch(appDatabaseProvider).db,
    ref.watch(syncTransportProvider),
  );
});

final syncStatusSnapshotProvider = FutureProvider<SyncStatusSnapshot>((
  ref,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) {
    return const SyncStatusSnapshot(
      isCloudConfigured: false,
      pendingCount: 0,
      failedCount: 0,
      conflictCount: 0,
    );
  }
  return ref.watch(syncEngineProvider).getSnapshot(active.business.id);
});

final openSyncConflictsProvider = FutureProvider<List<SyncConflictRecord>>((
  ref,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) return const [];
  return ref.watch(syncEngineProvider).listOpenConflicts(active.business.id);
});

final failedOutboxEventsProvider = FutureProvider<List<OutboxEventRecord>>((
  ref,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) return const [];
  return ref.watch(syncEngineProvider).listFailedEvents(active.business.id);
});
