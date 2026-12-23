import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/manufacturing.dart';
import '../../business_setup/application/business_providers.dart';
import '../../inventory/application/inventory_providers.dart';
import '../data/sqlite_manufacturing_repository.dart';

final manufacturingRepositoryProvider = Provider<SqliteManufacturingRepository>(
  (ref) {
    return SqliteManufacturingRepository(
      database: ref.watch(appDatabaseProvider),
      idGenerator: ref.watch(idGeneratorProvider),
      clock: ref.watch(appClockProvider),
      mutationRecorder: ref.watch(mutationRecorderProvider),
      inventoryRepository: ref.watch(inventoryRepositoryProvider),
    );
  },
);

final productionBatchesProvider = FutureProvider<List<ProductionBatch>>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(manufacturingRepositoryProvider)
      .listBatches(businessId: businessId);
});
