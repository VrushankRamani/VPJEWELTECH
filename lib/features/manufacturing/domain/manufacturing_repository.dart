import '../../../core/security/roles.dart';
import 'manufacturing_models.dart';

abstract interface class ManufacturingRepository {
  Future<ManufacturingDashboardSummary> getSummary(String businessId);

  Future<List<ProductionBatch>> listBatches({
    required String businessId,
    String searchQuery = '',
    BatchStatus? statusFilter,
  });

  Future<ProductionBatch?> getBatchById({
    required String businessId,
    required String batchId,
  });

  Future<ProductionBatch> createBatch({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateBatchInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<ProductionBatch> startBatch({
    required String businessId,
    required String batchId,
    String? actorProfileId,
    String? deviceId,
  });

  Future<ProductionBatch> addInput({
    required String businessId,
    required String batchId,
    required AddBatchInputParams input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<ProductionBatch> addOutput({
    required String businessId,
    required String batchId,
    required AddBatchOutputParams output,
    String? actorProfileId,
    String? deviceId,
  });

  Future<ProductionBatch> updateReconciliation({
    required String businessId,
    required String batchId,
    required ReconciliationClassification classification,
    String? actorProfileId,
    String? deviceId,
  });

  /// Completes a batch atomically in ONE SQLite transaction, consuming raw/scrap
  /// stock and adding finished goods & recoverable scrap stock movements.
  Future<ProductionBatch> completeBatch({
    required String businessId,
    required String batchId,
    required BusinessRole actorRole,
    bool allowOwnerNegativeOverride = false,
    String? overrideReason,
    String? actorProfileId,
    String? deviceId,
  });

  Future<ProductionBatch> cancelBatch({
    required String businessId,
    required String batchId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  });
}
