import 'product.dart';
import 'sync_status.dart';

enum OrderStatus {
  draft('draft', 'Draft'),
  confirmed('confirmed', 'Confirmed'),
  inManufacturing('in_manufacturing', 'In Manufacturing'),
  partiallyReady('partially_ready', 'Partially Ready'),
  readyForPacking('ready_for_packing', 'Ready for Packing'),
  packed('packed', 'Packed'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled');

  const OrderStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static OrderStatus fromDb(String? raw) => OrderStatus.values.firstWhere(
    (s) => s.dbValue == raw,
    orElse: () => OrderStatus.draft,
  );

  bool get isEditable => this == OrderStatus.draft;
  bool get isClosed =>
      this == OrderStatus.completed || this == OrderStatus.cancelled;

  List<OrderStatus> get allowedNextStatuses {
    switch (this) {
      case OrderStatus.draft:
        return [OrderStatus.confirmed, OrderStatus.cancelled];
      case OrderStatus.confirmed:
        return [
          OrderStatus.inManufacturing,
          OrderStatus.readyForPacking,
          OrderStatus.cancelled,
        ];
      case OrderStatus.inManufacturing:
        return [
          OrderStatus.partiallyReady,
          OrderStatus.readyForPacking,
          OrderStatus.cancelled,
        ];
      case OrderStatus.partiallyReady:
        return [
          OrderStatus.inManufacturing,
          OrderStatus.readyForPacking,
          OrderStatus.packed,
          OrderStatus.cancelled,
        ];
      case OrderStatus.readyForPacking:
        return [OrderStatus.packed, OrderStatus.cancelled];
      case OrderStatus.packed:
        return [OrderStatus.completed];
      case OrderStatus.completed:
      case OrderStatus.cancelled:
        return const [];
    }
  }
}

enum RateRuleType {
  atOrder('at_order', 'Rate at order confirmation'),
  atBilling('at_billing', 'Rate at final billing'),
  rateLock('rate_lock', 'Rate lock');

