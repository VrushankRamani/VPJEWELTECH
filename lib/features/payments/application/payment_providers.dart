import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_payment_repository.dart';
import '../domain/payment_models.dart';
import '../domain/payment_repository.dart';

final paymentRepositoryProvider = Provider<PaymentRepository>((ref) {
  final db = ref.watch(appDatabaseProvider).db;
  return SqlitePaymentRepository(db);
});

final paymentsListProvider = FutureProvider.family<List<PaymentRecord>, String>(
  (ref, search) async {
    final active = await ref.watch(activeBusinessProvider.future);
    if (active == null) return const [];
    return ref
        .watch(paymentRepositoryProvider)
        .listPayments(businessId: active.business.id, searchQuery: search);
  },
);

final customerPaymentsProvider =
    FutureProvider.family<List<PaymentRecord>, String>((ref, customerId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(paymentRepositoryProvider)
          .listPayments(businessId: active.business.id, customerId: customerId);
    });

final customerDuesListProvider =
    FutureProvider.family<
      List<CustomerDueSummary>,
      ({String search, CustomerDueStatus? status})
    >((ref, filter) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(paymentRepositoryProvider)
          .listCustomerDues(
            businessId: active.business.id,
            searchQuery: filter.search,
            statusFilter: filter.status,
          );
    });
