import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rational/rational.dart';
import 'package:silvershop_management/core/utils/precision.dart';
import 'package:silvershop_management/shared/models/business_enums.dart';

void main() {
  group('SilverCalculator rate & markup formulas', () {
    test('RATE-01: ₹150,000/kg with 2% markup = ₹153,000/kg', () {
      final result = SilverCalculator.applyMarkupToKgRate(
        baseRate: RatePerKg.fromRupeesString('150000'),
        markup: PercentageBps.fromPercentString('2'),
      );
      expect(result.paisePerKg, 15300000);
    });

    test('RATE-02: ₹200,000/kg with 2% markup = ₹204,000/kg', () {
      final result = SilverCalculator.applyMarkupToKgRate(
        baseRate: RatePerKg.fromRupeesString('200000'),
        markup: PercentageBps.fromPercentString('2'),
      );
      expect(result.paisePerKg, 20400000);
    });

    test('RATE-03: ₹100,000/kg with 3% markup = ₹103,000/kg', () {
      final result = SilverCalculator.applyMarkupToKgRate(
        baseRate: RatePerKg.fromRupeesString('100000'),
        markup: PercentageBps.fromPercentString('3'),
      );
      expect(result.paisePerKg, 10300000);
    });

    test('RATE-04: ₹153,000/kg converts to ₹153.0000/g', () {
      final perKg = RatePerKg.fromRupeesString('153000');
      final perG = perKg.toRatePerGram();
      expect(perG.e4PerGram, 1530000);
      expect(perG.toRupeesPerGramDecimal(), Decimal.parse('153'));
    });

    test(
      'paise/kg -> rate_e4_per_g uses exact rounding, not integer truncation',
      () {
        // 15300005 paise/kg => 1530000.5 e4/g
        const rate = RatePerKg.fromPaise(15300005);
        expect(
          rate.toRatePerGram(policy: RoundingPolicy.halfUp).e4PerGram,
          1530001,
        );
        expect(
          rate.toRatePerGram(policy: RoundingPolicy.halfEven).e4PerGram,
          1530000,
        );
        expect(
          rate.toRatePerGram(policy: RoundingPolicy.floor).e4PerGram,
          1530000,
        );
      },
    );

    test('RATE-07: rejects negative or zero silver rates', () {
      expect(() => RatePerKg.fromRupeesString('-100'), throwsArgumentError);
      expect(() => RatePerKg.fromRupeesString('0'), throwsArgumentError);
    });
  });

  group('SilverCalculator fine silver formulas', () {
    test('FINE-01: 1,000 g at 925 touch = 925.000 g fine', () {
      final fine = SilverCalculator.calculateFineWeight(
        grossWeight: Weight.fromGramsString('1000'),
        touch: Touch.fromPerThousandString('925'),
      );
      expect(fine.milligrams, 925000);
    });

    test('FINE-02: 500 g at 999 touch = 499.500 g fine', () {
      final fine = SilverCalculator.calculateFineWeight(
        grossWeight: Weight.fromGramsString('500'),
        touch: Touch.fromPerThousandString('999'),
      );
      expect(fine.milligrams, 499500);
    });

    test(
      'FINE-03 (errata confirmed): ₹138,750 with 2% deduction = ₹135,975.00',
      () {
        final fineWeight = SilverCalculator.calculateFineWeight(
          grossWeight: Weight.fromGramsString('1000'),
          touch: Touch.fromPerThousandString('925'),
        );
        final grossValue = SilverCalculator.calculateFineValue(
          fineWeight: fineWeight,
          ratePerGram: RatePerKg.fromRupeesString('150000').toRatePerGram(),
        );
        expect(grossValue.paise, 13875000);

        final accepted = SilverCalculator.applyDeduction(
          grossValue: grossValue,
          deduction: PercentageBps.fromPercentString('2'),
        );
        expect(accepted.paise, 13597500);
        expect(accepted.toRupeesDecimal(), Decimal.parse('135975'));
      },
    );

    test('FINE-07: rejects touch outside (0, 1000]', () {
      expect(() => Touch.fromPerThousandString('1001'), throwsRangeError);
      expect(() => Touch.fromPerThousandString('0'), throwsRangeError);
      expect(() => Touch.fromPerThousandString('-5'), throwsRangeError);
    });
  });

  group('RoundingHelper', () {
    test('handles halfUp, halfEven, floor, and ceil accurately', () {
      final posHalf = Rational(BigInt.from(5), BigInt.from(2)); // 2.5
      final negHalf = Rational(BigInt.from(-5), BigInt.from(2)); // -2.5

      expect(
        RoundingHelper.roundRationalToBigInt(posHalf, RoundingPolicy.halfUp),
        BigInt.from(3),
      );
      expect(
        RoundingHelper.roundRationalToBigInt(posHalf, RoundingPolicy.halfEven),
        BigInt.from(2),
      );
      expect(
        RoundingHelper.roundRationalToBigInt(posHalf, RoundingPolicy.floor),
        BigInt.from(2),
      );
      expect(
        RoundingHelper.roundRationalToBigInt(posHalf, RoundingPolicy.ceil),
        BigInt.from(3),
      );

      expect(
        RoundingHelper.roundRationalToBigInt(negHalf, RoundingPolicy.halfUp),
        BigInt.from(-3),
      );
      expect(
        RoundingHelper.roundRationalToBigInt(negHalf, RoundingPolicy.floor),
        BigInt.from(-3),
      );
      expect(
        RoundingHelper.roundRationalToBigInt(negHalf, RoundingPolicy.ceil),
        BigInt.from(-2),
      );
    });
  });
}
