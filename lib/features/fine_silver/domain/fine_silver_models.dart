import 'package:flutter/foundation.dart';

import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';

/// Explicit ownership mode for every fine silver deposit lot.
/// Never silently assumed!
enum FineSilverOwnershipMode {
  customerOwned('customer_owned', 'Customer-Owned Metal Held'),
  outrightPurchase('outright_purchase', 'Outright Purchase by Business');

  const FineSilverOwnershipMode(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineSilverOwnershipMode fromDbValue(String? value) {
    return FineSilverOwnershipMode.values.firstWhere(
      (m) => m.dbValue == value,
      orElse: () => FineSilverOwnershipMode.customerOwned,
    );
  }
}

enum TouchBasis {
  declared('declared', 'Declared Touch'),
  tested('tested', 'Tested / Verified Touch'),
  manualOverride('manual_override', 'Manual Override');

  const TouchBasis(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static TouchBasis fromDbValue(String? value) {
    return TouchBasis.values.firstWhere(
      (b) => b.dbValue == value,
      orElse: () => TouchBasis.declared,
    );
  }
}

enum FineSilverLotStatus {
  available('available', 'Available'),
  partiallyUsed('partially_used', 'Partially Used'),
  fullyUsed('fully_used', 'Fully Used'),
  returned('returned', 'Returned to Customer'),
  reversed('reversed', 'Reversed');

  const FineSilverLotStatus(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineSilverLotStatus fromDbValue(String? value) {
    return FineSilverLotStatus.values.firstWhere(
      (s) => s.dbValue == value,
      orElse: () => FineSilverLotStatus.available,
    );
  }
}

enum FineSilverMovementType {
  deposit('deposit', 'Deposit'),
  partialUsage('partial_usage', 'Partial Usage'),
  fullUsage('full_usage', 'Full Usage'),
  manufacturingConsumption(
    'manufacturing_consumption',
    'Manufacturing Consumption',
  ),
  returnedToCustomer('returned_to_customer', 'Returned to Customer'),
  adjustment('adjustment', 'Adjustment'),
  reversal('reversal', 'Reversal');

  const FineSilverMovementType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static FineSilverMovementType fromDbValue(String? value) {
    return FineSilverMovementType.values.firstWhere(
      (t) => t.dbValue == value,
      orElse: () => FineSilverMovementType.adjustment,
    );
  }
}

@immutable
final class FineSilverDepositLot {
  const FineSilverDepositLot({
    required this.id,
    required this.businessId,
    required this.depositNumber,
    required this.customerId,
    this.customerName = '',
    required this.depositDate,
    required this.ownershipMode,
    required this.grossWeightMg,
    required this.declaredTouchX100,
    this.testedTouchX100,
    required this.appliedTouchX100,
    required this.appliedTouchBasis,
    required this.touchVerificationStatus,
    this.overrideReason,
    required this.fineWeightMg,
    this.rateLockId,
    required this.appliedRateMicroInrPerG,
    required this.rateSource,
    required this.rateEffectiveAt,
    required this.valuationMode,
    required this.deductionBasis,
    required this.deductionPctX10000,
    required this.grossFineValuePaise,
    required this.deductionAmountPaise,
    required this.acceptedFineWeightMg,
    required this.acceptedValuePaise,
    this.ledgerEntryId,
    this.stockMovementId,
    required this.status,
    this.notes,
    this.usedFineMg = 0,
    this.returnedFineMg = 0,
    this.remainingFineMg = 0,
  });

  final String id;
  final String businessId;
  final String depositNumber;
  final String customerId;
  final String customerName;
  final String depositDate;
  final FineSilverOwnershipMode ownershipMode;
  final int grossWeightMg;
  final int declaredTouchX100;
  final int? testedTouchX100;
  final int appliedTouchX100;
  final TouchBasis appliedTouchBasis;
  final String touchVerificationStatus;
  final String? overrideReason;
  final int fineWeightMg;
  final String? rateLockId;
  final int appliedRateMicroInrPerG;
  final String rateSource;
  final String rateEffectiveAt;
  final FineValuationMode valuationMode;
  final FineDeductionBasis deductionBasis;
  final int deductionPctX10000;
  final int grossFineValuePaise;
  final int deductionAmountPaise;
  final int acceptedFineWeightMg;
  final int acceptedValuePaise;
  final String? ledgerEntryId;
  final String? stockMovementId;
  final FineSilverLotStatus status;
  final String? notes;
  final int usedFineMg;
  final int returnedFineMg;
  final int remainingFineMg;

  WeightMg get grossWeight => WeightMg(grossWeightMg);
  WeightMg get fineWeight => WeightMg(fineWeightMg);
  WeightMg get acceptedFineWeight => WeightMg(acceptedFineWeightMg);
  WeightMg get remainingFineWeight => WeightMg(remainingFineMg);
  MoneyPaise get acceptedValue => MoneyPaise(acceptedValuePaise);

