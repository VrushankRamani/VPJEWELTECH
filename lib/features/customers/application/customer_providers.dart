import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/customer.dart';
import '../../../shared/repositories/customer_repository.dart';
import '../../business_setup/application/business_providers.dart';
import '../data/sqlite_customer_repository.dart';

final customerRepositoryProvider = Provider<CustomerRepository>((ref) {
  return SqliteCustomerRepository(
    database: ref.watch(appDatabaseProvider),
    idGenerator: ref.watch(idGeneratorProvider),
    clock: ref.watch(appClockProvider),
    mutationRecorder: ref.watch(mutationRecorderProvider),
  );
});

class CustomerFilterState {
  const CustomerFilterState({this.searchQuery = '', this.isActive = true});

  final String searchQuery;

  /// `true` = active only, `false` = inactive only, `null` = all.
  final bool? isActive;

  CustomerFilterState copyWith({
    String? searchQuery,
    bool? isActive,
    bool clearActive = false,
  }) => CustomerFilterState(
    searchQuery: searchQuery ?? this.searchQuery,
    isActive: clearActive ? null : (isActive ?? this.isActive),
  );
}

final customerFilterProvider =
    NotifierProvider<CustomerFilterNotifier, CustomerFilterState>(
      CustomerFilterNotifier.new,
    );

class CustomerFilterNotifier extends Notifier<CustomerFilterState> {
  @override
  CustomerFilterState build() => const CustomerFilterState();

  void setSearch(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setActiveFilter(bool? isActive) {
    if (isActive == null) {
      state = state.copyWith(clearActive: true);
    } else {
      state = state.copyWith(isActive: isActive);
    }
  }
}

final customersListProvider = FutureProvider<List<Customer>>((ref) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return const [];
  final filter = ref.watch(customerFilterProvider);
  return ref
      .watch(customerRepositoryProvider)
      .listCustomers(
        businessId: businessId,
        searchQuery: filter.searchQuery,
        isActive: filter.isActive,
      );
});

final customerDetailProvider = FutureProvider.family<Customer?, String>((
  ref,
  customerId,
) async {
  final businessId = ref.watch(activeBusinessIdProvider).value;
  if (businessId == null) return null;
  return ref
      .watch(customerRepositoryProvider)
      .getCustomerById(businessId: businessId, customerId: customerId);
});
