import '../models/business_models.dart';

/// Append-only audit trail repository scoped strictly by `businessId`.
abstract interface class AuditRepository {
  Future<List<AuditLogEntry>> listForBusiness(
    String businessId, {
    int limit = 50,
  });

  Future<void> record({
    required String businessId,
    String? actorProfileId,
    String? deviceId,
    required String action,
    required String entityType,
    required String entityId,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
    String? reason,
  });
}
