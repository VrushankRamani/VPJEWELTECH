import 'package:flutter/foundation.dart';

/// Supported rounding modes for fixed-precision business math.
///
/// Confirmed Phase 0 default: [RoundingMode.halfUp] to paise (`₹0.01`).
enum RoundingMode {
  halfUp('half_up'),
  halfEven('half_even'),
  floor('floor'),
  ceil('ceil');

  const RoundingMode(this.dbValue);
  final String dbValue;

  static RoundingMode fromDbValue(String? value) {
    return RoundingMode.values.firstWhere(
      (mode) => mode.dbValue == value,
      orElse: () => RoundingMode.halfUp,
    );
  }
}

/// Exact BigInt division with explicit rounding and zero floating-point math.
BigInt roundDiv(BigInt numerator, BigInt denominator, RoundingMode mode) {
  if (denominator == BigInt.zero) {
    throw ArgumentError.value(denominator, 'denominator', 'Cannot divide by 0');
  }

  var num = numerator;
  var den = denominator;
  if (den.isNegative) {
    num = -num;
    den = -den;
  }

  final quotient = num ~/ den;
  final remainder = num.remainder(den);
  if (remainder == BigInt.zero) {
    return quotient;
  }

  final isPositive = !num.isNegative;
  final absRemTwice = remainder.abs() * BigInt.two;

  switch (mode) {
    case RoundingMode.halfUp:
      if (absRemTwice >= den) {
        return isPositive ? quotient + BigInt.one : quotient - BigInt.one;
      }
      return quotient;
    case RoundingMode.halfEven:
      if (absRemTwice > den) {
        return isPositive ? quotient + BigInt.one : quotient - BigInt.one;
      }
      if (absRemTwice == den && quotient.isOdd) {
        return isPositive ? quotient + BigInt.one : quotient - BigInt.one;
      }
      return quotient;
    case RoundingMode.floor:
      return isPositive ? quotient : quotient - BigInt.one;
    case RoundingMode.ceil:
      return isPositive ? quotient + BigInt.one : quotient;
  }
}

/// Parses a decimal string directly into a scaled integer using [BigInt].
/// Never passes through `double`, avoiding IEEE-754 representation drift.
BigInt parseScaledDecimal(
  String rawInput, {
  required int scaleDecimals,
  required String fieldName,
}) {
  final cleaned = rawInput.trim().replaceAll(',', '');
  if (cleaned.isEmpty) {
    throw FormatException('$fieldName cannot be empty');
  }

  final match = RegExp(r'^([+-])?(\d+)(?:\.(\d+))?$').firstMatch(cleaned);
  if (match == null) {
    throw FormatException('Invalid numeric value for $fieldName: "$rawInput"');
  }

  final isNegative = match.group(1) == '-';
  final wholePart = match.group(2)!;
  final fracPart = match.group(3) ?? '';

  if (fracPart.length > scaleDecimals) {
    throw FormatException(
      '$fieldName supports at most $scaleDecimals decimal places',
    );
  }

  final paddedFrac = fracPart.padRight(scaleDecimals, '0');
  final digits = BigInt.parse('$wholePart$paddedFrac');
  return isNegative ? -digits : digits;
}

String _formatScaled(BigInt value, int scaleDecimals) {
  final isNegative = value.isNegative;
  final absDigits = value.abs().toString().padLeft(scaleDecimals + 1, '0');
  final whole = absDigits.substring(0, absDigits.length - scaleDecimals);
  final frac = absDigits.substring(absDigits.length - scaleDecimals);
  final sign = isNegative ? '-' : '';
  return scaleDecimals == 0 ? '$sign$whole' : '$sign$whole.$frac';
}

