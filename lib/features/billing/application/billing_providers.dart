import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/invoice.dart';
import '../../business_setup/application/business_providers.dart';
import '../../inventory/application/inventory_providers.dart';
import '../data/sqlite_invoice_repository.dart';

final invoiceRepositoryProvider = Provider<SqliteInvoiceRepository>((ref) {
  return SqliteInvoiceRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
    inventoryRepository: ref.watch(inventoryRepositoryProvider),
  );
});

final invoicesListProvider = FutureProvider<List<Invoice>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(invoiceRepositoryProvider)
      .listInvoices(businessId: businessId);
});

final customerInvoicesProvider = FutureProvider.family<List<Invoice>, String>((
  ref,
  customerId,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  return ref
      .watch(invoiceRepositoryProvider)
      .listInvoices(businessId: businessId, customerId: customerId);
});

final salesPeriodDaysProvider = NotifierProvider<SalesPeriodNotifier, int>(
  SalesPeriodNotifier.new,
);

class SalesPeriodNotifier extends Notifier<int> {
  @override
  int build() => 30;
  void setDays(int days) => state = days;
}

/// Optional custom date range selected from the Dashboard Hero chips.
/// When `null`, [dashboardSalesSummaryProvider] delegates to
/// [salesSummaryProvider] using [salesPeriodDaysProvider].
class DashboardCustomRangeNotifier extends Notifier<DateTimeRange?> {
  @override
  DateTimeRange? build() => null;
  void setRange(DateTimeRange? range) => state = range;
}

final dashboardCustomRangeProvider =
    NotifierProvider<DashboardCustomRangeNotifier, DateTimeRange?>(
      DashboardCustomRangeNotifier.new,
    );

final dashboardSalesSummaryProvider = FutureProvider<SalesSummary>((ref) async {
  final custom = ref.watch(dashboardCustomRangeProvider);
  if (custom == null) {
    return ref.watch(salesSummaryProvider.future);
  }
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) {
    return const SalesSummary(
      todaySalesPaise: 0,
      periodSalesPaise: 0,
      todayBillCount: 0,
      periodBillCount: 0,
    );
  }
  String iso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final today = iso(DateTime.now().toUtc());
  return ref
      .watch(invoiceRepositoryProvider)
      .getSalesSummary(
        businessId: businessId,
        todayIsoDate: today,
        periodStartIsoDate: iso(custom.start),
        periodEndIsoDate: iso(custom.end),
      );
});

final salesSummaryProvider = FutureProvider<SalesSummary>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) {
    return const SalesSummary(
      todaySalesPaise: 0,
      periodSalesPaise: 0,
      todayBillCount: 0,
      periodBillCount: 0,
    );
  }
  final days = ref.watch(salesPeriodDaysProvider);
  final now = DateTime.now().toUtc();
  final today = now.toIso8601String().substring(0, 10);
  final start = now
      .subtract(Duration(days: days - 1))
      .toIso8601String()
      .substring(0, 10);
  return ref
      .watch(invoiceRepositoryProvider)
      .getSalesSummary(
        businessId: businessId,
        todayIsoDate: today,
        periodStartIsoDate: start,
        periodEndIsoDate: today,
      );
});
