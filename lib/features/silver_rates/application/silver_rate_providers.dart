import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/silver_rate.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_silver_rate_repository.dart';

final silverRateRepositoryProvider = Provider<SqliteSilverRateRepository>((
  ref,
) {
  return SqliteSilverRateRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

final latestSilverRateProvider = FutureProvider<SilverRate?>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return null;
  return ref
      .watch(silverRateRepositoryProvider)
      .getLatestActiveRate(businessId: businessId);
});

final silverRateHistoryProvider = FutureProvider<List<SilverRate>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(silverRateRepositoryProvider)
      .listRateHistory(businessId: businessId);
});

final rateRulesProvider = FutureProvider<List<RateRule>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(silverRateRepositoryProvider)
      .listRateRules(businessId: businessId);
});

final rateLocksProvider = FutureProvider<List<RateLock>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(silverRateRepositoryProvider)
      .listRateLocks(businessId: businessId);
});
