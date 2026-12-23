import '../domain/customer_models.dart';

/// Repository interface for wholesale customer management scoped by `businessId`.
abstract interface class CustomerRepository {
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    CustomerStatusFilter statusFilter = CustomerStatusFilter.active,
    CustomerSortOption sortOption = CustomerSortOption.nameAsc,
  });

  Future<Customer?> getById({
    required String businessId,
    required String customerId,
  });

  Future<List<DuplicateCustomerMatch>> findDuplicates({
    required String businessId,
    required String phone,
    String? gstin,
    String? excludeCustomerId,
  });

  Future<Customer> createCustomer({
    required String businessId,
    required CustomerInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<Customer> updateCustomer({
    required String businessId,
    required String customerId,
    required CustomerInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<Customer> setCustomerActive({
    required String businessId,
    required String customerId,
    required bool isActive,
    String? actorProfileId,
    String? deviceId,
  });

  /// Permanently deletes a customer ONLY if no ledger entries or future
  /// transaction rows reference it; otherwise throws [StateError].
  Future<void> deleteIfUnused({
    required String businessId,
    required String customerId,
  });

  Future<List<CustomerLedgerEntry>> listLedgerEntries({
    required String businessId,
    required String customerId,
  });

  Future<int> computeOutstandingPaise({
    required String businessId,
    required String customerId,
  });
}
