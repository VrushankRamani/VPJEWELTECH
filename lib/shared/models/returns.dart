import 'sync_status.dart';

enum ReturnReason {
  defect('defect', 'Defect'),
  wrongItem('wrong_item', 'Wrong Item'),
  excess('excess', 'Excess Quantity'),
  other('other', 'Other');

  const ReturnReason(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ReturnReason fromDb(String? raw) => ReturnReason.values.firstWhere(
    (r) => r.dbValue == raw,
    orElse: () => ReturnReason.other,
  );
}

enum ReturnInspectionStatus {
  pending('pending', 'Pending Inspection'),
  inspected('inspected', 'Inspected'),
  resolved('resolved', 'Resolved');

  const ReturnInspectionStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ReturnInspectionStatus fromDb(String? raw) => ReturnInspectionStatus
      .values
      .firstWhere((s) => s.dbValue == raw, orElse: () => pending);
}

enum ReturnOutcome {
  restock('restock', 'Accept & Restock'),
  repair('repair', 'Repair (Not Saleable)'),
  rework('rework', 'Send for Rework'),
  scrapReject('scrap_reject', 'Scrap / Reject'),
  replace('replace', 'Create Replacement Order'),
  creditNote('credit_note', 'Issue Credit Note');

  const ReturnOutcome(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ReturnOutcome fromDb(String? raw) => ReturnOutcome.values.firstWhere(
    (o) => o.dbValue == raw,
    orElse: () => ReturnOutcome.repair,
  );
}

class ReturnItem {
  const ReturnItem({
    required this.id,
    required this.businessId,
    required this.returnId,
    required this.invoiceItemId,
    required this.productId,
    this.productName,
    this.returnedQuantity = 0,
    this.returnedWeightMg = 0,
    this.touchScaled,
    this.acceptedQuantity = 0,
    this.acceptedWeightMg = 0,
    this.rejectedQuantity = 0,
    this.rejectedWeightMg = 0,
    this.outcome,
    this.inspectionNotes,
    this.overrideReason,
  });

  final String id;
  final String businessId;
  final String returnId;
  final String invoiceItemId;
  final String productId;
  final String? productName;
  final int returnedQuantity;
  final int returnedWeightMg;
  final int? touchScaled;
  final int acceptedQuantity;
  final int acceptedWeightMg;
  final int rejectedQuantity;
  final int rejectedWeightMg;
  final ReturnOutcome? outcome;
  final String? inspectionNotes;
  final String? overrideReason;

  factory ReturnItem.fromMap(Map<String, Object?> map) => ReturnItem(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    returnId: map['return_id']! as String,
    invoiceItemId: map['invoice_item_id']! as String,
    productId: map['product_id']! as String,
    productName: map['product_name'] as String?,
    returnedQuantity: map['returned_quantity'] as int? ?? 0,
    returnedWeightMg: map['returned_weight_mg'] as int? ?? 0,
    touchScaled: map['touch_scaled'] as int?,
    acceptedQuantity: map['accepted_quantity'] as int? ?? 0,
    acceptedWeightMg: map['accepted_weight_mg'] as int? ?? 0,
    rejectedQuantity: map['rejected_quantity'] as int? ?? 0,
    rejectedWeightMg: map['rejected_weight_mg'] as int? ?? 0,
    outcome: map['outcome'] == null
        ? null
        : ReturnOutcome.fromDb(map['outcome'] as String?),
    inspectionNotes: map['inspection_notes'] as String?,
    overrideReason: map['override_reason'] as String?,
  );
}

class ProductReturn {
  const ProductReturn({
    required this.id,
    required this.businessId,
    required this.customerId,
    this.customerName,
    required this.invoiceId,
    this.invoiceNumber,
    this.orderId,
    required this.returnNumber,
    required this.returnDate,
    required this.reasonCategory,
    this.reasonNotes,
    this.inspectionStatus = ReturnInspectionStatus.pending,
    this.replacementOrderId,
    this.status = 'open',
    this.items = const [],
    required this.createdAt,
    required this.updatedAt,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String customerId;
  final String? customerName;
  final String invoiceId;
  final String? invoiceNumber;
  final String? orderId;
  final String returnNumber;
  final String returnDate;
  final ReturnReason reasonCategory;
  final String? reasonNotes;
  final ReturnInspectionStatus inspectionStatus;
  final String? replacementOrderId;
  final String status;
  final List<ReturnItem> items;
  final String createdAt;
  final String updatedAt;
  final SyncStatus syncStatus;

  factory ProductReturn.fromMap(
    Map<String, Object?> map, {
    List<ReturnItem> items = const [],
  }) => ProductReturn(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    customerName: map['customer_name'] as String?,
    invoiceId: map['invoice_id']! as String,
    invoiceNumber: map['invoice_number'] as String?,
    orderId: map['order_id'] as String?,
    returnNumber: map['return_number']! as String,
    returnDate: map['return_date']! as String,
    reasonCategory: ReturnReason.fromDb(map['reason_category'] as String?),
    reasonNotes: map['reason_notes'] as String?,
    inspectionStatus: ReturnInspectionStatus.fromDb(
      map['inspection_status'] as String?,
    ),
    replacementOrderId: map['replacement_order_id'] as String?,
    status: map['status'] as String? ?? 'open',
    items: items,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
  );
}
