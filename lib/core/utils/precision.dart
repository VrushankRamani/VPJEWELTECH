import 'package:decimal/decimal.dart';
import 'package:rational/rational.dart';

import '../../shared/models/business_enums.dart';

/// Exact integer-scaled money represented in INR paise (`1 INR = 100 paise`).
class Money {
  const Money.fromPaise(this.paise);

  factory Money.fromRupeesDecimal(
    Decimal rupees, {
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final paiseRational = (rupees * Decimal.fromInt(100)).toRational();
    return Money.fromPaise(
      RoundingHelper.roundRationalToBigInt(paiseRational, policy).toInt(),
    );
  }

  factory Money.fromRupeesString(
    String raw, {
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final parsed = Decimal.parse(raw.trim());
    return Money.fromRupeesDecimal(parsed, policy: policy);
  }

  static const Money zero = Money.fromPaise(0);

  final int paise;

  Decimal toRupeesDecimal() =>
      (Rational(BigInt.from(paise), BigInt.from(100))).toDecimal();

  Money operator +(Money other) => Money.fromPaise(paise + other.paise);
  Money operator -(Money other) => Money.fromPaise(paise - other.paise);

  @override
  bool operator ==(Object other) => other is Money && other.paise == paise;

  @override
  int get hashCode => paise.hashCode;

  @override
  String toString() => 'Money(paise: $paise)';
}

/// Exact rate per kilogram stored in paise per kg.
class RatePerKg {
  const RatePerKg.fromPaise(this.paisePerKg)
    : assert(paisePerKg > 0, 'Rate per kg must be positive.');

  factory RatePerKg.fromRupeesString(
    String raw, {
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final paise = Money.fromRupeesString(raw, policy: policy).paise;
    if (paise <= 0) {
      throw ArgumentError.value(raw, 'raw', 'Rate must be greater than zero.');
    }
    return RatePerKg.fromPaise(paise);
  }

  final int paisePerKg;

  /// Converts `paise/kg` to `rate_e4_per_g` (`0.0001 INR/g`).
  ///
  /// Uses exact [Decimal]/[Rational] math: `rate_e4_per_g = paise_per_kg / 10`.
  /// Applies [policy] (default `half_up`) for non-zero trailing paise rather
  /// than truncating integer division.
  RatePerGram toRatePerGram({RoundingPolicy policy = RoundingPolicy.halfUp}) {
    final rational = Rational(BigInt.from(paisePerKg), BigInt.from(10));
    final rounded = RoundingHelper.roundRationalToBigInt(rational, policy);
    return RatePerGram.fromE4(rounded.toInt());
  }

  @override
  bool operator ==(Object other) =>
      other is RatePerKg && other.paisePerKg == paisePerKg;

  @override
  int get hashCode => paisePerKg.hashCode;
}

/// Exact rate per gram stored in 1/10,000 INR (`0.0001 ₹/g`).
class RatePerGram {
  const RatePerGram.fromE4(this.e4PerGram)
    : assert(e4PerGram > 0, 'Rate per gram must be positive.');

  final int e4PerGram;

  Decimal toRupeesPerGramDecimal() =>
      Rational(BigInt.from(e4PerGram), BigInt.from(10000)).toDecimal();

  @override
  bool operator ==(Object other) =>
      other is RatePerGram && other.e4PerGram == e4PerGram;

  @override
  int get hashCode => e4PerGram.hashCode;
}

/// Exact weight stored in milligrams (`1 g = 1,000 mg`, `1 kg = 1,000,000 mg`).
class Weight {
  const Weight.fromMilligrams(this.milligrams);

  factory Weight.fromGramsDecimal(
    Decimal grams, {
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final mgRational = (grams * Decimal.fromInt(1000)).toRational();
    return Weight.fromMilligrams(
      RoundingHelper.roundRationalToBigInt(mgRational, policy).toInt(),
    );
  }

  factory Weight.fromGramsString(
    String raw, {
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    return Weight.fromGramsDecimal(Decimal.parse(raw.trim()), policy: policy);
  }

  factory Weight.fromKilogramsDecimal(
    Decimal kg, {
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final mgRational = (kg * Decimal.fromInt(1000000)).toRational();
    return Weight.fromMilligrams(
      RoundingHelper.roundRationalToBigInt(mgRational, policy).toInt(),
    );
  }

  static const Weight zero = Weight.fromMilligrams(0);

  final int milligrams;

  Decimal toGramsDecimal() =>
      Rational(BigInt.from(milligrams), BigInt.from(1000)).toDecimal();

  Decimal toKilogramsDecimal() =>
      Rational(BigInt.from(milligrams), BigInt.from(1000000)).toDecimal();

  @override
  bool operator ==(Object other) =>
      other is Weight && other.milligrams == milligrams;

  @override
  int get hashCode => milligrams.hashCode;
}

/// Touch / purity out of 1000, scaled by 100 (`925 -> 92500`, `999.50 -> 99950`).
class Touch {
  Touch.fromScaled(this.scaled) {
    if (scaled < 1 || scaled > 100000) {
      throw RangeError.range(scaled, 1, 100000, 'touch_scaled');
    }
  }

  factory Touch.fromPerThousandString(String raw) {
    final parsed = Decimal.parse(raw.trim());
    final scaled = RoundingHelper.roundRationalToBigInt(
      (parsed * Decimal.fromInt(100)).toRational(),
      RoundingPolicy.halfUp,
    ).toInt();
    return Touch.fromScaled(scaled);
  }

  final int scaled;

  Decimal toPerThousandDecimal() =>
      Rational(BigInt.from(scaled), BigInt.from(100)).toDecimal();

  @override
  bool operator ==(Object other) => other is Touch && other.scaled == scaled;

  @override
  int get hashCode => scaled.hashCode;
}

/// Percentage represented in basis points (`1% = 100 bps`, `2.50% = 250 bps`).
class PercentageBps {
  PercentageBps.fromBps(this.bps) {
    if (bps < 0 || bps > 10000) {
      throw RangeError.range(bps, 0, 10000, 'bps');
    }
  }

  factory PercentageBps.fromPercentString(String raw) {
    final parsed = Decimal.parse(raw.trim());
    final bps = RoundingHelper.roundRationalToBigInt(
      (parsed * Decimal.fromInt(100)).toRational(),
      RoundingPolicy.halfUp,
    ).toInt();
    return PercentageBps.fromBps(bps);
  }

  final int bps;

  Decimal toPercentDecimal() =>
      Rational(BigInt.from(bps), BigInt.from(100)).toDecimal();

  @override
  bool operator ==(Object other) => other is PercentageBps && other.bps == bps;

  @override
  int get hashCode => bps.hashCode;
}

/// Pure integer-rational rounding helper (never uses floating point).
class RoundingHelper {
  RoundingHelper._();

  static BigInt roundRationalToBigInt(Rational value, RoundingPolicy policy) {
    final n = value.numerator;
    final d = value.denominator; // Rational guarantees d > 0.
    if (d == BigInt.one) return n;

    final quotient = n ~/ d; // Truncates toward zero.
    final remainder = n.remainder(d);
    if (remainder == BigInt.zero) return quotient;

    final isNegative = n.isNegative;
    final absRemainder = remainder.abs();
    final twiceRemainder = absRemainder * BigInt.two;

    switch (policy) {
      case RoundingPolicy.floor:
        return isNegative ? quotient - BigInt.one : quotient;
      case RoundingPolicy.ceil:
        return isNegative ? quotient : quotient + BigInt.one;
      case RoundingPolicy.halfUp:
        if (twiceRemainder >= d) {
          return isNegative ? quotient - BigInt.one : quotient + BigInt.one;
        }
        return quotient;
      case RoundingPolicy.halfEven:
        if (twiceRemainder > d) {
          return isNegative ? quotient - BigInt.one : quotient + BigInt.one;
        }
        if (twiceRemainder == d && quotient.isOdd) {
          return isNegative ? quotient - BigInt.one : quotient + BigInt.one;
        }
        return quotient;
    }
  }
}

/// Transparent silver valuation formulas using exact [Rational]/[Decimal] math.
class SilverCalculator {
  SilverCalculator._();

  /// `selling_rate = base_market_rate * (1 + markup_bps / 10000)`
  static RatePerKg applyMarkupToKgRate({
    required RatePerKg baseRate,
    required PercentageBps markup,
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final factor = Rational(
      BigInt.from(10000 + markup.bps),
      BigInt.from(10000),
    );
    final result = Rational(BigInt.from(baseRate.paisePerKg)) * factor;
    final rounded = RoundingHelper.roundRationalToBigInt(result, policy);
    return RatePerKg.fromPaise(rounded.toInt());
  }

  /// `fine_weight_mg = gross_weight_mg * touch_scaled / 100000`
  static Weight calculateFineWeight({
    required Weight grossWeight,
    required Touch touch,
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final result = Rational(
      BigInt.from(grossWeight.milligrams) * BigInt.from(touch.scaled),
      BigInt.from(100000),
    );
    return Weight.fromMilligrams(
      RoundingHelper.roundRationalToBigInt(result, policy).toInt(),
    );
  }

  /// `gross_fine_value_paise = fine_weight_g * agreed_rate_per_gram`
  static Money calculateFineValue({
    required Weight fineWeight,
    required RatePerGram ratePerGram,
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    // fine_weight_g = fine_weight_mg / 1000
    // rate_paise_per_g = rate_e4_per_g / 100
    // => paise = (fine_weight_mg * rate_e4_per_g) / 100000
    final result = Rational(
      BigInt.from(fineWeight.milligrams) * BigInt.from(ratePerGram.e4PerGram),
      BigInt.from(100000),
    );
    return Money.fromPaise(
      RoundingHelper.roundRationalToBigInt(result, policy).toInt(),
    );
  }

  /// `accepted_value = gross_fine_value * (1 - deduction_bps / 10000)`
  static Money applyDeduction({
    required Money grossValue,
    required PercentageBps deduction,
    RoundingPolicy policy = RoundingPolicy.halfUp,
  }) {
    final factor = Rational(
      BigInt.from(10000 - deduction.bps),
      BigInt.from(10000),
    );
    final result = Rational(BigInt.from(grossValue.paise)) * factor;
    return Money.fromPaise(
      RoundingHelper.roundRationalToBigInt(result, policy).toInt(),
    );
  }
}
