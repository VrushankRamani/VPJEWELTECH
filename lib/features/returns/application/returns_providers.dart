import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/returns.dart';
import '../../business_setup/application/business_providers.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../ledger/application/ledger_providers.dart';
import '../data/sqlite_returns_repository.dart';

final returnsRepositoryProvider = Provider<SqliteReturnsRepository>((ref) {
  return SqliteReturnsRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
    inventoryRepository: ref.watch(inventoryRepositoryProvider),
    ledgerRepository: ref.watch(ledgerRepositoryProvider),
  );
});

final returnsListProvider = FutureProvider<List<ProductReturn>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(returnsRepositoryProvider)
      .listReturns(businessId: businessId);
});
