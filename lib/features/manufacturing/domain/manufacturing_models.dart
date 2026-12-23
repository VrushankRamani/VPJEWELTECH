import 'package:flutter/foundation.dart';

import '../../../shared/models/precision_values.dart';
import '../../inventory/domain/inventory_models.dart';

enum BatchStatus {
  planned('planned', 'Planned'),
  inProgress('in_progress', 'In Progress'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled');

  const BatchStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static BatchStatus fromDbValue(String? value) {
    return BatchStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => BatchStatus.planned,
    );
  }
}

enum ReconciliationBasis {
  fineWeight('fine_weight', 'Fine Weight'),
  grossWeight('gross_weight', 'Gross Weight');

  const ReconciliationBasis(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ReconciliationBasis fromDbValue(String? value) {
    return ReconciliationBasis.values.firstWhere(
      (b) => b.dbValue == value,
      orElse: () => ReconciliationBasis.fineWeight,
    );
  }
}

enum ProductionOutputType {
  finishedGoods('finished_goods', 'Finished Goods'),
  recoverableScrap('recoverable_scrap', 'Recoverable Scrap');

  const ProductionOutputType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ProductionOutputType fromDbValue(String? value) {
    return ProductionOutputType.values.firstWhere(
      (t) => t.dbValue == value,
      orElse: () => ProductionOutputType.finishedGoods,
    );
  }
}

@immutable
final class ProductionInputRecord {
  const ProductionInputRecord({
    required this.id,
    required this.batchId,
    this.ownershipSource = 'business_owned',
    this.stockItemId,
    this.fineSilverDepositId,
    this.depositNumber,
    this.ownerCustomerName,
    this.stockItemName = '',
    required this.materialBucket,
    required this.grossWeightMg,
    required this.touchX100,
    required this.fineWeightMg,
    this.stockMovementId,
    this.fineSilverMovementId,
    this.notes,
  });

  final String id;
  final String batchId;
  final String ownershipSource;
  final String? stockItemId;
  final String? fineSilverDepositId;
  final String? depositNumber;
  final String? ownerCustomerName;
  final String stockItemName;
  final StockBucket materialBucket;
  final int grossWeightMg;
  final int touchX100;
  final int fineWeightMg;
  final String? stockMovementId;
  final String? fineSilverMovementId;
  final String? notes;

  bool get isCustomerOwned => ownershipSource == 'customer_owned';
  bool get isConsumed =>
      stockMovementId != null || fineSilverMovementId != null;

  String get displayName {
    if (isCustomerOwned) {
      final lot = depositNumber ?? 'Customer Fine Silver';
      if (ownerCustomerName != null && ownerCustomerName!.isNotEmpty) {
        return '$lot ($ownerCustomerName • Customer-Owned)';
      }
      return '$lot (Customer-Owned)';
    }
    return stockItemName;
  }

  factory ProductionInputRecord.fromMap(Map<String, Object?> map) {
    return ProductionInputRecord(
      id: map['id']! as String,
      batchId: map['batch_id']! as String,
      ownershipSource: map['ownership_source'] as String? ?? 'business_owned',
      stockItemId: map['stock_item_id'] as String?,
      fineSilverDepositId: map['fine_silver_deposit_id'] as String?,
      depositNumber: map['deposit_number'] as String?,
      ownerCustomerName: map['owner_customer_name'] as String?,
      stockItemName: map['stock_item_name'] as String? ?? '',
      materialBucket: StockBucket.fromDbValue(
        map['material_bucket'] as String?,
      ),
      grossWeightMg: map['gross_weight_mg'] as int? ?? 0,
      touchX100: map['touch_x100'] as int? ?? 0,
      fineWeightMg: map['fine_weight_mg'] as int? ?? 0,
      stockMovementId: map['stock_movement_id'] as String?,
      fineSilverMovementId: map['fine_silver_movement_id'] as String?,
      notes: map['notes'] as String?,
    );
  }
}

@immutable
final class ProductionOutputRecord {
  const ProductionOutputRecord({
    required this.id,
    required this.batchId,
    this.productId,
    this.productName = '',
    required this.outputType,
    required this.quantity,
    required this.grossWeightMg,
    required this.touchX100,
    required this.fineWeightMg,
    this.stockMovementId,
    this.notes,
  });

  final String id;
  final String batchId;
  final String? productId;
  final String productName;
  final ProductionOutputType outputType;
  final int quantity;
  final int grossWeightMg;
  final int touchX100;
  final int fineWeightMg;
  final String? stockMovementId;
  final String? notes;