  const RateRuleType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateRuleType fromDb(String? raw) => RateRuleType.values.firstWhere(
    (r) => r.dbValue == raw,
    orElse: () => RateRuleType.atBilling,
  );
}

class CustomerOrder {
  const CustomerOrder({
    required this.id,
    required this.businessId,
    required this.customerId,
    this.customerName,
    required this.orderNumber,
    required this.orderDate,
    this.expectedCompletionDate,
    this.status = OrderStatus.draft,
    this.rateRuleType = RateRuleType.atBilling,
    this.rateLockId,
    this.agreedBaseRateE4PerG,
    this.agreedMarkupBps,
    this.agreedSellingRateE4PerG,
    this.notes,
    this.items = const [],
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String customerId;
  final String? customerName;
  final String orderNumber;
  final String orderDate;
  final String? expectedCompletionDate;
  final OrderStatus status;
  final RateRuleType rateRuleType;

  /// Nullable reference to `rate_locks.id` (FK wired in Phase 4).
  final String? rateLockId;
  final int? agreedBaseRateE4PerG;
  final int? agreedMarkupBps;
  final int? agreedSellingRateE4PerG;
  final String? notes;
  final List<OrderItem> items;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  int get totalTargetWeightMg =>
      items.fold<int>(0, (sum, i) => sum + i.targetGrossWeightMg);
  int get totalProducedWeightMg =>
      items.fold<int>(0, (sum, i) => sum + i.producedWeightMg);
  int get totalQuantity => items.fold<int>(0, (sum, i) => sum + i.quantity);
  int get totalProducedQuantity =>
      items.fold<int>(0, (sum, i) => sum + i.producedQuantity);

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'customer_id': customerId,
    'order_number': orderNumber,
    'order_date': orderDate,
    'expected_completion_date': expectedCompletionDate,
    'status': status.dbValue,
    'rate_rule_type': rateRuleType.dbValue,
    'rate_lock_id': rateLockId,
    'agreed_base_rate_e4_per_g': agreedBaseRateE4PerG,
    'agreed_markup_bps': agreedMarkupBps,
    'agreed_selling_rate_e4_per_g': agreedSellingRateE4PerG,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory CustomerOrder.fromMap(
    Map<String, Object?> map, {
    List<OrderItem> items = const [],
    String? customerName,
  }) => CustomerOrder(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    customerName: customerName ?? (map['customer_name'] as String?),
    orderNumber: map['order_number']! as String,
    orderDate: map['order_date']! as String,
    expectedCompletionDate: map['expected_completion_date'] as String?,
    status: OrderStatus.fromDb(map['status'] as String?),
    rateRuleType: RateRuleType.fromDb(map['rate_rule_type'] as String?),
    rateLockId: map['rate_lock_id'] as String?,
    agreedBaseRateE4PerG: map['agreed_base_rate_e4_per_g'] as int?,
    agreedMarkupBps: map['agreed_markup_bps'] as int?,
    agreedSellingRateE4PerG: map['agreed_selling_rate_e4_per_g'] as int?,
    notes: map['notes'] as String?,
    items: items,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

class OrderItem {
  const OrderItem({
    required this.id,
    required this.businessId,
    required this.orderId,
    required this.productId,
    this.productName,
    this.quantity = 0,
    this.targetPieceWeightMg,
    this.targetGrossWeightMg = 0,
    this.touchScaled,
    this.fineWeightMg = 0,
    this.producedQuantity = 0,
    this.producedWeightMg = 0,
    this.billedQuantity = 0,
    this.billedWeightMg = 0,
    this.rateBasis = RateBasis.perGram,
    this.makingChargeMode = MakingChargeMode.perGram,
    this.makingChargePaise = 0,
    this.makingChargeBps = 0,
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
  final String orderId;
  final String productId;
  final String? productName;
  final int quantity;
  final int? targetPieceWeightMg;
  final int targetGrossWeightMg;
  final int? touchScaled;
  final int fineWeightMg;
  final int producedQuantity;
  final int producedWeightMg;
  final int billedQuantity;
  final int billedWeightMg;
  final RateBasis rateBasis;
  final MakingChargeMode makingChargeMode;
  final int makingChargePaise;
  final int makingChargeBps;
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
    'order_id': orderId,
    'product_id': productId,
    'quantity': quantity,
    'target_piece_weight_mg': targetPieceWeightMg,
    'target_gross_weight_mg': targetGrossWeightMg,
    'touch_scaled': touchScaled,
    'fine_weight_mg': fineWeightMg,
    'produced_quantity': producedQuantity,
    'produced_weight_mg': producedWeightMg,
    'billed_quantity': billedQuantity,
    'billed_weight_mg': billedWeightMg,
    'rate_basis': rateBasis.dbValue,
    'making_charge_mode': makingChargeMode.dbValue,
    'making_charge_paise': makingChargePaise,
    'making_charge_bps': makingChargeBps,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory OrderItem.fromMap(Map<String, Object?> map, {String? productName}) =>
      OrderItem(
        id: map['id']! as String,
        businessId: map['business_id']! as String,
        orderId: map['order_id']! as String,
        productId: map['product_id']! as String,
        productName: productName ?? (map['product_name'] as String?),
        quantity: map['quantity'] as int? ?? 0,
        targetPieceWeightMg: map['target_piece_weight_mg'] as int?,
        targetGrossWeightMg: map['target_gross_weight_mg'] as int? ?? 0,
        touchScaled: map['touch_scaled'] as int?,
        fineWeightMg: map['fine_weight_mg'] as int? ?? 0,
        producedQuantity: map['produced_quantity'] as int? ?? 0,
        producedWeightMg: map['produced_weight_mg'] as int? ?? 0,
        billedQuantity: map['billed_quantity'] as int? ?? 0,
        billedWeightMg: map['billed_weight_mg'] as int? ?? 0,
        rateBasis: RateBasis.fromDb(map['rate_basis'] as String?),
        makingChargeMode: MakingChargeMode.fromDb(
          map['making_charge_mode'] as String?,
        ),
        makingChargePaise: map['making_charge_paise'] as int? ?? 0,
        makingChargeBps: map['making_charge_bps'] as int? ?? 0,
        notes: map['notes'] as String?,
        createdAt: map['created_at']! as String,
        updatedAt: map['updated_at']! as String,
        createdBy: map['created_by'] as String?,
        updatedBy: map['updated_by'] as String?,
        syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
        version: map['version'] as int? ?? 1,
      );
}
