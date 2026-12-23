/// Pure validation and normalization helpers shared across Phase 2 features.
abstract final class Validators {
  /// Normalizes a phone number for duplicate detection by stripping spaces,
  /// dashes, parentheses, and separators while keeping digits.
  /// Supports both Indian and international numbers (does not restrict to 10 digits).
  static String normalizePhone(String raw) {
    return raw.replaceAll(RegExp(r'[^0-9]'), '');
  }

  /// Validates that a phone number contains a sensible number of digits (7..15).
  static String? validatePhone(String? raw, {bool required = true}) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) {
      return required ? 'Mobile number is required.' : null;
    }
    if (!RegExp(r'^[0-9+\-\s()]+$').hasMatch(trimmed)) {
      return 'Use digits, +, spaces, hyphens, or parentheses only.';
    }
    final digits = normalizePhone(trimmed);
    if (digits.length < 7 || digits.length > 15) {
      return 'Enter between 7 and 15 digits.';
    }
    return null;
  }

  /// Normalizes GSTIN for duplicate checking (trimmed uppercase).
  static String? normalizeGstin(String? raw) {
    final trimmed = raw?.trim().toUpperCase() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Validates optional Indian 15-character GSTIN format where provided.
  static String? validateGstin(String? raw) {
    final normalized = normalizeGstin(raw);
    if (normalized == null) return null;
    final gstinPattern = RegExp(
      r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$',
    );
    if (!gstinPattern.hasMatch(normalized)) {
      return 'Enter a valid 15-character GSTIN (e.g. 27ABCDE1234F1Z5).';
    }
    return null;
  }

  /// Validates optional email format.
  static String? validateEmail(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(trimmed)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  /// Validates optional PIN/postal code (4..10 alphanumeric/space/hyphen).
  static String? validatePinCode(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (!RegExp(r'^[A-Za-z0-9\s-]{4,10}$').hasMatch(trimmed)) {
      return 'Enter a valid PIN / postal code.';
    }
    return null;
  }

  /// Normalizes SKU for per-business uniqueness checks while preserving display value.
  static String normalizeSku(String raw) {
    return raw.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Normalizes category names for case-insensitive uniqueness per business.
  static String normalizeNameKey(String raw) {
    return raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  static String? nullIfBlank(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}
