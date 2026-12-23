import 'payment_models.dart';

abstract interface class PaymentRepository {
  Future<List<PaymentRecord>> listPayments({
    required String businessId,
    String? customerId,
    String searchQuery = '',
  });

  /// Records a payment + ONE `payment_credit` ledger entry + optional
  /// `payment_allocations` atomically in a single SQLite transaction.
  ///
  /// Allocations NEVER create extra ledger entries (no double subtraction).
  Future<PaymentRecord> recordPayment({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreatePaymentInput input,
    String? actorProfileId,
    String? deviceId,
  });

  /// Allocates previously unallocated advance amount from an existing posted
  /// payment to an eligible invoice (creates allocation rows ONLY, no new ledger entry).
  Future<void> allocateAdvance({
    required String businessId,
    required String paymentId,
    required String invoiceId,
    required int amountPaise,
    String? actorProfileId,
    String? deviceId,
  });

  /// Reverses a posted payment via reversal ledger & allocation rows (never deletes).
  Future<PaymentRecord> reversePayment({
    required String businessId,
    required String paymentId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  });

  /// Computes customer dues using `ledger_entries` for overall balance and
  /// `payment_allocations` strictly for invoice-level overdue/ageing tracking.
  Future<List<CustomerDueSummary>> listCustomerDues({
    required String businessId,
    String searchQuery = '',
    CustomerDueStatus? statusFilter,
  });
}
