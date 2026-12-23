/// Configurable rounding policy applied at documented calculation boundaries.
enum RoundingPolicy {
  halfUp('half_up', 'Half up (standard)'),
  halfEven('half_even', 'Half even (banker\'s)'),
  floor('floor', 'Round down'),
  ceil('ceil', 'Round up');

  const RoundingPolicy(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static RoundingPolicy fromDb(String? raw) {
    return RoundingPolicy.values.firstWhere(
      (p) => p.dbValue == raw,
      orElse: () => RoundingPolicy.halfUp,
    );
  }
}

/// Default weight display unit for a business.
enum WeightUnit {
  gram('g', 'Grams (g)'),
  kilogram('kg', 'Kilograms (kg)');

  const WeightUnit(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static WeightUnit fromDb(String? raw) {
    return WeightUnit.values.firstWhere(
      (u) => u.dbValue == raw,
      orElse: () => WeightUnit.gram,
    );
  }
}

/// Configurable GST tax mode.
enum GstMode {
  intraState('intra_state', 'Intra-state (CGST + SGST)'),
  interState('inter_state', 'Inter-state (IGST)'),
  configurable('configurable', 'Choose per invoice');

  const GstMode(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static GstMode fromDb(String? raw) {
    return GstMode.values.firstWhere(
      (m) => m.dbValue == raw,
      orElse: () => GstMode.configurable,
    );
  }
}
