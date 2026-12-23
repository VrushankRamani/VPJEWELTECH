import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_packing_repository.dart';
import '../domain/packing_models.dart';
import '../domain/packing_repository.dart';

final packingRepositoryProvider = Provider<PackingRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqlitePackingRepository(db.db);
});

final packableOutputsProvider =
    FutureProvider.autoDispose<List<PackableOutputSummary>>((ref) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(packingRepositoryProvider)
          .listPackableOutputs(active.business.id);
    });

final packingRecordsProvider = FutureProvider.autoDispose<List<PackingRecord>>((
  ref,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) return const [];
  return ref
      .watch(packingRepositoryProvider)
      .listPackingRecords(businessId: active.business.id);
});
