import 'package:flutter/foundation.dart';

import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/models/sync_status.dart';

enum RateEntryType {
  manual('manual', 'Manual Entry'),
  provider('provider', 'Authorized Provider'),
  correction('correction', 'Correction / Replacement');

  const RateEntryType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateEntryType fromDbValue(String? value) {
    return RateEntryType.values.firstWhere(
      (t) => t.dbValue == value,
      orElse: () => RateEntryType.manual,
    );
  }
}

enum RateInputUnit {
  kg('kg', 'Per Kilogram (₹/kg)'),
  g('g', 'Per Gram (₹/g)');

  const RateInputUnit(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static RateInputUnit fromDbValue(String? value) {
    return RateInputUnit.values.firstWhere(
      (u) => u.dbValue == value,
      orElse: () => RateInputUnit.kg,
    );
  }
}

/// Clear freshness label so an old rate is never shown as live.
enum RateFreshnessStatus {
  unavailable('Unavailable'),
  stale('Stale'),
  manual('Manual'),
  verified('Live / Verified');

  const RateFreshnessStatus(this.label);
  final String label;
}

@immutable
final class SilverRateRecord {
  const SilverRateRecord({
    required this.id,
    required this.businessId,
    required this.source,
    required this.entryType,
    this.sourceReference,
    this.purityBenchmark = '999',
    this.inputUnit = RateInputUnit.kg,
    required this.baseRatePaisePerKg,
    required this.baseRateMicroInrPerG,
    required this.markupPctX10000,
    required this.sellingRatePaisePerKg,
    required this.sellingRateMicroInrPerG,
    required this.fineDeductionPctX10000,
    required this.fineDeductionBasis,
    required this.fineRatePaisePerKg,
    required this.fineRateMicroInrPerG,
    required this.roundingMode,
    required this.effectiveAt,
    required this.fetchedAt,
    required this.status,
    this.replacesRateId,
    this.overrideReason,
    this.notes,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.syncStatus = SyncStatus.pending,
  });

  final String id;
  final String businessId;
  final String source;
  final RateEntryType entryType;
  final String? sourceReference;
  final String purityBenchmark;
  final RateInputUnit inputUnit;

  // Base market rate
  final int baseRatePaisePerKg;
  final int baseRateMicroInrPerG;

  // Selling rate snapshot (market rate + business markup)
  final int markupPctX10000;
  final int sellingRatePaisePerKg;
  final int sellingRateMicroInrPerG;

  // Fine silver valuation snapshot (separate from selling markup)
  final int fineDeductionPctX10000;
  final FineDeductionBasis fineDeductionBasis;
  final int fineRatePaisePerKg;
  final int fineRateMicroInrPerG;

  final RoundingMode roundingMode;
  final String effectiveAt;
  final String fetchedAt;
  final String status;
  final String? replacesRateId;
  final String? overrideReason;
  final String? notes;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final SyncStatus syncStatus;

  RatePerKgPaise get basePerKg => RatePerKgPaise(baseRatePaisePerKg);
  RateMicroInrPerG get basePerGram => RateMicroInrPerG(baseRateMicroInrPerG);
  RatePerKgPaise get sellingPerKg => RatePerKgPaise(sellingRatePaisePerKg);
  RateMicroInrPerG get sellingPerGram =>
      RateMicroInrPerG(sellingRateMicroInrPerG);
  RatePerKgPaise get finePerKg => RatePerKgPaise(fineRatePaisePerKg);
  RateMicroInrPerG get finePerGram => RateMicroInrPerG(fineRateMicroInrPerG);

  factory SilverRateRecord.fromMap(Map<String, Object?> map) {
    return SilverRateRecord(
      id: map['id']! as String,
      businessId: map['business_id']! as String,
      source: map['source']! as String,
      entryType: RateEntryType.fromDbValue(map['entry_type'] as String?),
      sourceReference: map['source_reference'] as String?,
      purityBenchmark: map['purity_benchmark'] as String? ?? '999',
      inputUnit: RateInputUnit.fromDbValue(map['input_unit'] as String?),
      baseRatePaisePerKg: map['base_rate_paise_per_kg']! as int,
      baseRateMicroInrPerG: map['base_rate_micro_inr_per_g']! as int,
      markupPctX10000: map['markup_pct_x10000'] as int? ?? 0,
      sellingRatePaisePerKg: map['selling_rate_paise_per_kg']! as int,
      sellingRateMicroInrPerG: map['selling_rate_micro_inr_per_g']! as int,
      fineDeductionPctX10000: map['fine_deduction_pct_x10000'] as int? ?? 0,
      fineDeductionBasis: FineDeductionBasis.fromDbValue(
        map['fine_deduction_basis'] as String?,
      ),
      fineRatePaisePerKg: map['fine_rate_paise_per_kg']! as int,
      fineRateMicroInrPerG: map['fine_rate_micro_inr_per_g']! as int,
      roundingMode: RoundingMode.fromDbValue(map['rounding_mode'] as String?),
      effectiveAt: map['effective_at']! as String,
      fetchedAt: map['fetched_at']! as String,
      status: map['status']! as String,
      replacesRateId: map['replaces_rate_id'] as String?,
      overrideReason: map['override_reason'] as String?,
      notes: map['notes'] as String?,
      createdAt: map['created_at']! as String,
      updatedAt: map['updated_at']! as String,
      createdBy: map['created_by'] as String?,
      syncStatus: SyncStatus.fromDbValue(map['sync_status'] as String?),
    );
  }
}

@immutable
final class SilverRateDashboardSummary {
  const SilverRateDashboardSummary({
    required this.currentRate,
    required this.previousRate,
    required this.freshness,
  });

  final SilverRateRecord? currentRate;
  final SilverRateRecord? previousRate;
  final RateFreshnessStatus freshness;
}

@immutable
final class CreateSilverRateInput {
  const CreateSilverRateInput({
    required this.rateValue,
    required this.inputUnit,
    required this.source,
    required this.effectiveAt,
    required this.markupPctX10000,
    required this.fineDeductionPctX10000,
    required this.fineDeductionBasis,
    required this.roundingMode,
    this.entryType = RateEntryType.manual,
    this.purityBenchmark = '999',
    this.sourceReference,
    this.replacesRateId,
    this.overrideReason,
    this.notes,
  });

  /// Positive integer rate in `paise/kg` when [inputUnit] is `kg`,
  /// or `micro-INR/g` when [inputUnit] is `g`.
  final int rateValue;
  final RateInputUnit inputUnit;
  final String source;
  final DateTime effectiveAt;
  final int markupPctX10000;
  final int fineDeductionPctX10000;
  final FineDeductionBasis fineDeductionBasis;
  final RoundingMode roundingMode;
  final RateEntryType entryType;
  final String purityBenchmark;
  final String? sourceReference;
  final String? replacesRateId;
  final String? overrideReason;
  final String? notes;
}
