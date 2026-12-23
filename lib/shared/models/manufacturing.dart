import 'sync_status.dart';

enum BatchStatus {
  draft('draft', 'Draft'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled');

  const BatchStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static BatchStatus fromDb(String? raw) => BatchStatus.values.firstWhere(
    (s) => s.dbValue == raw,
    orElse: () => BatchStatus.draft,
  );
}

enum InputMaterialType {
  rawSilver('raw_silver', 'Raw Silver'),
  scrap('scrap', 'Recoverable Scrap'),
  wip('wip', 'Work in Progress');

  const InputMaterialType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static InputMaterialType fromDb(String? raw) => InputMaterialType.values
      .firstWhere((v) => v.dbValue == raw, orElse: () => rawSilver);
}

enum OutputMaterialType {
  finishedGoods('finished_goods', 'Finished Goods'),
  recoverableScrap('recoverable_scrap', 'Recoverable Scrap'),
  wip('wip', 'Work in Progress');

  const OutputMaterialType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static OutputMaterialType fromDb(String? raw) => OutputMaterialType.values
      .firstWhere((v) => v.dbValue == raw, orElse: () => finishedGoods);
}

/// Pure reconciliation breakdown for a manufacturing batch:
/// `Input weight = finished output + recoverable scrap + recorded process loss + other explained adjustment + unexplained diff`.
class BatchReconciliation {
  const BatchReconciliation({
    required this.totalInputMg,
    required this.finishedAndWipOutputMg,
    required this.recoverableScrapMg,
    required this.processLossMg,
    required this.otherAdjustmentMg,
  });

  final int totalInputMg;
  final int finishedAndWipOutputMg;
  final int recoverableScrapMg;
  final int processLossMg;
  final int otherAdjustmentMg;

  int get explainedTotalMg =>
      finishedAndWipOutputMg +
      recoverableScrapMg +
      processLossMg +
      otherAdjustmentMg;

  /// Non-zero means input does not yet equal accounted output/scrap/loss/adjustment.
  /// Unexplained differences are NEVER auto-posted.
  int get unexplainedDiffMg => totalInputMg - explainedTotalMg;

