import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import 'silver_rate_models.dart';

/// Result of converting and calculating a market rate entry.
final class CalculatedRateBreakdown {
  const CalculatedRateBreakdown({
    required this.basePerKg,
    required this.basePerGram,
    required this.sellingPerKg,
    required this.sellingPerGram,
    required this.finePerKg,
    required this.finePerGram,
  });

  final RatePerKgPaise basePerKg;
  final RateMicroInrPerG basePerGram;
  final RatePerKgPaise sellingPerKg;
  final RateMicroInrPerG sellingPerGram;
  final RatePerKgPaise finePerKg;
  final RateMicroInrPerG finePerGram;
}

/// Simple, explainable fixed-precision silver rate calculations.
///
/// Every calculation uses integer / BigInt math (never `double`).
abstract final class RateCalculator {
  /// Converts an entered rate in either `₹/kg` or `₹/g` into both exact units.
  ///
  /// Example:
  /// - ₹150,000/kg -> `15000000` paise/kg and `150000000` micro-INR/g.
  static ({RatePerKgPaise perKg, RateMicroInrPerG perGram}) normalizeInputRate({
    required int rateValue,
    required RateInputUnit unit,
    required RoundingMode rounding,
  }) {
    if (rateValue <= 0) {
      throw ArgumentError('Silver rate must be greater than zero.');
    }
    if (unit == RateInputUnit.kg) {
      final perKg = RatePerKgPaise(rateValue);
      return (perKg: perKg, perGram: perKg.toPerGram());
    } else {
      final perGram = RateMicroInrPerG(rateValue);
      return (perKg: perGram.toPerKg(rounding: rounding), perGram: perGram);
    }
  }

  /// Calculates the selling rate from the market rate and business markup:
  /// `selling_rate = market_rate × (1 + markup_percentage / 100)`.
  ///
  /// Example: ₹150,000/kg with 2% markup = ₹153,000/kg.
  static RatePerKgPaise calculateSellingRatePerKg({
    required RatePerKgPaise baseRatePerKg,
    required PercentageX10000 markup,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    return baseRatePerKg.applyMarkup(markup, rounding: rounding);
  }

  /// Calculates the fine silver valuation rate separately from selling markup.
  ///
  /// Selling markup is NEVER mixed into fine silver deduction:
  /// - If deduction basis is `rate` or `final_value`, deducts from the base rate:
  ///   `fine_rate = base_rate × (1 - deduction_percentage / 100)`.
  /// - If deduction basis is `none` or `fine_weight`, keeps base rate unchanged
  ///   (a fine-weight deduction would apply to weight during Phase 4 deposits).
  static RatePerKgPaise calculateFineSilverRatePerKg({
    required RatePerKgPaise baseRatePerKg,
    required PercentageX10000 deduction,
    required FineDeductionBasis deductionBasis,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (deduction.value < 0 || deduction.value > PercentageX10000.hundredPct) {
      throw ArgumentError('Fine silver deduction must be between 0% and 100%.');
    }

    final shouldDeductRate =
        deductionBasis == FineDeductionBasis.rate ||
        deductionBasis == FineDeductionBasis.finalValue;

    if (!shouldDeductRate || deduction.value == 0) {
      return baseRatePerKg;
    }

    final factor =
        BigInt.from(PercentageX10000.hundredPct) - BigInt.from(deduction.value);
    final result = roundDiv(
      BigInt.from(baseRatePerKg.paisePerKg) * factor,
      BigInt.from(PercentageX10000.hundredPct),
      rounding,
    );
    return RatePerKgPaise(result.toInt());
  }

  /// Computes all rate snapshots together using one explicit rounding mode.
  static CalculatedRateBreakdown computeBreakdown({
    required int rateValue,
    required RateInputUnit inputUnit,
    required PercentageX10000 markup,
    required PercentageX10000 fineDeduction,
    required FineDeductionBasis fineDeductionBasis,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    final normalized = normalizeInputRate(
      rateValue: rateValue,
      unit: inputUnit,
      rounding: rounding,
    );
    final sellingKg = calculateSellingRatePerKg(
      baseRatePerKg: normalized.perKg,
      markup: markup,
      rounding: rounding,
    );
    final fineKg = calculateFineSilverRatePerKg(
      baseRatePerKg: normalized.perKg,
      deduction: fineDeduction,
      deductionBasis: fineDeductionBasis,
      rounding: rounding,
    );

    return CalculatedRateBreakdown(
      basePerKg: normalized.perKg,
      basePerGram: normalized.perGram,
      sellingPerKg: sellingKg,
      sellingPerGram: sellingKg.toPerGram(),
      finePerKg: fineKg,
      finePerGram: fineKg.toPerGram(),
    );
  }

  /// Returns `true` when the saved rate is older than [thresholdHours].
  static bool isRateStale({
    required DateTime effectiveAt,
    required int thresholdHours,
    DateTime? now,
  }) {
    final currentTime = (now ?? DateTime.now()).toUtc();
    final age = currentTime.difference(effectiveAt.toUtc());
    return age.inMinutes >= thresholdHours * 60;
  }

  /// Determines the honest freshness status shown in the UI.
  static RateFreshnessStatus determineFreshness({
    required SilverRateRecord? rate,
    required int staleThresholdHours,
    DateTime? now,
  }) {
    if (rate == null) {
      return RateFreshnessStatus.unavailable;
    }
    final parsed = DateTime.tryParse(rate.effectiveAt);
    if (parsed == null) {
      return RateFreshnessStatus.stale;
    }
    if (isRateStale(
      effectiveAt: parsed,
      thresholdHours: staleThresholdHours,
      now: now,
    )) {
      return RateFreshnessStatus.stale;
    }
    if (rate.entryType == RateEntryType.provider) {
      return RateFreshnessStatus.verified;
    }
    return RateFreshnessStatus.manual;
  }
}
