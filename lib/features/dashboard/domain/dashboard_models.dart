import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';

enum DashboardDatePreset {
  today('Today'),
  last7Days('7 Days'),
  last30Days('30 Days'),
  thisFy('This FY');

  const DashboardDatePreset(this.label);
  final String label;

  DateTimeRangeBounds bounds({DateTime? now}) {
    final ref = (now ?? DateTime.now()).toUtc();
    final todayStart = DateTime.utc(ref.year, ref.month, ref.day);
    final todayEnd = DateTime.utc(ref.year, ref.month, ref.day, 23, 59, 59);

    switch (this) {
      case DashboardDatePreset.today:
        return DateTimeRangeBounds(from: todayStart, to: todayEnd);
      case DashboardDatePreset.last7Days:
        return DateTimeRangeBounds(
          from: todayStart.subtract(const Duration(days: 6)),
          to: todayEnd,
        );
      case DashboardDatePreset.last30Days:
        return DateTimeRangeBounds(
          from: todayStart.subtract(const Duration(days: 29)),
          to: todayEnd,
        );
      case DashboardDatePreset.thisFy:
        // Indian Financial Year: April 1 to March 31.
        final fyStartYear = ref.month >= 4 ? ref.year : ref.year - 1;
        return DateTimeRangeBounds(
          from: DateTime.utc(fyStartYear, 4, 1),
          to: todayEnd,
        );
    }
  }
}

@immutable
final class DateTimeRangeBounds {
  const DateTimeRangeBounds({required this.from, required this.to});
  final DateTime from;
  final DateTime to;
}

@immutable
final class DashboardRecentItem {
  const DashboardRecentItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.amountText,
    required this.route,
    required this.statusLabel,
  });

  final String id;
  final String title;
  final String subtitle;
  final String amountText;
  final String route;
  final String statusLabel;
}

@immutable
final class DashboardSummary {
  const DashboardSummary({
    required this.todaySalesPaise,
    required this.periodSalesPaise,
    required this.periodInvoiceCount,
    required this.paymentsReceivedPaise,
    required this.totalOrdersCount,
    required this.ordersAwaitingManufacturing,
    required this.ordersAwaitingPacking,
    required this.finishedStockGrossMg,
    required this.finishedStockQty,
    required this.rawSilverGrossMg,
    required this.customerOwnedFineMg,
    required this.totalOutstandingPaise,
    required this.overdueCustomersCount,
    required this.returnsAwaitingInspection,
    this.unexplainedMfgBatchCount = 0,
    required this.recentInvoices,
    required this.recentOrders,
    required this.recentPayments,
    required this.pendingOutboxCount,
    required this.openConflictCount,
    required this.lastSuccessfulSyncAt,
  });

  final int todaySalesPaise;
  final int periodSalesPaise;
  final int periodInvoiceCount;
  final int paymentsReceivedPaise;
  final int totalOrdersCount;
  final int ordersAwaitingManufacturing;
  final int ordersAwaitingPacking;
  final int finishedStockGrossMg;
  final int finishedStockQty;
  final int rawSilverGrossMg;
  final int customerOwnedFineMg;
  final int totalOutstandingPaise;
  final int overdueCustomersCount;
  final int returnsAwaitingInspection;
  final int unexplainedMfgBatchCount;
  final List<DashboardRecentItem> recentInvoices;
  final List<DashboardRecentItem> recentOrders;
  final List<DashboardRecentItem> recentPayments;
  final int pendingOutboxCount;
  final int openConflictCount;
  final String? lastSuccessfulSyncAt;

  MoneyPaise get todaySales => MoneyPaise(todaySalesPaise);
  MoneyPaise get periodSales => MoneyPaise(periodSalesPaise);
  MoneyPaise get paymentsReceived => MoneyPaise(paymentsReceivedPaise);
  MoneyPaise get totalOutstanding => MoneyPaise(totalOutstandingPaise);
  WeightMg get finishedStockGross => WeightMg(finishedStockGrossMg);
  WeightMg get rawSilverGross => WeightMg(rawSilverGrossMg);
  WeightMg get customerOwnedFine => WeightMg(customerOwnedFineMg);

  static const empty = DashboardSummary(
    todaySalesPaise: 0,
    periodSalesPaise: 0,
    periodInvoiceCount: 0,
    paymentsReceivedPaise: 0,
    totalOrdersCount: 0,
    ordersAwaitingManufacturing: 0,
    ordersAwaitingPacking: 0,
    finishedStockGrossMg: 0,
    finishedStockQty: 0,
    rawSilverGrossMg: 0,
    customerOwnedFineMg: 0,
    totalOutstandingPaise: 0,
    overdueCustomersCount: 0,
    returnsAwaitingInspection: 0,
    unexplainedMfgBatchCount: 0,
    recentInvoices: [],
    recentOrders: [],
    recentPayments: [],
    pendingOutboxCount: 0,
    openConflictCount: 0,
    lastSuccessfulSyncAt: null,
  );
}