String _groupIndianDigits(String digits) {
  if (digits.length <= 3) return digits;
  final lastThree = digits.substring(digits.length - 3);
  final remaining = digits.substring(0, digits.length - 3);
  final buffer = StringBuffer();
  for (var i = 0; i < remaining.length; i++) {
    final posFromRight = remaining.length - i;
    buffer.write(remaining[i]);
    if (posFromRight > 1 && posFromRight.isOdd) {
      buffer.write(',');
    }
  }
  return '$buffer,$lastThree';
}

/// Monetary amount in INR stored as integer paise (`₹1.00 = 100`).
@immutable
final class MoneyPaise implements Comparable<MoneyPaise> {
  const MoneyPaise(this.paise);

  factory MoneyPaise.fromRupees(int rupees, {int paise = 0}) {
    return MoneyPaise(rupees * 100 + paise);
  }

  factory MoneyPaise.parse(String rawInput) {
    final cleaned = rawInput.trim().replaceAll('₹', '');
    final scaled = parseScaledDecimal(
      cleaned,
      scaleDecimals: 2,
      fieldName: 'Amount',
    );
    return MoneyPaise(scaled.toInt());
  }

  static const zero = MoneyPaise(0);
  final int paise;

  MoneyPaise operator +(MoneyPaise other) => MoneyPaise(paise + other.paise);
  MoneyPaise operator -(MoneyPaise other) => MoneyPaise(paise - other.paise);
  MoneyPaise operator -() => MoneyPaise(-paise);

