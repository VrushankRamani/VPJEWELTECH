import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_silver_rate_repository.dart';
import '../domain/silver_rate_models.dart';
import '../domain/silver_rate_provider.dart';
import '../domain/silver_rate_repository.dart';

final silverRateRepositoryProvider = Provider<SilverRateRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteSilverRateRepository(db.db);
});

/// Phase 3 defaults strictly to manual rate entry until a legitimate free API
/// is verified and approved (`OQ-BIZ-01`).
final silverRateExternalProvider = Provider<SilverRateProvider>((ref) {
  return const ManualOnlyRateProvider();
});

final silverRateDashboardProvider =
    FutureProvider.autoDispose<SilverRateDashboardSummary>((ref) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) {
        return const SilverRateDashboardSummary(
          currentRate: null,
          previousRate: null,
          freshness: RateFreshnessStatus.unavailable,
        );
      }
      return ref
          .watch(silverRateRepositoryProvider)
          .getDashboardSummary(
            businessId: active.business.id,
            staleThresholdHours: active.settings.staleRateThresholdHours,
          );
    });

typedef RateHistoryQuery = ({
  String sourceQuery,
  DateTime? fromDate,
  DateTime? toDate,
});

final silverRateHistoryProvider = FutureProvider.autoDispose
    .family<List<SilverRateRecord>, RateHistoryQuery>((ref, query) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(silverRateRepositoryProvider)
          .listHistory(
            businessId: active.business.id,
            sourceQuery: query.sourceQuery,
            fromDate: query.fromDate,
            toDate: query.toDate,
          );
    });
