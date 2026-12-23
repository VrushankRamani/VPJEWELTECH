import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_customer_repository.dart';
import '../domain/customer_models.dart';
import '../domain/customer_repository.dart';

final customerRepositoryProvider = Provider<CustomerRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return SqliteCustomerRepository(db.db);
});

typedef CustomerListQuery = ({
  String searchQuery,
  CustomerStatusFilter statusFilter,
  CustomerSortOption sortOption,
});

final customersListProvider = FutureProvider.autoDispose
    .family<List<Customer>, CustomerListQuery>((ref, query) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(customerRepositoryProvider)
          .listCustomers(
            businessId: active.business.id,
            searchQuery: query.searchQuery,
            statusFilter: query.statusFilter,
            sortOption: query.sortOption,
          );
    });

final customerDetailProvider = FutureProvider.autoDispose
    .family<Customer?, String>((ref, customerId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return null;
      return ref
          .watch(customerRepositoryProvider)
          .getById(businessId: active.business.id, customerId: customerId);
    });

final customerLedgerEntriesProvider = FutureProvider.autoDispose
    .family<List<CustomerLedgerEntry>, String>((ref, customerId) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(customerRepositoryProvider)
          .listLedgerEntries(
            businessId: active.business.id,
            customerId: customerId,
          );
    });