  bool get isBalanced => unexplainedDiffMg == 0;
}

class ProductionBatch {
  const ProductionBatch({
    required this.id,
    required this.businessId,
    this.orderId,
    this.orderNumber,
    required this.batchNumber,
    required this.productionDate,
    this.responsiblePerson,
    this.status = BatchStatus.draft,
    this.totalInputMg = 0,
    this.totalOutputMg = 0,
    this.recoverableScrapMg = 0,
    this.processLossMg = 0,
    this.otherAdjustmentMg = 0,
    this.unexplainedDiffMg = 0,
    this.adjustmentReason,
    this.notes,
    this.inputs = const [],
    this.outputs = const [],
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String? orderId;
  final String? orderNumber;
  final String batchNumber;
  final String productionDate;
  final String? responsiblePerson;
  final BatchStatus status;
  final int totalInputMg;
  final int totalOutputMg;
  final int recoverableScrapMg;
  final int processLossMg;
  final int otherAdjustmentMg;
  final int unexplainedDiffMg;
  final String? adjustmentReason;
  final String? notes;
  final List<ProductionInput> inputs;
  final List<ProductionOutput> outputs;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  BatchReconciliation get reconciliation => BatchReconciliation(
    totalInputMg: totalInputMg,
    finishedAndWipOutputMg: totalOutputMg,
    recoverableScrapMg: recoverableScrapMg,
    processLossMg: processLossMg,
    otherAdjustmentMg: otherAdjustmentMg,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'order_id': orderId,
    'batch_number': batchNumber,
    'production_date': productionDate,
    'responsible_person': responsiblePerson,
    'status': status.dbValue,
    'total_input_mg': totalInputMg,
    'total_output_mg': totalOutputMg,
    'recoverable_scrap_mg': recoverableScrapMg,
    'process_loss_mg': processLossMg,
    'other_adjustment_mg': otherAdjustmentMg,
    'unexplained_diff_mg': unexplainedDiffMg,
    'adjustment_reason': adjustmentReason,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory ProductionBatch.fromMap(
    Map<String, Object?> map, {
    String? orderNumber,
    List<ProductionInput> inputs = const [],
    List<ProductionOutput> outputs = const [],
  }) => ProductionBatch(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    orderId: map['order_id'] as String?,
    orderNumber: orderNumber ?? (map['order_number'] as String?),
    batchNumber: map['batch_number']! as String,
    productionDate: map['production_date']! as String,
    responsiblePerson: map['responsible_person'] as String?,
    status: BatchStatus.fromDb(map['status'] as String?),
    totalInputMg: map['total_input_mg'] as int? ?? 0,
    totalOutputMg: map['total_output_mg'] as int? ?? 0,
    recoverableScrapMg: map['recoverable_scrap_mg'] as int? ?? 0,
    processLossMg: map['process_loss_mg'] as int? ?? 0,
    otherAdjustmentMg: map['other_adjustment_mg'] as int? ?? 0,
    unexplainedDiffMg: map['unexplained_diff_mg'] as int? ?? 0,
    adjustmentReason: map['adjustment_reason'] as String?,
    notes: map['notes'] as String?,
    inputs: inputs,
    outputs: outputs,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

class ProductionInput {
  const ProductionInput({
    required this.id,
    required this.businessId,
    required this.batchId,
    required this.materialType,
    this.productId,
    required this.grossWeightMg,
    this.touchScaled,
    this.fineWeightMg = 0,
    this.quantity = 0,
    this.notes,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String batchId;
  final InputMaterialType materialType;
  final String? productId;
  final int grossWeightMg;
  final int? touchScaled;
  final int fineWeightMg;
  final int quantity;
  final String? notes;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'batch_id': batchId,
    'material_type': materialType.dbValue,
    'product_id': productId,
    'gross_weight_mg': grossWeightMg,
    'touch_scaled': touchScaled,
    'fine_weight_mg': fineWeightMg,
    'quantity': quantity,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory ProductionInput.fromMap(Map<String, Object?> map) => ProductionInput(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    batchId: map['batch_id']! as String,
    materialType: InputMaterialType.fromDb(map['material_type'] as String?),
    productId: map['product_id'] as String?,
    grossWeightMg: map['gross_weight_mg'] as int? ?? 0,
    touchScaled: map['touch_scaled'] as int?,
    fineWeightMg: map['fine_weight_mg'] as int? ?? 0,
    quantity: map['quantity'] as int? ?? 0,
    notes: map['notes'] as String?,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

class ProductionOutput {
  const ProductionOutput({
    required this.id,
    required this.businessId,
    required this.batchId,
    this.orderItemId,
    this.productId,
    this.productName,
    required this.outputType,
    this.quantity = 0,
    required this.grossWeightMg,
    this.touchScaled,
    this.fineWeightMg = 0,
    this.notes,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String batchId;
  final String? orderItemId;
  final String? productId;
  final String? productName;
  final OutputMaterialType outputType;
  final int quantity;
  final int grossWeightMg;
  final int? touchScaled;
  final int fineWeightMg;
  final String? notes;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'batch_id': batchId,
    'order_item_id': orderItemId,
    'product_id': productId,
    'output_type': outputType.dbValue,
    'quantity': quantity,
    'gross_weight_mg': grossWeightMg,
    'touch_scaled': touchScaled,
    'fine_weight_mg': fineWeightMg,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory ProductionOutput.fromMap(
    Map<String, Object?> map, {
    String? productName,
  }) => ProductionOutput(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    batchId: map['batch_id']! as String,
    orderItemId: map['order_item_id'] as String?,
    productId: map['product_id'] as String?,
    productName: productName ?? (map['product_name'] as String?),
    outputType: OutputMaterialType.fromDb(map['output_type'] as String?),
    quantity: map['quantity'] as int? ?? 0,
    grossWeightMg: map['gross_weight_mg'] as int? ?? 0,
    touchScaled: map['touch_scaled'] as int?,
    fineWeightMg: map['fine_weight_mg'] as int? ?? 0,
    notes: map['notes'] as String?,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
