import 'packing_models.dart';

abstract interface class PackingRepository {
  Future<List<PackableOutputSummary>> listPackableOutputs(String businessId);

  Future<List<PackingRecord>> listPackingRecords({
    required String businessId,
    String? batchId,
  });

  /// Records a partial or full packing allocation for a completed finished output.
  ///
  /// NEVER creates or alters `stock_movements` (physical stock was already
  /// recorded when manufacturing completed).
  Future<PackingRecord> createPackingRecord({
    required String businessId,
    required CreatePackingInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<PackingRecord> updatePackingStatus({
    required String businessId,
    required String packingId,
    required PackingStatus status,
    String? actorProfileId,
    String? deviceId,
  });
}
