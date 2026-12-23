import 'package:flutter_test/flutter_test.dart';
import 'package:vp_silver_wholesale/shared/models/precision_values.dart';

void main() {
  group('Silver rate markup & unit conversion (RATE-01..04, RATE-07)', () {
    test('RATE-01: 2% markup on ₹150,000/kg = ₹153,000/kg', () {
      final base = RatePerKgPaise.parse('150000');
      final markup = PercentageX10000.parse('2');
      final selling = base.applyMarkup(markup);
      expect(selling.paisePerKg, 15300000);
      expect(selling.formatInrPerKg(), '₹1,53,000.00/kg');
    });

    test('RATE-02: 2% markup on ₹200,000/kg = ₹204,000/kg', () {
      final base = RatePerKgPaise.parse('200000');
      final markup = PercentageX10000.parse('2');
      final selling = base.applyMarkup(markup);
      expect(selling.paisePerKg, 20400000);
    });

    test('RATE-03: 3% markup on ₹100,000/kg = ₹103,000/kg', () {
      final base = RatePerKgPaise.parse('100000');
      final markup = PercentageX10000.parse('3');
      final selling = base.applyMarkup(markup);
      expect(selling.paisePerKg, 10300000);
    });

    test('RATE-04: ₹153,000/kg converts exactly to ₹153/g', () {
      final kgRate = RatePerKgPaise.parse('153000');
      final gramRate = kgRate.toPerGram();
      expect(gramRate.microInrPerG, 153000000);
      expect(gramRate.formatInrPerGram(), '₹153.00/g');
    });

    test('RATE-07: rejects zero and negative rates', () {
      expect(() => RatePerKgPaise.parse('-100'), throwsArgumentError);
      expect(() => RatePerKgPaise(0), throwsArgumentError);
      expect(() => RateMicroInrPerG(-1), throwsArgumentError);
      expect(() => RateMicroInrPerG(0), throwsArgumentError);
    });
  });

  group('Fine silver & deduction precision (FINE-01..03, FINE-07)', () {
    test('FINE-01: 1,000 g at 925 touch = 925 g fine', () {
      final gross = WeightMg.parseGrams('1000');
      final touch = TouchX100.parse('925');
      final fine = gross.fineWeight(touch);
      expect(fine.milligrams, 925000);
      expect(fine.formatGrams(trimTrailingZeros: true), '925 g');
    });

    test('FINE-02: 500 g at 999 touch = 499.5 g fine', () {
      final gross = WeightMg.parseGrams('500');
      final touch = TouchX100.parse('999');
      final fine = gross.fineWeight(touch);
      expect(fine.milligrams, 499500);
      expect(fine.formatGrams(trimTrailingZeros: true), '499.5 g');
    });

    test(
      'FINE-03 (confirmed OQ-SPEC-01): 2% deduction on ₹138,750 = ₹135,975.00',
      () {
        final fineWeight = WeightMg.parseGrams('925');
        final ratePerG = RateMicroInrPerG.parse('150');
        final grossFineValue = ratePerG.valueForWeight(fineWeight);
        expect(grossFineValue.paise, 13875000);

        final accepted = grossFineValue.applyDeduction(
          PercentageX10000.parse('2'),
        );
        expect(accepted.paise, 13597500);
        expect(accepted.formatInr(), '₹1,35,975.00');
      },
    );

    test('FINE-07: rejects touch outside 0..1000', () {
      expect(() => TouchX100.parse('1001'), throwsArgumentError);
      expect(() => TouchX100.parse('-1'), throwsArgumentError);
      expect(() => TouchX100(100001), throwsArgumentError);
      expect(() => TouchX100(-1), throwsArgumentError);
    });
  });

  group('Rounding & parsing precision', () {
    test('roundDiv handles half_up and half_even accurately', () {
      expect(
        roundDiv(BigInt.from(5), BigInt.two, RoundingMode.halfUp),
        BigInt.from(3),
      );
      expect(
        roundDiv(BigInt.from(5), BigInt.two, RoundingMode.halfEven),
        BigInt.from(2),
      );
      expect(
        roundDiv(BigInt.from(7), BigInt.two, RoundingMode.halfEven),
        BigInt.from(4),
      );
      expect(
        roundDiv(BigInt.from(-5), BigInt.two, RoundingMode.halfUp),
        BigInt.from(-3),
      );
      expect(
        roundDiv(BigInt.from(5), BigInt.two, RoundingMode.floor),
        BigInt.from(2),
      );
      expect(
        roundDiv(BigInt.from(-5), BigInt.two, RoundingMode.floor),
        BigInt.from(-3),
      );
      expect(
        roundDiv(BigInt.from(5), BigInt.two, RoundingMode.ceil),
        BigInt.from(3),
      );
    });

    test('nearest-rupee rounding produces signed adjustment', () {
      final res = MoneyPaise.parse('100.50').roundToNearestRupee();
      expect(res.rounded.paise, 10100);
      expect(res.adjustment.paise, 50);

      final resDown = MoneyPaise.parse('100.49').roundToNearestRupee();
      expect(resDown.rounded.paise, 10000);
      expect(resDown.adjustment.paise, -49);
    });

    test(
      'MoneyPaise parses Indian-formatted string without floating-point',
      () {
        final m = MoneyPaise.parse('₹1,50,000.25');
        expect(m.paise, 15000025);
        expect(m.formatInr(), '₹1,50,000.25');
      },
    );

    test(
      'rejects excess decimal precision rather than silently truncating',
      () {
        expect(() => MoneyPaise.parse('10.123'), throwsFormatException);
        expect(() => WeightMg.parseGrams('1.1234'), throwsFormatException);
        expect(() => TouchX100.parse('925.125'), throwsFormatException);
      },
    );

    test('large BigInt multiplication does not overflow', () {
      final weight = WeightMg.parseKilograms('100000'); // 100 metric tons
      final rate = RatePerKgPaise.parse('200000').toPerGram();
      final total = rate.valueForWeight(weight);
      expect(total.paise, 2000000000000); // ₹20,00,00,00,000.00
    });
  });
}
