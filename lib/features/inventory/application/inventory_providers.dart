import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/stock_movement.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_inventory_repository.dart';

final inventoryRepositoryProvider = Provider<SqliteInventoryRepository>((ref) {
  return SqliteInventoryRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

final stockSummaryProvider = FutureProvider<Map<StockBucket, StockBalance>>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const {};
  return ref
      .watch(inventoryRepositoryProvider)
      .getBucketSummary(businessId: businessId);
});

final finishedStockByProductProvider = FutureProvider<List<StockBalance>>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(inventoryRepositoryProvider)
      .getFinishedStockByProduct(businessId: businessId);
});

final stockMovementsProvider = FutureProvider<List<StockMovement>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(inventoryRepositoryProvider)
      .listMovements(businessId: businessId);
});
