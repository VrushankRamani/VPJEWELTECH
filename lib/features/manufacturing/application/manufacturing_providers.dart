import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_manufacturing_repository.dart';
import '../domain/manufacturing_models.dart';
import '../domain/manufacturing_repository.dart';

final manufacturingRepositoryProvider = Provider<ManufacturingRepository>((
  ref,
) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteManufacturingRepository(db.db);
});

final manufacturingSummaryProvider =
    FutureProvider.autoDispose<ManufacturingDashboardSummary>((ref) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) {
        return const ManufacturingDashboardSummary(
          totalBatches: 0,
          plannedBatches: 0,
          inProgressBatches: 0,
          completedBatches: 0,
          cancelledBatches: 0,
          totalRawConsumedFineMg: 0,
          totalFinishedGrossMg: 0,
          totalRecoverableScrapFineMg: 0,
        );
      }
      return ref
          .watch(manufacturingRepositoryProvider)
          .getSummary(active.business.id);
    });

typedef BatchListQuery = ({String searchQuery, BatchStatus? statusFilter});

final manufacturingBatchesProvider = FutureProvider.autoDispose
    .family<List<ProductionBatch>, BatchListQuery>((ref, query) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(manufacturingRepositoryProvider)
          .listBatches(
            businessId: active.business.id,
            searchQuery: query.searchQuery,
            statusFilter: query.statusFilter,
          );
    });

final manufacturingBatchDetailProvider = FutureProvider.autoDispose
    .family<ProductionBatch?, String>((ref, batchId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return null;
      return ref
          .watch(manufacturingRepositoryProvider)
          .getBatchById(businessId: active.business.id, batchId: batchId);
    });
