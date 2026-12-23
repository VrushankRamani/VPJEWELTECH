import 'dart:convert';

import 'product.dart';
import 'sync_status.dart';

enum InvoiceStatus {
  draft('draft', 'Draft'),
  issued('issued', 'Issued'),
  cancelled('cancelled', 'Cancelled');

  const InvoiceStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static InvoiceStatus fromDb(String? raw) => InvoiceStatus.values.firstWhere(
    (s) => s.dbValue == raw,
    orElse: () => InvoiceStatus.draft,
  );
}

enum InvoiceGstMode {
  intraState('intra_state', 'Intra-state (CGST + SGST)'),
  interState('inter_state', 'Inter-state (IGST)'),
  none('none', 'Non-GST');

  const InvoiceGstMode(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static InvoiceGstMode fromDb(String? raw) => InvoiceGstMode.values.firstWhere(
    (m) => m.dbValue == raw,
    orElse: () => InvoiceGstMode.none,
  );
}

class SalesSummary {
  const SalesSummary({
    required this.todaySalesPaise,
    required this.periodSalesPaise,
    required this.todayBillCount,
    required this.periodBillCount,
  });

  final int todaySalesPaise;
  final int periodSalesPaise;
  final int todayBillCount;
  final int periodBillCount;
}

class Invoice {
  const Invoice({
    required this.id,
    required this.businessId,
    required this.customerId,
    this.orderId,
    required this.invoiceNumber,
    required this.invoiceDate,
    this.dueDate,
    this.isGstInvoice = true,
    this.gstMode = InvoiceGstMode.intraState,
    this.status = InvoiceStatus.draft,
    required this.businessSnapshotJson,
    required this.customerSnapshotJson,
    required this.rateSnapshotJson,
    this.subtotalPaise = 0,
    this.discountPaise = 0,
    this.taxableValuePaise = 0,
    this.cgstPaise = 0,
    this.sgstPaise = 0,
    this.igstPaise = 0,
    this.roundOffPaise = 0,
    this.totalPaise = 0,
    this.paymentTermsDays = 0,
    this.notes,
    this.termsSnapshot,
    this.cancellationReason,
    this.cancelledAt,
    this.cancelledBy,
    required this.idempotencyKey,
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
  final String? orderId;
  final String invoiceNumber;
  final String invoiceDate;
  final String? dueDate;
  final bool isGstInvoice;
  final InvoiceGstMode gstMode;
  final InvoiceStatus status;
  final String businessSnapshotJson;
  final String customerSnapshotJson;
  final String rateSnapshotJson;
  final int subtotalPaise;
  final int discountPaise;
  final int taxableValuePaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int roundOffPaise;
  final int totalPaise;
  final int paymentTermsDays;
  final String? notes;
  final String? termsSnapshot;
  final String? cancellationReason;
  final String? cancelledAt;
  final String? cancelledBy;
  final String idempotencyKey;
  final List<InvoiceItem> items;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> get businessSnapshot =>
      jsonDecode(businessSnapshotJson) as Map<String, Object?>;
  Map<String, Object?> get customerSnapshot =>
      jsonDecode(customerSnapshotJson) as Map<String, Object?>;
  Map<String, Object?> get rateSnapshot =>
      jsonDecode(rateSnapshotJson) as Map<String, Object?>;

  String get customerDisplayName =>
      (customerSnapshot['business_name'] as String?) ?? 'Customer';

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'customer_id': customerId,
    'order_id': orderId,
    'invoice_number': invoiceNumber,
    'invoice_date': invoiceDate,
    'due_date': dueDate,
    'is_gst_invoice': isGstInvoice ? 1 : 0,
    'gst_mode': gstMode.dbValue,
    'status': status.dbValue,
    'business_snapshot_json': businessSnapshotJson,
    'customer_snapshot_json': customerSnapshotJson,
    'rate_snapshot_json': rateSnapshotJson,
    'subtotal_paise': subtotalPaise,
    'discount_paise': discountPaise,
    'taxable_value_paise': taxableValuePaise,
    'cgst_paise': cgstPaise,
    'sgst_paise': sgstPaise,
    'igst_paise': igstPaise,
    'round_off_paise': roundOffPaise,
    'total_paise': totalPaise,
    'payment_terms_days': paymentTermsDays,
    'notes': notes,
    'terms_snapshot': termsSnapshot,
    'cancellation_reason': cancellationReason,
    'cancelled_at': cancelledAt,
    'cancelled_by': cancelledBy,
    'idempotency_key': idempotencyKey,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory Invoice.fromMap(
    Map<String, Object?> map, {
    List<InvoiceItem> items = const [],
  }) => Invoice(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    orderId: map['order_id'] as String?,
    invoiceNumber: map['invoice_number']! as String,
    invoiceDate: map['invoice_date']! as String,
    dueDate: map['due_date'] as String?,
    isGstInvoice: (map['is_gst_invoice'] as int? ?? 1) == 1,
    gstMode: InvoiceGstMode.fromDb(map['gst_mode'] as String?),
    status: InvoiceStatus.fromDb(map['status'] as String?),
    businessSnapshotJson: map['business_snapshot_json']! as String,
    customerSnapshotJson: map['customer_snapshot_json']! as String,
    rateSnapshotJson: map['rate_snapshot_json']! as String,
    subtotalPaise: map['subtotal_paise'] as int? ?? 0,
    discountPaise: map['discount_paise'] as int? ?? 0,
    taxableValuePaise: map['taxable_value_paise'] as int? ?? 0,
    cgstPaise: map['cgst_paise'] as int? ?? 0,
    sgstPaise: map['sgst_paise'] as int? ?? 0,
    igstPaise: map['igst_paise'] as int? ?? 0,
    roundOffPaise: map['round_off_paise'] as int? ?? 0,
    totalPaise: map['total_paise'] as int? ?? 0,
    paymentTermsDays: map['payment_terms_days'] as int? ?? 0,
    notes: map['notes'] as String?,
    termsSnapshot: map['terms_snapshot'] as String?,
    cancellationReason: map['cancellation_reason'] as String?,
    cancelledAt: map['cancelled_at'] as String?,
    cancelledBy: map['cancelled_by'] as String?,
    idempotencyKey: map['idempotency_key']! as String,
    items: items,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}

class InvoiceItem {
  const InvoiceItem({
    required this.id,
    required this.businessId,
    required this.invoiceId,
    this.orderItemId,
    required this.productId,
    required this.productNameSnapshot,
    this.skuSnapshot,
    this.hsnCode,
    this.quantity = 0,
    this.grossWeightMg = 0,
    this.touchScaled,
    this.fineWeightMg = 0,
    this.rateBasis = RateBasis.perGram,
    this.baseRateE4PerG = 0,
    this.markupBps = 0,
    this.appliedRateE4PerG = 0,
    required this.rateRuleSnapshotJson,
    this.metalValuePaise = 0,
    this.makingChargePaise = 0,
    this.wastageChargePaise = 0,
    this.otherChargePaise = 0,
    this.discountPaise = 0,
    this.taxableValuePaise = 0,
    this.gstBps = 0,
    this.gstPaise = 0,
    this.lineTotalPaise = 0,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String businessId;
  final String invoiceId;
  final String? orderItemId;
  final String productId;
  final String productNameSnapshot;
  final String? skuSnapshot;
  final String? hsnCode;
  final int quantity;
  final int grossWeightMg;
  final int? touchScaled;
  final int fineWeightMg;
  final RateBasis rateBasis;
  final int baseRateE4PerG;
  final int markupBps;
  final int appliedRateE4PerG;
  final String rateRuleSnapshotJson;
  final int metalValuePaise;
  final int makingChargePaise;
  final int wastageChargePaise;
  final int otherChargePaise;
  final int discountPaise;
  final int taxableValuePaise;
  final int gstBps;
  final int gstPaise;
  final int lineTotalPaise;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'invoice_id': invoiceId,
    'order_item_id': orderItemId,
    'product_id': productId,
    'product_name_snapshot': productNameSnapshot,
    'sku_snapshot': skuSnapshot,
    'hsn_code': hsnCode,
    'quantity': quantity,
    'gross_weight_mg': grossWeightMg,
    'touch_scaled': touchScaled,
    'fine_weight_mg': fineWeightMg,
    'rate_basis': rateBasis.dbValue,
    'base_rate_e4_per_g': baseRateE4PerG,
    'markup_bps': markupBps,
    'applied_rate_e4_per_g': appliedRateE4PerG,
    'rate_rule_snapshot_json': rateRuleSnapshotJson,
    'metal_value_paise': metalValuePaise,
    'making_charge_paise': makingChargePaise,
    'wastage_charge_paise': wastageChargePaise,
    'other_charge_paise': otherChargePaise,
    'discount_paise': discountPaise,
    'taxable_value_paise': taxableValuePaise,
    'gst_bps': gstBps,
    'gst_paise': gstPaise,
    'line_total_paise': lineTotalPaise,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory InvoiceItem.fromMap(Map<String, Object?> map) => InvoiceItem(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    invoiceId: map['invoice_id']! as String,
    orderItemId: map['order_item_id'] as String?,
    productId: map['product_id']! as String,
    productNameSnapshot: map['product_name_snapshot']! as String,
    skuSnapshot: map['sku_snapshot'] as String?,
    hsnCode: map['hsn_code'] as String?,
    quantity: map['quantity'] as int? ?? 0,
    grossWeightMg: map['gross_weight_mg'] as int? ?? 0,
    touchScaled: map['touch_scaled'] as int?,
    fineWeightMg: map['fine_weight_mg'] as int? ?? 0,
    rateBasis: RateBasis.fromDb(map['rate_basis'] as String?),
    baseRateE4PerG: map['base_rate_e4_per_g'] as int? ?? 0,
    markupBps: map['markup_bps'] as int? ?? 0,
    appliedRateE4PerG: map['applied_rate_e4_per_g'] as int? ?? 0,
    rateRuleSnapshotJson: map['rate_rule_snapshot_json']! as String,
    metalValuePaise: map['metal_value_paise'] as int? ?? 0,
    makingChargePaise: map['making_charge_paise'] as int? ?? 0,
    wastageChargePaise: map['wastage_charge_paise'] as int? ?? 0,
    otherChargePaise: map['other_charge_paise'] as int? ?? 0,
    discountPaise: map['discount_paise'] as int? ?? 0,
    taxableValuePaise: map['taxable_value_paise'] as int? ?? 0,
    gstBps: map['gst_bps'] as int? ?? 0,
    gstPaise: map['gst_paise'] as int? ?? 0,
    lineTotalPaise: map['line_total_paise'] as int? ?? 0,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
