import 'sync_status.dart';

enum FineSilverHoldingType {
  customerOwned('customer_owned', 'Customer-Owned Metal'),
  purchasedOutright('purchased_outright', 'Purchased Outright'),
  unspecified('unspecified', 'Unspecified');

  const FineSilverHoldingType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineSilverHoldingType fromDb(String? raw) => FineSilverHoldingType
      .values
      .firstWhere((t) => t.dbValue == raw, orElse: () => customerOwned);
}

enum FineSilverLotStatus {
  active('active', 'Active'),
  partiallyUsed('partially_used', 'Partially Used'),
  fullyUsed('fully_used', 'Fully Used'),
  cancelled('cancelled', 'Cancelled');

  const FineSilverLotStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineSilverLotStatus fromDb(String? raw) => FineSilverLotStatus.values
      .firstWhere((s) => s.dbValue == raw, orElse: () => active);
}

enum FineSilverSettlementType {
  metalAgainstOrder('metal_against_order', 'Metal Against Order'),
  explicitCashSettlement(
    'explicit_cash_settlement',
    'Explicit Cash Settlement',
  );

  const FineSilverSettlementType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineSilverSettlementType fromDb(String? raw) =>
      raw == 'explicit_cash_settlement'
      ? explicitCashSettlement
      : metalAgainstOrder;
}

class FineSilverBalanceSummary {
  const FineSilverBalanceSummary({
    required this.totalFineWeightMg,
    required this.totalValuePaise,
    required this.lotCount,
  });

  final int totalFineWeightMg;
  final int totalValuePaise;
  final int lotCount;
}

class FineSilverDeposit {
  const FineSilverDeposit({
    required this.id,
    required this.businessId,
    required this.customerId,
    this.customerName,
    required this.receiptNumber,
    required this.receivedAt,
    this.holdingType = FineSilverHoldingType.customerOwned,
    required this.grossWeightMg,
    required this.touchScaled,
    this.assayNote,
    this.verifiedTouchScaled,
    required this.fineWeightMg,
    this.rateLockId,
    this.rateLockNumber,
    this.agreedRateE4PerG,
    this.rateBasis = 'per_gram',
    this.deductionBps = 0,
    this.deductionPaise = 0,
    this.grossFineValuePaise = 0,
    this.acceptedValuePaise = 0,
    this.remainingFineWeightMg = 0,
    this.remainingValuePaise = 0,
    this.manualOverrideReason,
    this.notes,
    this.status = FineSilverLotStatus.active,
    required this.idempotencyKey,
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
  final String receiptNumber;
  final String receivedAt;
  final FineSilverHoldingType holdingType;
  final int grossWeightMg;
  final int touchScaled;
  final String? assayNote;
  final int? verifiedTouchScaled;
  final int fineWeightMg;
  final String? rateLockId;
  final String? rateLockNumber;
  final int? agreedRateE4PerG;
  final String rateBasis;
  final int deductionBps;
  final int deductionPaise;
  final int grossFineValuePaise;
  final int acceptedValuePaise;

  /// Derived from append-only `fine_silver_movements` for this lot.
  final int remainingFineWeightMg;
  final int remainingValuePaise;

  final String? manualOverrideReason;
  final String? notes;
  final FineSilverLotStatus status;
  final String idempotencyKey;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Map<String, Object?> toMap() => {
    'id': id,
    'business_id': businessId,
    'customer_id': customerId,
    'receipt_number': receiptNumber,
    'received_at': receivedAt,
    'holding_type': holdingType.dbValue,
    'gross_weight_mg': grossWeightMg,
    'touch_scaled': touchScaled,
    'assay_note': assayNote,
    'verified_touch_scaled': verifiedTouchScaled,
    'fine_weight_mg': fineWeightMg,
    'rate_lock_id': rateLockId,
    'agreed_rate_e4_per_g': agreedRateE4PerG,
    'rate_basis': rateBasis,
    'deduction_bps': deductionBps,
    'deduction_paise': deductionPaise,
    'gross_fine_value_paise': grossFineValuePaise,
    'accepted_value_paise': acceptedValuePaise,
    'manual_override_reason': manualOverrideReason,
    'notes': notes,
    'status': status.dbValue,
    'idempotency_key': idempotencyKey,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory FineSilverDeposit.fromMap(
    Map<String, Object?> map, {
    String? customerName,
    String? rateLockNumber,
    int? remainingFineWeightMg,
    int? remainingValuePaise,
  }) => FineSilverDeposit(
    id: map['id']! as String,
    businessId: map['business_id']! as String,
    customerId: map['customer_id']! as String,
    customerName: customerName ?? (map['customer_name'] as String?),
    receiptNumber: map['receipt_number']! as String,
    receivedAt: map['received_at']! as String,
    holdingType: FineSilverHoldingType.fromDb(map['holding_type'] as String?),
    grossWeightMg: map['gross_weight_mg'] as int? ?? 0,
    touchScaled: map['touch_scaled'] as int? ?? 0,
    assayNote: map['assay_note'] as String?,
    verifiedTouchScaled: map['verified_touch_scaled'] as int?,
    fineWeightMg: map['fine_weight_mg'] as int? ?? 0,
    rateLockId: map['rate_lock_id'] as String?,
    rateLockNumber: rateLockNumber ?? (map['rate_lock_number'] as String?),
    agreedRateE4PerG: map['agreed_rate_e4_per_g'] as int?,
    rateBasis: map['rate_basis'] as String? ?? 'per_gram',
    deductionBps: map['deduction_bps'] as int? ?? 0,
    deductionPaise: map['deduction_paise'] as int? ?? 0,
    grossFineValuePaise: map['gross_fine_value_paise'] as int? ?? 0,
    acceptedValuePaise: map['accepted_value_paise'] as int? ?? 0,
    remainingFineWeightMg:
        remainingFineWeightMg ?? (map['remaining_fine_weight_mg'] as int? ?? 0),
    remainingValuePaise:
        remainingValuePaise ?? (map['remaining_value_paise'] as int? ?? 0),
    manualOverrideReason: map['manual_override_reason'] as String?,
    notes: map['notes'] as String?,
    status: FineSilverLotStatus.fromDb(map['status'] as String?),
    idempotencyKey: map['idempotency_key']! as String,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
