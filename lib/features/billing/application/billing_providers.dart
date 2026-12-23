import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_billing_repository.dart';
import '../domain/billing_models.dart';
import '../domain/billing_repository.dart';

final billingRepositoryProvider = Provider<BillingRepository>((ref) {
  final db = ref.watch(appDatabaseProvider).db;
  return SqliteBillingRepository(db);
});

final billingSummaryProvider = FutureProvider<BillingDashboardSummary>((
  ref,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) {
    return const BillingDashboardSummary(
      totalInvoices: 0,
      todayInvoices: 0,
      draftInvoices: 0,
      overdueInvoices: 0,
      totalInvoicedPaise: 0,
      totalCollectedPaise: 0,
      outstandingPaise: 0,
    );
  }
  return ref.watch(billingRepositoryProvider).getSummary(active.business.id);
});

final invoicesListProvider =
    FutureProvider.family<
      List<InvoiceRecord>,
      ({String search, InvoiceType? type, InvoiceStatus? status})
    >((ref, filter) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(billingRepositoryProvider)
          .listInvoices(
            businessId: active.business.id,
            searchQuery: filter.search,
            typeFilter: filter.type,
            statusFilter: filter.status,
          );
    });

final invoiceDetailProvider = FutureProvider.family<InvoiceRecord?, String>((
  ref,
  invoiceId,
) async {
  final active = await ref.watch(activeBusinessProvider.future);
  if (active == null) return null;
  return ref
      .watch(billingRepositoryProvider)
      .getInvoiceById(businessId: active.business.id, invoiceId: invoiceId);
});

final customerInvoicesProvider =
    FutureProvider.family<List<InvoiceRecord>, String>((ref, customerId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(billingRepositoryProvider)
          .listInvoices(businessId: active.business.id, customerId: customerId);
    });
