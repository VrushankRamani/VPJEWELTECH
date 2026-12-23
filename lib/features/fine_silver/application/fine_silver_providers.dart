import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/fine_silver.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_fine_silver_repository.dart';

final fineSilverRepositoryProvider = Provider<SqliteFineSilverRepository>((
  ref,
) {
  return SqliteFineSilverRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

final fineSilverSummaryProvider = FutureProvider<FineSilverBalanceSummary>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) {
    return const FineSilverBalanceSummary(
      totalFineWeightMg: 0,
      totalValuePaise: 0,
      lotCount: 0,
    );
  }
  return ref
      .watch(fineSilverRepositoryProvider)
      .getBalanceSummary(businessId: businessId);
});

final fineSilverDepositsProvider = FutureProvider<List<FineSilverDeposit>>((
  ref,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(fineSilverRepositoryProvider)
      .listDeposits(businessId: businessId);
});

final customerFineSilverDepositsProvider =
    FutureProvider.family<List<FineSilverDeposit>, String>((
      ref,
      customerId,
    ) async {
      final businessId = ref.watch(activeBusinessIdProvider).value;
      if (businessId == null) return const [];
      return ref
          .watch(fineSilverRepositoryProvider)
          .listDeposits(businessId: businessId, customerId: customerId);
    });
