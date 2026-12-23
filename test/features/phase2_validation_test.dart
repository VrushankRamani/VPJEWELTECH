import 'package:flutter_test/flutter_test.dart';
import 'package:silvershop_management/core/utils/validators.dart';

void main() {
  group('AppValidators (Phase 2)', () {
    test('validates required text', () {
      expect(AppValidators.requiredText('', fieldName: 'Name'), isNotNull);
      expect(AppValidators.requiredText('   ', fieldName: 'Name'), isNotNull);
      expect(AppValidators.requiredText('Jodhpur', fieldName: 'Name'), isNull);
    });

    test('validates GSTIN format', () {
      expect(AppValidators.optionalGstin(''), isNull);
      expect(AppValidators.optionalGstin('08ABCDE1234F1Z5'), isNull);
      expect(AppValidators.optionalGstin('INVALID'), isNotNull);
    });

    test('validates phone numbers', () {
      expect(AppValidators.optionalPhone(''), isNull);
      expect(AppValidators.optionalPhone('+91 98765 43210'), isNull);
      expect(AppValidators.optionalPhone('123'), isNotNull);
    });

    test('validates silver touch range (0.01..1000)', () {
      expect(AppValidators.optionalTouchPerThousand(''), isNull);
      expect(AppValidators.optionalTouchPerThousand('925'), isNull);
      expect(AppValidators.optionalTouchPerThousand('999.50'), isNull);
      expect(AppValidators.optionalTouchPerThousand('0'), isNotNull);
      expect(AppValidators.optionalTouchPerThousand('-1'), isNotNull);
      expect(AppValidators.optionalTouchPerThousand('1001'), isNotNull);
    });

    test(
      'validates credit limit / piece weight non-negative and opening balance signed',
      () {
        expect(AppValidators.optionalNonNegativeAmount('0'), isNull);
        expect(AppValidators.optionalNonNegativeAmount('5000.50'), isNull);
        expect(AppValidators.optionalNonNegativeAmount('-10'), isNotNull);

        expect(AppValidators.optionalSignedAmount('-1200.50'), isNull);
        expect(AppValidators.optionalSignedAmount('5000'), isNull);
        expect(AppValidators.optionalSignedAmount('abc'), isNotNull);
      },
    );
  });
}
