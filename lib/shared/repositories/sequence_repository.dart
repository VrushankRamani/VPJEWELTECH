import '../models/business_models.dart';

/// Sole source of truth for device-prefixed document numbering.
abstract interface class SequenceRepository {
  /// Atomically increments and returns the next formatted document number
  /// for `(businessId, docType, fiscalYear, deviceCode)`.
  ///
  /// Example: `INV-2627-W1-0001`.
  Future<String> allocateNextNumber({
    required String businessId,
    required DocumentType docType,
    required String deviceCode,
    String fiscalYear = '',
    String? prefixOverride,
  });

  Future<int> peekNextNumber({
    required String businessId,
    required DocumentType docType,
    required String deviceCode,
    String fiscalYear = '',
  });
}
