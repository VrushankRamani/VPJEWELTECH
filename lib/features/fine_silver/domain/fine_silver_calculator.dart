import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';

final class FineSilverCalculationResult {
  const FineSilverCalculationResult({
    required this.fineWeightMg,
    required this.grossFineValuePaise,
    required this.deductionAmountPaise,
    required this.acceptedFineWeightMg,
    required this.acceptedValuePaise,
  });

  final int fineWeightMg;
  final int grossFineValuePaise;
  final int deductionAmountPaise;
  final int acceptedFineWeightMg;
  final int acceptedValuePaise;
}

/// Pure integer / BigInt calculator for customer fine-silver deposits.
///
/// Verified Phase 0 reference (`FINE-03`):
/// - Gross = `1,000 g` (`1,000,000 mg`)
/// - Touch = `925` (`92500`)
/// - Fine weight = `925 g` (`925,000 mg`)
/// - Rate = `₹150/g` (`150,000,000 micro-INR/g`)
/// - Gross fine value = `₹138,750.00` (`13,875,000 paise`)
/// - Deduction = `2%` (`20,000`) = `₹2,775.00`
/// - Accepted value = **`₹135,975.00`** (`13,597,500 paise`)
abstract final class FineSilverCalculator {
  static FineSilverCalculationResult calculate({
    required int grossWeightMg,
    required int appliedTouchX100,
    required int appliedRateMicroInrPerG,
    required FineValuationMode valuationMode,
    required FineDeductionBasis deductionBasis,
    int deductionPctX10000 = 0,
    int? directAgreedValuePaise,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (grossWeightMg <= 0) {
      throw ArgumentError('Gross weight must be greater than zero.');
    }
    if (deductionPctX10000 < 0 ||
        deductionPctX10000 > PercentageX10000.hundredPct) {
      throw ArgumentError('Deduction percentage must be between 0% and 100%.');
    }

    final touch = TouchX100(appliedTouchX100);
    final fineMg = WeightMg(
      grossWeightMg,
    ).fineWeight(touch, rounding: rounding).milligrams;

    // Raw value before deduction: fineMg * rateMicroInrPerG / 10,000,000 -> paise.
    final grossValuePaise = roundDiv(
      BigInt.from(fineMg) * BigInt.from(appliedRateMicroInrPerG),
      BigInt.from(10000000),
      rounding,
    ).toInt();

    if (valuationMode == FineValuationMode.metalOnly) {
      final acceptedFineMg = deductionBasis == FineDeductionBasis.fineWeight
          ? roundDiv(
              BigInt.from(fineMg) *
                  BigInt.from(PercentageX10000.hundredPct - deductionPctX10000),
              BigInt.from(PercentageX10000.hundredPct),
              rounding,
            ).toInt()
          : fineMg;
      return FineSilverCalculationResult(
        fineWeightMg: fineMg,
        grossFineValuePaise: 0,
        deductionAmountPaise: 0,
        acceptedFineWeightMg: acceptedFineMg,
        acceptedValuePaise: 0,
      );
    }

    if (valuationMode == FineValuationMode.directAgreed) {
      final agreed = directAgreedValuePaise ?? grossValuePaise;
      if (agreed < 0) {
        throw ArgumentError('Direct agreed value cannot be negative.');
      }
      return FineSilverCalculationResult(
        fineWeightMg: fineMg,
        grossFineValuePaise: grossValuePaise,
        deductionAmountPaise: 0,
        acceptedFineWeightMg: fineMg,
        acceptedValuePaise: agreed,
      );
    }

    // Standard formula valuation with explicit deduction basis.
    var acceptedFineMg = fineMg;
    var acceptedValuePaise = grossValuePaise;
    var deductionPaise = 0;

    if (deductionPctX10000 > 0) {
      final factor = BigInt.from(
        PercentageX10000.hundredPct - deductionPctX10000,
      );
      final denom = BigInt.from(PercentageX10000.hundredPct);

      switch (deductionBasis) {
        case FineDeductionBasis.none:
          break;
        case FineDeductionBasis.fineWeight:
          acceptedFineMg = roundDiv(
            BigInt.from(fineMg) * factor,
            denom,
            rounding,
          ).toInt();
          acceptedValuePaise = roundDiv(
            BigInt.from(acceptedFineMg) * BigInt.from(appliedRateMicroInrPerG),
            BigInt.from(10000000),
            rounding,
          ).toInt();
          deductionPaise = grossValuePaise - acceptedValuePaise;
          break;
        case FineDeductionBasis.rate:
          final effRate = roundDiv(
            BigInt.from(appliedRateMicroInrPerG) * factor,
            denom,
            rounding,
          );
          acceptedValuePaise = roundDiv(
            BigInt.from(fineMg) * effRate,
            BigInt.from(10000000),
            rounding,
          ).toInt();
          deductionPaise = grossValuePaise - acceptedValuePaise;
          break;
        case FineDeductionBasis.finalValue:
          acceptedValuePaise = roundDiv(
            BigInt.from(grossValuePaise) * factor,
            denom,
            rounding,
          ).toInt();
          deductionPaise = grossValuePaise - acceptedValuePaise;
          break;
      }
    }

    return FineSilverCalculationResult(
      fineWeightMg: fineMg,
      grossFineValuePaise: grossValuePaise,
      deductionAmountPaise: deductionPaise,
      acceptedFineWeightMg: acceptedFineMg,
      acceptedValuePaise: acceptedValuePaise,
    );
  }
}