  /// Applies a percentage deduction: `value * (1 - deductionPct / 100)`.
  MoneyPaise applyDeduction(
    PercentageX10000 deduction, {
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (deduction.value < 0 || deduction.value > PercentageX10000.hundredPct) {
      throw ArgumentError.value(
        deduction.value,
        'deduction',
        'Deduction percentage must be between 0% and 100%',
      );
    }
    final factor =
        BigInt.from(PercentageX10000.hundredPct) - BigInt.from(deduction.value);
    final result = roundDiv(
      BigInt.from(paise) * factor,
      BigInt.from(PercentageX10000.hundredPct),
      rounding,
    );
    return MoneyPaise(result.toInt());
  }

  /// Rounds this amount to the nearest whole rupee, returning both the rounded
  /// total and the signed adjustment (`rounded - original`).
  ({MoneyPaise rounded, MoneyPaise adjustment}) roundToNearestRupee({
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    final rupees = roundDiv(BigInt.from(paise), BigInt.from(100), rounding);
    final rounded = MoneyPaise((rupees * BigInt.from(100)).toInt());
    return (rounded: rounded, adjustment: rounded - this);
  }

  /// Formats using Indian grouping, e.g. `₹1,35,975.00`.
  String formatInr({bool includeSymbol = true}) {
    final isNegative = paise < 0;
    final absVal = BigInt.from(paise).abs();
    final raw = _formatScaled(absVal, 2);
    final parts = raw.split('.');
    final grouped = _groupIndianDigits(parts[0]);
    final prefix = '${isNegative ? '-' : ''}${includeSymbol ? '₹' : ''}';
    return '$prefix$grouped.${parts[1]}';
  }

  @override
  int compareTo(MoneyPaise other) => paise.compareTo(other.paise);

  @override
  bool operator ==(Object other) => other is MoneyPaise && other.paise == paise;

  @override
  int get hashCode => paise.hashCode;

  @override
  String toString() => formatInr();
}

/// Weight stored as integer milligrams (`1 g = 1,000 mg`, `1 kg = 1,000,000 mg`).
@immutable
final class WeightMg implements Comparable<WeightMg> {
  const WeightMg(this.milligrams);

  factory WeightMg.fromGrams(int grams) => WeightMg(grams * 1000);
  factory WeightMg.fromKilograms(int kg) => WeightMg(kg * 1000000);

  factory WeightMg.parseGrams(String rawInput) {
    final scaled = parseScaledDecimal(
      rawInput,
      scaleDecimals: 3,
      fieldName: 'Weight (g)',
    );
    return WeightMg(scaled.toInt());
  }

  factory WeightMg.parseKilograms(String rawInput) {
    final scaled = parseScaledDecimal(
      rawInput,
      scaleDecimals: 6,
      fieldName: 'Weight (kg)',
    );
    return WeightMg(scaled.toInt());
  }

  static const zero = WeightMg(0);
  final int milligrams;

  WeightMg operator +(WeightMg other) =>
      WeightMg(milligrams + other.milligrams);
  WeightMg operator -(WeightMg other) =>
      WeightMg(milligrams - other.milligrams);

  /// Calculates fine silver equivalent: `gross_weight * touch_per_1000 / 1000`.
  WeightMg fineWeight(
    TouchX100 touch, {
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    final result = roundDiv(
      BigInt.from(milligrams) * BigInt.from(touch.value),
      BigInt.from(TouchX100.maxValue),
      rounding,
    );
    return WeightMg(result.toInt());
  }

  String formatGrams({bool trimTrailingZeros = false}) {
    final formatted = _formatScaled(BigInt.from(milligrams), 3);
    if (!trimTrailingZeros) return '$formatted g';
    final trimmed = formatted
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return '$trimmed g';
  }

  String formatKg({bool trimTrailingZeros = false}) {
    final formatted = _formatScaled(BigInt.from(milligrams), 6);
    if (!trimTrailingZeros) return '$formatted kg';
    final trimmed = formatted
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return '$trimmed kg';
  }

  @override
  int compareTo(WeightMg other) => milligrams.compareTo(other.milligrams);

  @override
  bool operator ==(Object other) =>
      other is WeightMg && other.milligrams == milligrams;

  @override
  int get hashCode => milligrams.hashCode;

  @override
  String toString() => formatGrams();
}

/// Touch/fineness per 1000 scaled by 100 (`0..100000`, e.g. `925` = `92500`, `999.5` = `99950`).
@immutable
final class TouchX100 implements Comparable<TouchX100> {
  TouchX100(this.value) {
    if (value < 0 || value > maxValue) {
      throw ArgumentError.value(
        value,
        'touch',
        'Touch must be between 0.00 and 1000.00',
      );
    }
  }

  factory TouchX100.parse(String rawInput) {
    final scaled = parseScaledDecimal(
      rawInput,
      scaleDecimals: 2,
      fieldName: 'Touch',
    );
    return TouchX100(scaled.toInt());
  }

  static const int maxValue = 100000;
  final int value;

  String format() {
    final formatted = _formatScaled(BigInt.from(value), 2);
    return formatted
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  @override
  int compareTo(TouchX100 other) => value.compareTo(other.value);

  @override
  bool operator ==(Object other) => other is TouchX100 && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => format();
}

/// Percentage scaled by 10,000 (`1% = 10000`, `100% = 1000000`).
@immutable
final class PercentageX10000 implements Comparable<PercentageX10000> {
  const PercentageX10000(this.value);

  factory PercentageX10000.parse(String rawInput) {
    final cleaned = rawInput.trim().replaceAll('%', '');
    final scaled = parseScaledDecimal(
      cleaned,
      scaleDecimals: 4,
      fieldName: 'Percentage',
    );
    return PercentageX10000(scaled.toInt());
  }

  static const int onePct = 10000;
  static const int hundredPct = 1000000;
  static const zero = PercentageX10000(0);

  final int value;

  String format() {
    final formatted = _formatScaled(BigInt.from(value), 4);
    final trimmed = formatted
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return '$trimmed%';
  }

  @override
  int compareTo(PercentageX10000 other) => value.compareTo(other.value);

  @override
  bool operator ==(Object other) =>
      other is PercentageX10000 && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => format();
}

/// Silver rate per kilogram stored as integer paise/kg (`₹150,000.00/kg = 15000000`).
@immutable
final class RatePerKgPaise implements Comparable<RatePerKgPaise> {
  RatePerKgPaise(this.paisePerKg) {
    if (paisePerKg <= 0) {
      throw ArgumentError.value(
        paisePerKg,
        'paisePerKg',
        'Silver rate must be strictly positive',
      );
    }
  }

  factory RatePerKgPaise.parse(String rawInput) {
    final cleaned = rawInput.trim().replaceAll('₹', '');
    final scaled = parseScaledDecimal(
      cleaned,
      scaleDecimals: 2,
      fieldName: 'Rate per kg',
    );
    return RatePerKgPaise(scaled.toInt());
  }

  final int paisePerKg;

  /// Applies percentage markup: `base * (1 + markup / 100)`.
  RatePerKgPaise applyMarkup(
    PercentageX10000 markup, {
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (markup.value < 0) {
      throw ArgumentError.value(
        markup.value,
        'markup',
        'Markup percentage cannot be negative',
      );
    }
    final factor =
        BigInt.from(PercentageX10000.hundredPct) + BigInt.from(markup.value);
    final result = roundDiv(
      BigInt.from(paisePerKg) * factor,
      BigInt.from(PercentageX10000.hundredPct),
      rounding,
    );
    return RatePerKgPaise(result.toInt());
  }

  /// Exact conversion from paise/kg to micro-INR/gram (`* 10`, zero rounding loss).
  RateMicroInrPerG toPerGram() => RateMicroInrPerG(paisePerKg * 10);

  String formatInrPerKg() => '${MoneyPaise(paisePerKg).formatInr()}/kg';

  @override
  int compareTo(RatePerKgPaise other) => paisePerKg.compareTo(other.paisePerKg);

  @override
  bool operator ==(Object other) =>
      other is RatePerKgPaise && other.paisePerKg == paisePerKg;

  @override
  int get hashCode => paisePerKg.hashCode;

  @override
  String toString() => formatInrPerKg();
}

/// Silver rate per gram stored as micro-INR/gram (`₹153.00/g = 153000000`).
@immutable
final class RateMicroInrPerG implements Comparable<RateMicroInrPerG> {
  RateMicroInrPerG(this.microInrPerG) {
    if (microInrPerG <= 0) {
      throw ArgumentError.value(
        microInrPerG,
        'microInrPerG',
        'Silver rate per gram must be strictly positive',
      );
    }
  }

  factory RateMicroInrPerG.parse(String rawInput) {
    final cleaned = rawInput.trim().replaceAll('₹', '');
    final scaled = parseScaledDecimal(
      cleaned,
      scaleDecimals: 6,
      fieldName: 'Rate per gram',
    );
    return RateMicroInrPerG(scaled.toInt());
  }

  final int microInrPerG;

  RatePerKgPaise toPerKg({RoundingMode rounding = RoundingMode.halfUp}) {
    final result = roundDiv(
      BigInt.from(microInrPerG),
      BigInt.from(10),
      rounding,
    );
    return RatePerKgPaise(result.toInt());
  }

  /// Calculates metal value in paise for the given weight:
  /// `paise = (microInrPerG * weightMg) / 10^7`.
  MoneyPaise valueForWeight(
    WeightMg weight, {
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    final result = roundDiv(
      BigInt.from(microInrPerG) * BigInt.from(weight.milligrams),
      BigInt.from(10000000),
      rounding,
    );
    return MoneyPaise(result.toInt());
  }

  String formatInrPerGram() {
    final raw = _formatScaled(BigInt.from(microInrPerG), 6);
    final trimmed = raw.replaceFirstMapped(
      RegExp(r'(\.\d{2,}?)0+$'),
      (match) => match.group(1)!,
    );
    return '₹$trimmed/g';
  }

  @override
  int compareTo(RateMicroInrPerG other) =>
      microInrPerG.compareTo(other.microInrPerG);

  @override
  bool operator ==(Object other) =>
      other is RateMicroInrPerG && other.microInrPerG == microInrPerG;

  @override
  int get hashCode => microInrPerG.hashCode;

  @override
  String toString() => formatInrPerGram();
}
