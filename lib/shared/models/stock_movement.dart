import 'sync_status.dart';

enum StockBucket {
  rawSilver('raw_silver', 'Raw Silver'),
  wip('wip', 'Work in Progress'),
  finishedGoods('finished_goods', 'Finished Goods'),
  recoverableScrap('recoverable_scrap', 'Recoverable Scrap'),
  customerFineSilver('customer_fine_silver', 'Customer Fine Silver');

  const StockBucket(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static StockBucket fromDb(String? raw) => StockBucket.values.firstWhere(
    (b) => b.dbValue == raw,
    orElse: () => StockBucket.rawSilver,
  );
}

enum StockMovementType {
  opening('opening', 'Opening Stock'),
  purchase('purchase', 'Purchase / Receipt'),
  mfgConsumption('mfg_consumption', 'Manufacturing Consumption'),
  mfgOutput('mfg_output', 'Manufacturing Output'),
  sale('sale', 'Sale / Billing'),
  returnRestock('return_restock', 'Customer Return Restock'),
  scrapRecovery('scrap_recovery', 'Scrap Recovery'),
  adjustment('adjustment', 'Manual Adjustment'),
  reversal('reversal', 'Reversal'),
  allocation('allocation', 'Order Allocation');

  const StockMovementType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static StockMovementType fromDb(String? raw) => StockMovementType.values
      .firstWhere((m) => m.dbValue == raw, orElse: () => adjustment);
}

enum MovementDirection {
  stockIn('in', 'In (+)'),
  stockOut('out', 'Out (−)');

  const MovementDirection(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static MovementDirection fromDb(String? raw) =>
      raw == 'out' ? MovementDirection.stockOut : MovementDirection.stockIn;
}

class StockBalance {
  const StockBalance({
    required this.bucket,
    this.productId,
    this.productName,
    required this.quantity,
    required this.weightMg,
    required this.fineWeightMg,
  });

  final StockBucket bucket;
  final String? productId;
  final String? productName;
  final int quantity;
  final int weightMg;
  final int fineWeightMg;
}

class StockMovement {
  const StockMovement({
    required this.id,
    required this.businessId,
    required this.movementDate,
    required this.stockBucket,
    this.productId,
    this.productName,
    this.customerId,
    this.orderId,
    required this.movementType,
    required this.direction,
    this.quantityDelta = 0,
    this.weightDeltaMg = 0,
    this.touchScaled,
    this.fineWeightDeltaMg = 0,
    this.sourceType,
    this.sourceId,
    this.reversalOfId,
    this.overrideReason,
    this.notes,
    required this.idempotencyKey,
    this.createdBy,
    required this.createdAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String movementDate;
  final StockBucket stockBucket;
  final String? productId;
  final String? productName;
  final String? customerId;
  final String? orderId;
  final StockMovementType movementType;
  final MovementDirection direction;
  final int quantityDelta;
  final int weightDeltaMg;
  final int? touchScaled;
  final int fineWeightDeltaMg;
  final String? sourceType;
  final String? sourceId;
  final String? reversalOfId;
  final String? overrideReason;
  final String? notes;
  final String idempotencyKey;
  final String? createdBy;
  final String createdAt;
  final SyncStatus syncStatus;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'movement_date': movementDate,
    'stock_bucket': stockBucket.dbValue,
    'product_id': productId,
    'customer_id': customerId,
    'order_id': orderId,
    'movement_type': movementType.dbValue,
    'direction': direction.dbValue,
    'quantity_delta': quantityDelta,
    'weight_delta_mg': weightDeltaMg,
    'touch_scaled': touchScaled,
    'fine_weight_delta_mg': fineWeightDeltaMg,
    'source_type': sourceType,
    'source_id': sourceId,
    'reversal_of_id': reversalOfId,
    'override_reason': overrideReason,
    'notes': notes,
    'idempotency_key': idempotencyKey,
    'created_by': createdBy,
    'created_at': createdAt,
    'sync_status': syncStatus.dbValue,
  };

  factory StockMovement.fromMap(
    Map<String, Object?> map, {
    String? productName,
  }) => StockMovement(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    movementDate: map['movement_date']! as String,
    stockBucket: StockBucket.fromDb(map['stock_bucket'] as String?),
    productId: map['product_id'] as String?,
    productName: productName ?? (map['product_name'] as String?),
    customerId: map['customer_id'] as String?,
    orderId: map['order_id'] as String?,
    movementType: StockMovementType.fromDb(map['movement_type'] as String?),
    direction: MovementDirection.fromDb(map['direction'] as String?),
    quantityDelta: map['quantity_delta'] as int? ?? 0,
    weightDeltaMg: map['weight_delta_mg'] as int? ?? 0,
    touchScaled: map['touch_scaled'] as int?,
    fineWeightDeltaMg: map['fine_weight_delta_mg'] as int? ?? 0,
    sourceType: map['source_type'] as String?,
    sourceId: map['source_id'] as String?,
    reversalOfId: map['reversal_of_id'] as String?,
    overrideReason: map['override_reason'] as String?,
    notes: map['notes'] as String?,
    idempotencyKey: map['idempotency_key']! as String,
    createdBy: map['created_by'] as String?,
    createdAt: map['created_at']! as String,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
  );
}
