import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_reports_service.dart';

final reportsServiceProvider = Provider<SqliteReportsService>((ref) {
  return SqliteReportsService(ref.watch(appDatabaseProvider).db);
});

typedef ReportQuery = ({
  ReportType type,
  DateTime? fromDate,
  DateTime? toDate,
  String? customerId,
});

final reportDataProvider = FutureProvider.family<ReportTableData, ReportQuery>((
  ref,
  q,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) {
    return ReportTableData(
      title: q.type.label,
      columns: const [],
      rows: const [],
      summaryNote: 'No active business selected.',
    );
  }
  return ref
      .watch(reportsServiceProvider)
      .generate(
        businessId: active.business.id,
        type: q.type,
        fromDate: q.fromDate,
        toDate: q.toDate,
        customerId: q.customerId,
      );
});
