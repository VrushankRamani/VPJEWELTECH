import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_dashboard_repository.dart';
import '../domain/dashboard_models.dart';

final dashboardRepositoryProvider = Provider<DashboardRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteDashboardRepository(db.db);
});

final dashboardSummaryProvider = FutureProvider.autoDispose
    .family<DashboardSummary, DashboardDatePreset>((ref, preset) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return DashboardSummary.empty;
      final bounds = preset.bounds();
      return ref
          .watch(dashboardRepositoryProvider)
          .loadSummary(
            businessId: active.business.id,
            fromDate: bounds.from,
            toDate: bounds.to,
          );
    });
