import '../../../core/security/roles.dart';
import 'billing_models.dart';

abstract interface class BillingRepository {
  Future<BillingDashboardSummary> getSummary(String businessId);

  Future<List<InvoiceRecord>> listInvoices({
    required String businessId,
    String searchQuery = '',
    InvoiceType? typeFilter,
    InvoiceStatus? statusFilter,
    String? customerId,
    DateTime? fromDate,
    DateTime? toDate,
  });

  Future<InvoiceRecord?> getInvoiceById({
    required String businessId,
    required String invoiceId,
  });

  Future<List<OrderItemEligibility>> getOrderEligibility({
    required String businessId,
    required String orderId,
  });

  Future<InvoiceRecord> createDraftInvoice({
    required String businessId,
    required CreateInvoiceInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  });

  /// Atomically assigns sequential invoice number via `document_sequences`,
  /// freezes full JSON snapshot, posts `invoice_debit` in `ledger_entries`,
  /// and writes audit + outbox records.
  Future<InvoiceRecord> finalizeInvoice({
    required String businessId,
    required String invoiceId,
    required String deviceCode,
    required String invoicePrefix,
    required bool includeFiscalYear,
    String? actorProfileId,
    String? deviceId,
  });

  Future<InvoiceRecord> cancelInvoice({
    required String businessId,
    required String invoiceId,
    required String reason,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  });

  /// Issues a financial credit note ONLY (never modifies physical stock).
  Future<CreditNoteRecord> issueCreditNote({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateCreditNoteInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  });

  /// Recomputes and persists invoice payment status (`finalized`, `partially_paid`,
  /// `paid`, `overdue`) based on effective payment allocations and credit notes.
  Future<void> refreshInvoiceStatuses(String businessId);
}