  factory FineSilverDepositLot.fromMap(Map<String, Object?> map) {
    return FineSilverDepositLot(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      depositNumber: map['deposit_number']! as String,
      customerId: map['customer_id']! as String,
      customerName: map['customer_name'] as String? ?? '',
      depositDate: map['deposit_date']! as String,
      ownershipMode: FineSilverOwnershipMode.fromDbValue(
        map['ownership_mode'] as String?,
      ),
      grossWeightMg: (map['gross_weight_mg'] as int?) ?? 0,
      declaredTouchX100: (map['declared_touch_x100'] as int?) ?? 0,
      testedTouchX100: map['tested_touch_x100'] as int?,
      appliedTouchX100: (map['applied_touch_x100'] as int?) ?? 0,
      appliedTouchBasis: TouchBasis.fromDbValue(
        map['applied_touch_basis'] as String?,
      ),
      touchVerificationStatus:
          map['touch_verification_status'] as String? ?? 'declared_only',
      overrideReason: map['override_reason'] as String?,
      fineWeightMg: (map['fine_weight_mg'] as int?) ?? 0,
      rateLockId: map['rate_lock_id'] as String?,
      appliedRateMicroInrPerG:
          (map['applied_rate_micro_inr_per_g'] as int?) ?? 0,
      rateSource: map['rate_source'] as String? ?? '',
      rateEffectiveAt: map['rate_effective_at'] as String? ?? '',
      valuationMode: FineValuationMode.fromDbValue(
        map['valuation_mode'] as String?,
      ),
      deductionBasis: FineDeductionBasis.fromDbValue(
        map['deduction_basis'] as String?,
      ),
      deductionPctX10000: (map['deduction_pct_x10000'] as int?) ?? 0,
      grossFineValuePaise: (map['gross_fine_value_paise'] as int?) ?? 0,
      deductionAmountPaise: (map['deduction_amount_paise'] as int?) ?? 0,
      acceptedFineWeightMg: (map['accepted_fine_weight_mg'] as int?) ?? 0,
      acceptedValuePaise: (map['accepted_value_paise'] as int?) ?? 0,
      ledgerEntryId: map['ledger_entry_id'] as String?,
      stockMovementId: map['stock_movement_id'] as String?,
      status: FineSilverLotStatus.fromDbValue(map['status'] as String?),
      notes: map['notes'] as String?,
      usedFineMg: (map['used_fine_mg'] as int?) ?? 0,
      returnedFineMg: (map['returned_fine_mg'] as int?) ?? 0,
      remainingFineMg: (map['remaining_fine_mg'] as int?) ?? 0,
    );
  }
}

@immutable
final class FineSilverMovementRecord {
  const FineSilverMovementRecord({
    required this.id,
    required this.depositId,
    required this.customerId,
    required this.movementDate,
    required this.movementType,
    required this.grossWeightDeltaMg,
    required this.fineWeightDeltaMg,
    required this.sourceType,
    this.sourceId,
    this.reason,
    this.notes,
  });

  final String id;
  final String depositId;
  final String customerId;
  final String movementDate;
  final FineSilverMovementType movementType;
  final int grossWeightDeltaMg;
  final int fineWeightDeltaMg;
  final String sourceType;
  final String? sourceId;
  final String? reason;
  final String? notes;

  factory FineSilverMovementRecord.fromMap(Map<String, Object?> map) {
    return FineSilverMovementRecord(
      id: map['id']! as String,
      depositId: map['deposit_id']! as String,
      customerId: map['customer_id']! as String,
      movementDate: map['movement_date']! as String,
      movementType: FineSilverMovementType.fromDbValue(
        map['movement_type'] as String?,
      ),
      grossWeightDeltaMg: (map['gross_weight_delta_mg'] as int?) ?? 0,
      fineWeightDeltaMg: (map['fine_weight_delta_mg'] as int?) ?? 0,
      sourceType: map['source_type'] as String? ?? '',
      sourceId: map['source_id'] as String?,
      reason: map['reason'] as String?,
      notes: map['notes'] as String?,
    );
  }
}

@immutable
final class CreateFineSilverDepositInput {
  const CreateFineSilverDepositInput({
    required this.customerId,
    required this.depositDate,
    required this.ownershipMode,
    required this.grossWeightMg,
    required this.declaredTouchX100,
    this.testedTouchX100,
    this.manualOverrideTouchX100,
    this.overrideReason,
    required this.appliedRateMicroInrPerG,
    required this.rateSource,
    required this.rateEffectiveAt,
    required this.valuationMode,
    required this.deductionBasis,
    this.deductionPctX10000 = 0,
    this.directAgreedValuePaise,
    this.addPurchasedToBusinessStock = true,
    this.notes,
  });

  final String customerId;
  final DateTime depositDate;
  final FineSilverOwnershipMode ownershipMode;
  final int grossWeightMg;
  final int declaredTouchX100;
  final int? testedTouchX100;
  final int? manualOverrideTouchX100;
  final String? overrideReason;
  final int appliedRateMicroInrPerG;
  final String rateSource;
  final DateTime rateEffectiveAt;
  final FineValuationMode valuationMode;
  final FineDeductionBasis deductionBasis;
  final int deductionPctX10000;
  final int? directAgreedValuePaise;

  /// Only used when `ownershipMode == outrightPurchase`.
  final bool addPurchasedToBusinessStock;
  final String? notes;
}
