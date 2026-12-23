import 'return_models.dart';

abstract interface class ReturnRepository {
  Future<List<SalesReturnRecord>> listReturns({
    required String businessId,
    String? customerId,
    String? invoiceId,
    ReturnStatus? statusFilter,
  });

  Future<SalesReturnRecord?> getReturnById({
    required String businessId,
    required String returnId,
  });

  Future<List<ReturnableInvoiceLine>> getReturnableLines({
    required String businessId,
    required String invoiceId,
  });

  /// Creates a physical sales return against a finalized invoice.
  /// NEVER increases physical stock and NEVER auto-creates a credit note.
  Future<SalesReturnRecord> createReturn({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateReturnInput input,
    String? actorProfileId,
    String? deviceId,
  });

  /// Records an inspection decision for one returned item.
  /// Creates a `stock_movements` entry ONLY for `restock` or `scrap`.
  Future<SalesReturnRecord> inspectItem({
    required String businessId,
    required String returnId,
    required InspectReturnItemInput input,
    String? actorProfileId,
    String? deviceId,
  });
}