  factory ProductionOutputRecord.fromMap(Map<String, Object?> map) {
    return ProductionOutputRecord(
      id: map['id']! as String,
      batchId: map['batch_id']! as String,
      productId: map['product_id'] as String?,
      productName: map['product_name'] as String? ?? '',
      outputType: ProductionOutputType.fromDbValue(
        map['output_type'] as String?,
      ),
      quantity: map['quantity'] as int? ?? 0,
      grossWeightMg: map['gross_weight_mg'] as int? ?? 0,
      touchX100: map['touch_x100'] as int? ?? 0,
      fineWeightMg: map['fine_weight_mg'] as int? ?? 0,
      stockMovementId: map['stock_movement_id'] as String?,
      notes: map['notes'] as String?,
    );
  }
}

@immutable
final class ProductionBatch {
  const ProductionBatch({
    required this.id,
    required this.businessId,
    required this.batchNumber,
    this.orderId,
    this.orderNumber,
    this.customerName,
    required this.productId,
    this.productName = '',
    required this.plannedQty,
    required this.plannedGrossWeightMg,
    this.plannedTouchX100,
    this.rawMaterialSource,
    required this.productionDate,
    this.expectedCompletionDate,
    required this.status,
    required this.reconciliationBasis,
    required this.totalInputGrossMg,
    required this.totalInputFineMg,
    required this.totalOutputGrossMg,
    required this.totalOutputFineMg,
    required this.recoverableScrapGrossMg,
    required this.recoverableScrapFineMg,
    required this.processLossGrossMg,
    required this.processLossFineMg,
    required this.otherAdjustmentGrossMg,
    required this.otherAdjustmentFineMg,
    this.adjustmentReason,
    required this.unexplainedGrossDiffMg,
    required this.unexplainedFineDiffMg,
    this.responsiblePerson,
    this.notes,
    this.completedAt,
    this.cancellationReason,
    this.inputs = const [],
    this.outputs = const [],
  });

  final String id;
  final String businessId;
  final String batchNumber;
  final String? orderId;
  final String? orderNumber;
  final String? customerName;
  final String productId;
  final String productName;
  final int plannedQty;
  final int plannedGrossWeightMg;
  final int? plannedTouchX100;
  final String? rawMaterialSource;
  final String productionDate;
  final String? expectedCompletionDate;
  final BatchStatus status;
  final ReconciliationBasis reconciliationBasis;
  final int totalInputGrossMg;
  final int totalInputFineMg;
  final int totalOutputGrossMg;
  final int totalOutputFineMg;
  final int recoverableScrapGrossMg;
  final int recoverableScrapFineMg;
  final int processLossGrossMg;
  final int processLossFineMg;
  final int otherAdjustmentGrossMg;
  final int otherAdjustmentFineMg;
  final String? adjustmentReason;
  final int unexplainedGrossDiffMg;
  final int unexplainedFineDiffMg;
  final String? responsiblePerson;
  final String? notes;
  final String? completedAt;
  final String? cancellationReason;
  final List<ProductionInputRecord> inputs;
  final List<ProductionOutputRecord> outputs;

  WeightMg get totalInputGross => WeightMg(totalInputGrossMg);
  WeightMg get totalInputFine => WeightMg(totalInputFineMg);
  WeightMg get totalOutputGross => WeightMg(totalOutputGrossMg);
  WeightMg get totalOutputFine => WeightMg(totalOutputFineMg);
  WeightMg get recoverableScrapFine => WeightMg(recoverableScrapFineMg);
  WeightMg get unexplainedFineDiff => WeightMg(unexplainedFineDiffMg);

