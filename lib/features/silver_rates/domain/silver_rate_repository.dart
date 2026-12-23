import 'silver_rate_models.dart';

/// Repository interface for immutable silver market-rate records scoped by `businessId`.
abstract interface class SilverRateRepository {
  Future<SilverRateRecord?> getCurrentRate(String businessId);

  Future<SilverRateDashboardSummary> getDashboardSummary({
    required String businessId,
    required int staleThresholdHours,
    DateTime? now,
  });

  Future<List<SilverRateRecord>> listHistory({
    required String businessId,
    String? sourceQuery,
    DateTime? fromDate,
    DateTime? toDate,
  });

  /// Inserts a new immutable rate snapshot, marks the previous active rate as
  /// `superseded`, records an audit log entry, and enqueues an outbox event.
  Future<SilverRateRecord> addRate({
    required String businessId,
    required CreateSilverRateInput input,
    String? actorProfileId,
    String? deviceId,
  });
}
