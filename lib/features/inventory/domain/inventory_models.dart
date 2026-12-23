import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';

/// Business-owned inventory buckets (customer-owned fine silver is excluded).
enum StockBucket {
  rawSilver('raw_silver', 'Raw Silver'),
  wip('wip', 'Work in Progress'),
  finishedGoods('finished_goods', 'Finished Goods'),
  recoverableScrap('recoverable_scrap', 'Recoverable Scrap');

  const StockBucket(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static StockBucket fromDbValue(String? value) {
    return StockBucket.values.firstWhere(
      (b) => b.dbValue == value,
      orElse: () => StockBucket.rawSilver,
    );
  }
}

enum StockMovementType {
  openingStock('opening_stock', 'Opening Stock'),
  stockReceived('stock_received', 'Stock Received'),
  manufacturingConsumption(
    'manufacturing_consumption',
    'Manufacturing Consumption',
  ),
  manufacturingOutput('manufacturing_output', 'Manufacturing Output'),
  scrapGenerated('scrap_generated', 'Scrap Generated'),
  scrapReused('scrap_reused', 'Scrap Reused'),
  stockAdjustment('stock_adjustment', 'Stock Adjustment'),
  manufacturingReversal('manufacturing_reversal', 'Manufacturing Reversal');

  const StockMovementType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static StockMovementType fromDbValue(String? value) {
    return StockMovementType.values.firstWhere(
      (t) => t.dbValue == value,
      orElse: () => StockMovementType.stockAdjustment,
    );
  }
}

@immutable
final class StockItemBalance {
  const StockItemBalance({
    required this.id,
    required this.businessId,
    required this.stockBucket,
    this.productId,
    this.categoryName,
    required this.itemCode,
    required this.itemName,
    this.defaultTouchX100,
    this.lowStockThresholdMg,
    this.sourceBatchId,
    required this.availableQty,
    required this.availableGrossMg,
    required this.availableFineMg,
    required this.isActive,
  });

  final String id;
  final String businessId;
  final StockBucket stockBucket;
  final String? productId;
  final String? categoryName;
  final String itemCode;
  final String itemName;
  final int? defaultTouchX100;
  final int? lowStockThresholdMg;
  final String? sourceBatchId;
  final int availableQty;
  final int availableGrossMg;
  final int availableFineMg;
  final bool isActive;

  bool get isOutOfStock => availableGrossMg <= 0 && availableQty <= 0;
  bool get isLowStock =>
      !isOutOfStock &&
      lowStockThresholdMg != null &&
      availableGrossMg <= lowStockThresholdMg!;

  WeightMg get availableGross => WeightMg(availableGrossMg);
  WeightMg get availableFine => WeightMg(availableFineMg);

  factory StockItemBalance.fromMap(Map<String, Object?> map) {
    return StockItemBalance(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      stockBucket: StockBucket.fromDbValue(map['stock_bucket'] as String?),
      productId: map['product_id'] as String?,
      categoryName: map['category_name'] as String?,
      itemCode: map['item_code']! as String,
      itemName: map['item_name']! as String,
      defaultTouchX100: map['default_touch_x100'] as int?,
      lowStockThresholdMg: map['low_stock_threshold_mg'] as int?,
      sourceBatchId: map['source_batch_id'] as String?,
      availableQty: (map['available_qty'] as int?) ?? 0,
      availableGrossMg: (map['available_gross_mg'] as int?) ?? 0,
      availableFineMg: (map['available_fine_mg'] as int?) ?? 0,
      isActive: (map['is_active'] as int? ?? 1) == 1,
    );
  }
}

@immutable
final class StockMovementRecord {
  const StockMovementRecord({
    required this.id,
    required this.businessId,
    required this.stockItemId,
    required this.movementDate,
    required this.stockBucket,
    required this.movementType,
    this.productId,
    required this.quantityDelta,
    required this.grossWeightDeltaMg,
    this.touchX100,
    required this.fineWeightDeltaMg,
    required this.sourceType,
    this.sourceId,
    this.overrideReason,
    this.reason,
    this.notes,
    required this.createdAt,
  });

  final String id;
  final String businessId;
  final String stockItemId;
  final String movementDate;
  final StockBucket stockBucket;
  final StockMovementType movementType;
  final String? productId;
  final int quantityDelta;
  final int grossWeightDeltaMg;
  final int? touchX100;
  final int fineWeightDeltaMg;
  final String sourceType;
  final String? sourceId;
  final String? overrideReason;
  final String? reason;
  final String? notes;
  final String createdAt;

  factory StockMovementRecord.fromMap(Map<String, Object?> map) {
    return StockMovementRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      stockItemId: map['stock_item_id']! as String,
      movementDate: map['movement_date']! as String,
      stockBucket: StockBucket.fromDbValue(map['stock_bucket'] as String?),
      movementType: StockMovementType.fromDbValue(
        map['movement_type'] as String?,
      ),
      productId: map['product_id'] as String?,
      quantityDelta: (map['quantity_delta'] as int?) ?? 0,
      grossWeightDeltaMg: (map['gross_weight_delta_mg'] as int?) ?? 0,
      touchX100: map['touch_x100'] as int?,
      fineWeightDeltaMg: (map['fine_weight_delta_mg'] as int?) ?? 0,
      sourceType: map['source_type']! as String,
      sourceId: map['source_id'] as String?,
      overrideReason: map['override_reason'] as String?,
      reason: map['reason'] as String?,
      notes: map['notes'] as String?,
      createdAt: map['created_at']! as String,
    );
  }
}

@immutable
final class CreateStockItemInput {
  const CreateStockItemInput({
    required this.stockBucket,
    this.productId,
    required this.itemCode,
    required this.itemName,
    this.defaultTouchX100,
    this.lowStockThresholdMg,
    this.openingQty = 0,
    this.openingGrossWeightMg = 0,
    this.reason,
  });

  final StockBucket stockBucket;
  final String? productId;
  final String itemCode;
  final String itemName;
  final int? defaultTouchX100;
  final int? lowStockThresholdMg;
  final int openingQty;
  final int openingGrossWeightMg;
  final String? reason;
}

@immutable
final class StockAdjustmentInput {
  const StockAdjustmentInput({
    required this.stockItemId,
    required this.movementType,
    required this.quantityDelta,
    required this.grossWeightDeltaMg,
    this.touchX100,
    required this.reason,
    this.notes,
    this.allowOwnerNegativeOverride = false,
    this.overrideReason,
  });

  final String stockItemId;
  final StockMovementType movementType;
  final int quantityDelta;
  final int grossWeightDeltaMg;
  final int? touchX100;
  final String reason;
  final String? notes;
  final bool allowOwnerNegativeOverride;
  final String? overrideReason;
}
