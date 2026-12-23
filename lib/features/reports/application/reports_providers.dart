import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_reports_repository.dart';

final reportsRepositoryProvider = Provider<SqliteReportsRepository>((ref) {
  return SqliteReportsRepository(database: ref.watch(appDatabaseProvider));
});

class SelectedReportTypeNotifier extends Notifier<ReportType> {
  @override
  ReportType build() => ReportType.salesByPeriod;
  void select(ReportType type) => state = type;
}

final selectedReportTypeProvider =
    NotifierProvider<SelectedReportTypeNotifier, ReportType>(
      SelectedReportTypeNotifier.new,
    );

class ReportGroupByMonthNotifier extends Notifier<bool> {
  @override
  bool build() => false;
  void setValue(bool v) => state = v;
}

final reportGroupByMonthProvider =
    NotifierProvider<ReportGroupByMonthNotifier, bool>(
      ReportGroupByMonthNotifier.new,
    );

class ReportDateFilter {
  const ReportDateFilter({this.fromDate, this.toDate});
  final String? fromDate;
  final String? toDate;
}

class ReportDateFilterNotifier extends Notifier<ReportDateFilter> {
  @override
  ReportDateFilter build() => const ReportDateFilter();
  void setRange({String? fromDate, String? toDate}) {
    state = ReportDateFilter(fromDate: fromDate, toDate: toDate);
  }
}

final reportDateFilterProvider =
    NotifierProvider<ReportDateFilterNotifier, ReportDateFilter>(
      ReportDateFilterNotifier.new,
    );

final activeReportDataProvider = FutureProvider<ReportTableData>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  final type = ref.watch(selectedReportTypeProvider);
  final filter = ref.watch(reportDateFilterProvider);
  final groupByMonth = ref.watch(reportGroupByMonthProvider);
  if (businessId == null) {
    return ReportTableData(
      type: type,
      title: type.label,
      dateRangeLabel: 'No business selected',
      headers: const [],
      rows: const [],
    );
  }
  return ref
      .watch(reportsRepositoryProvider)
      .generate(
        businessId: businessId,
        type: type,
        fromDate: filter.fromDate,
        toDate: filter.toDate,
        groupByMonth: groupByMonth,
      );
});
