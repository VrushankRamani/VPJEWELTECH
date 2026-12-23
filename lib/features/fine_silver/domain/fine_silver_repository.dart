import 'fine_silver_models.dart';

abstract interface class FineSilverRepository {
  Future<List<FineSilverDepositLot>> listDeposits({
    required String businessId,
    String? customerId,
    FineSilverOwnershipMode? ownershipFilter,
  });

  Future<FineSilverDepositLot?> getDepositById({
    required String businessId,
    required String depositId,
  });

  Future<List<FineSilverMovementRecord>> listMovements({
    required String businessId,
    String? depositId,
    String? customerId,
  });

  /// Returns total remaining customer-owned fine silver weight in milligrams.
  /// Strictly separated from cash dues and business-owned inventory!
  Future<int> getCustomerMetalBalanceFineMg({
    required String businessId,
    required String customerId,
  });

  Future<FineSilverDepositLot> createDeposit({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateFineSilverDepositInput input,
    String? actorProfileId,
    String? deviceId,
  });

  /// Records partial/full usage, manufacturing consumption, or return to customer.
  /// Blocks using more fine silver than the lot's remaining available balance.
  Future<FineSilverDepositLot> recordLotUsage({
    required String businessId,
    required String depositId,
    required FineSilverMovementType movementType,
    required int fineWeightMg,
    String? sourceType,
    String? sourceId,
    required String reason,
    String? notes,
    String? actorProfileId,
    String? deviceId,
  });
}
