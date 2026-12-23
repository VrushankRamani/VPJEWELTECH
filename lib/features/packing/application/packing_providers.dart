import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/packing_record.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_packing_repository.dart';

final packingRepositoryProvider = Provider<SqlitePackingRepository>((ref) {
  return SqlitePackingRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

final packingRecordsProvider = FutureProvider<List<PackingRecord>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(packingRepositoryProvider)
      .listPackingRecords(businessId: businessId);
});