  factory ProductionBatch.fromMap(
    Map<String, Object?> map, {
    List<ProductionInputRecord> inputs = const [],
    List<ProductionOutputRecord> outputs = const [],
  }) {
    return ProductionBatch(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      batchNumber: map['batch_number']! as String,
      orderId: map['order_id'] as String?,
      orderNumber: map['order_number'] as String?,
      customerName: map['customer_name'] as String?,
      productId: map['product_id']! as String,
      productName: map['product_name'] as String? ?? '',
      plannedQty: map['planned_qty'] as int? ?? 0,
      plannedGrossWeightMg: map['planned_gross_weight_mg'] as int? ?? 0,
      plannedTouchX100: map['planned_touch_x100'] as int?,
      rawMaterialSource: map['raw_material_source'] as String?,
      productionDate: map['production_date']! as String,
      expectedCompletionDate: map['expected_completion_date'] as String?,
      status: BatchStatus.fromDbValue(map['status'] as String?),
      reconciliationBasis: ReconciliationBasis.fromDbValue(
        map['reconciliation_basis'] as String?,
      ),
      totalInputGrossMg: map['total_input_gross_mg'] as int? ?? 0,
      totalInputFineMg: map['total_input_fine_mg'] as int? ?? 0,
      totalOutputGrossMg: map['total_output_gross_mg'] as int? ?? 0,
      totalOutputFineMg: map['total_output_fine_mg'] as int? ?? 0,
      recoverableScrapGrossMg: map['recoverable_scrap_gross_mg'] as int? ?? 0,
      recoverableScrapFineMg: map['recoverable_scrap_fine_mg'] as int? ?? 0,
      processLossGrossMg: map['process_loss_gross_mg'] as int? ?? 0,
      processLossFineMg: map['process_loss_fine_mg'] as int? ?? 0,
      otherAdjustmentGrossMg: map['other_adjustment_gross_mg'] as int? ?? 0,
      otherAdjustmentFineMg: map['other_adjustment_fine_mg'] as int? ?? 0,
      adjustmentReason: map['adjustment_reason'] as String?,
      unexplainedGrossDiffMg: map['unexplained_gross_diff_mg'] as int? ?? 0,
      unexplainedFineDiffMg: map['unexplained_fine_diff_mg'] as int? ?? 0,
      responsiblePerson: map['responsible_person'] as String?,
      notes: map['notes'] as String?,
      completedAt: map['completed_at'] as String?,
      cancellationReason: map['cancellation_reason'] as String?,
      inputs: inputs,
      outputs: outputs,
    );
  }
}

@immutable
final class ManufacturingDashboardSummary {
  const ManufacturingDashboardSummary({
    required this.totalBatches,
    required this.plannedBatches,
    required this.inProgressBatches,
    required this.completedBatches,
    required this.cancelledBatches,
    required this.totalRawConsumedFineMg,
    required this.totalFinishedGrossMg,
    required this.totalRecoverableScrapFineMg,
  });

  final int totalBatches;
  final int plannedBatches;
  final int inProgressBatches;
  final int completedBatches;
  final int cancelledBatches;
  final int totalRawConsumedFineMg;
  final int totalFinishedGrossMg;
  final int totalRecoverableScrapFineMg;
}

@immutable
final class CreateBatchInput {
  const CreateBatchInput({
    this.orderId,
    required this.productId,
    required this.plannedQty,
    required this.plannedGrossWeightMg,
    this.plannedTouchX100,
    this.rawMaterialSource,
    this.reconciliationBasis = ReconciliationBasis.fineWeight,
    this.responsiblePerson,
    this.notes,
  });

  final String? orderId;
  final String productId;
  final int plannedQty;
  final int plannedGrossWeightMg;
  final int? plannedTouchX100;
  final String? rawMaterialSource;
  final ReconciliationBasis reconciliationBasis;
  final String? responsiblePerson;
  final String? notes;
}

@immutable
final class AddBatchInputParams {
  const AddBatchInputParams({
    this.stockItemId,
    this.fineSilverDepositId,
    required this.grossWeightMg,
    required this.touchX100,
    this.notes,
  });

  final String? stockItemId;
  final String? fineSilverDepositId;
  final int grossWeightMg;
  final int touchX100;
  final String? notes;

  bool get isCustomerOwned =>
      fineSilverDepositId != null && fineSilverDepositId!.trim().isNotEmpty;
}

@immutable
final class AddBatchOutputParams {
  const AddBatchOutputParams({
    required this.outputType,
    this.productId,
    required this.quantity,
    required this.grossWeightMg,
    required this.touchX100,
    this.notes,
  });

  final ProductionOutputType outputType;
  final String? productId;
  final int quantity;
  final int grossWeightMg;
  final int touchX100;
  final String? notes;
}

@immutable
final class ReconciliationClassification {
  const ReconciliationClassification({
    this.processLossGrossMg = 0,
    this.processLossFineMg = 0,
    this.otherAdjustmentGrossMg = 0,
    this.otherAdjustmentFineMg = 0,
    this.reason,
  });

  final int processLossGrossMg;
  final int processLossFineMg;
  final int otherAdjustmentGrossMg;
  final int otherAdjustmentFineMg;
  final String? reason;
}
