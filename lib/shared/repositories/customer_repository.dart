import '../models/customer.dart';

class CustomerInput {
  const CustomerInput({
    required this.businessId,
    this.customerCode,
    required this.businessName,
    this.contactPerson,
    this.phone,
    this.altPhone,
    this.email,
    this.gstin,
    this.billingAddress,
    this.shippingAddress,
    this.city,
    this.state,
    this.pinCode,
    this.openingBalancePaise = 0,
    this.creditLimitPaise,
    this.paymentTermsDays = 0,
    this.notes,
  });

  final String businessId;
  final String? customerCode;
  final String businessName;
  final String? contactPerson;
  final String? phone;
  final String? altPhone;
  final String? email;
  final String? gstin;
  final String? billingAddress;
  final String? shippingAddress;
  final String? city;
  final String? state;
  final String? pinCode;
  final int openingBalancePaise;
  final int? creditLimitPaise;
  final int paymentTermsDays;
  final String? notes;
}

abstract class CustomerRepository {
  Future<List<Customer>> listCustomers({
    required String businessId,
    String searchQuery = '',
    bool? isActive,
  });

  Future<Customer?> getCustomerById({
    required String businessId,
    required String customerId,
  });

  Future<Customer> createCustomer(
    CustomerInput input, {
    String? actorProfileId,
  });

  Future<Customer> updateCustomer(Customer customer, {String? actorProfileId});

  /// Soft-deactivates (or reactivates) a customer. Hard delete is prohibited.
  Future<Customer> setCustomerActive({
    required String businessId,
    required String customerId,
    required bool isActive,
    String? actorProfileId,
  });

  /// Guard hook prepared for Phase 3/5/6 to prevent deleting customers with
  /// linked orders, invoices, payments, ledger, or fine-silver records.
  Future<bool> hasLinkedTransactions({
    required String businessId,
    required String customerId,
  });
}
