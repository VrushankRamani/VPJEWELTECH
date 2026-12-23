import '../../../core/security/roles.dart';
import 'inventory_models.dart';

abstract interface class InventoryRepository {
  Future<List<StockItemBalance>> listBalances({
    required String businessId,
    StockBucket? bucketFilter,
    String searchQuery = '',
    bool onlyLowStock = false,
    bool onlyOutOfStock = false,
  });

  Future<StockItemBalance?> getItemBalance({
    required String businessId,
    required String stockItemId,
  });

  Future<List<StockMovementRecord>> listMovements({
    required String businessId,
    required String stockItemId,
  });

  Future<StockItemBalance> createStockItem({
    required String businessId,
    required CreateStockItemInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<StockMovementRecord> recordMovement({
    required String businessId,
    required StockAdjustmentInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  });
}
