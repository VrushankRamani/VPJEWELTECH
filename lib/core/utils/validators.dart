import 'package:decimal/decimal.dart';

/// Reusable input validators for forms and business data.
///
/// Uses [Decimal.tryParse] for numeric validation (no floating-point math).
class AppValidators {
  AppValidators._();

  static final RegExp _gstinPattern = RegExp(
    r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$',
  );

  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static final RegExp _pinCodePattern = RegExp(r'^[1-9][0-9]{5}$');

  static final RegExp _phonePattern = RegExp(r'^[0-9+\-\s()]{7,18}$');

  static String? requiredText(
    String? value, {
    String fieldName = 'This field',
  }) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required.';
    }
    return null;
  }

  static String? optionalGstin(String? value) {
    final trimmed = value?.trim().toUpperCase() ?? '';
    if (trimmed.isEmpty) return null;
    if (!_gstinPattern.hasMatch(trimmed)) {
      return 'Enter a valid 15-character GSTIN.';
    }
    return null;
  }

  static String? optionalEmail(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (!_emailPattern.hasMatch(trimmed)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  static String? optionalPhone(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final digitsOnly = trimmed.replaceAll(RegExp(r'\D'), '');
    if (!_phonePattern.hasMatch(trimmed) ||
        digitsOnly.length < 7 ||
        digitsOnly.length > 15) {
      return 'Enter a valid phone number (7–15 digits).';
    }
    return null;
  }

  static String? optionalPinCode(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (!_pinCodePattern.hasMatch(trimmed)) {
      return 'Enter a valid 6-digit PIN code.';
    }
    return null;
  }

  static String? nonNegativePercent(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Decimal.tryParse(trimmed);
    if (parsed == null ||
        parsed < Decimal.zero ||
        parsed > Decimal.fromInt(100)) {
      return 'Enter a percentage between 0 and 100.';
    }
    return null;
  }

  /// Validates silver touch/purity out of 1000 (`> 0` and `<= 1000`).
  static String? optionalTouchPerThousand(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Decimal.tryParse(trimmed);
    if (parsed == null ||
        parsed <= Decimal.zero ||
        parsed > Decimal.fromInt(1000)) {
      return 'Enter a touch value between 0.01 and 1000.';
    }
    return null;
  }

  static String? optionalNonNegativeAmount(
    String? value, {
    String fieldName = 'Value',
  }) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Decimal.tryParse(trimmed);
    if (parsed == null || parsed < Decimal.zero) {
      return '$fieldName must be 0 or greater.';
    }
    return null;
  }

  static String? optionalSignedAmount(
    String? value, {
    String fieldName = 'Amount',
  }) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Decimal.tryParse(trimmed);
    if (parsed == null) {
      return 'Enter a valid number for $fieldName.';
    }
    return null;
  }

  static String? positiveInt(String? value, {String fieldName = 'Value'}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return '$fieldName is required.';
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed <= 0) {
      return '$fieldName must be a positive whole number.';
    }
    return null;
  }

  static String? nonNegativeInt(String? value, {String fieldName = 'Value'}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return '$fieldName is required.';
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < 0) {
      return '$fieldName must be 0 or greater.';
    }
    return null;
  }

  static String? deviceSeriesCode(String? value) {
    final trimmed = value?.trim().toUpperCase() ?? '';
    if (trimmed.isEmpty) return 'Device code is required.';
    if (!RegExp(r'^[A-Z0-9]{1,6}$').hasMatch(trimmed)) {
      return 'Use 1–6 uppercase letters or digits (e.g., D1, WIN1).';
    }
    return null;
  }
}
