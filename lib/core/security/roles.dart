/// Roles defined for multi-business access control.
enum BusinessRole {
  platformAdmin('platform_admin', 'Platform Admin'),
  owner('owner', 'Owner'),
  manager('manager', 'Manager'),
  employee('employee', 'Staff'),
  viewer('viewer', 'Viewer (Read-Only)');

  const BusinessRole(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static BusinessRole fromDbValue(String value) {
    return BusinessRole.values.firstWhere(
      (r) => r.dbValue == value,
      orElse: () => BusinessRole.viewer,
    );
  }

  /// Confirmed Phase 0 rule (`OQ-TECH-07`): negative-stock override is owner-only.
  bool get canOverrideNegativeStock => this == BusinessRole.owner;

  bool get canManageBusinessSettings => this == BusinessRole.owner;

  bool get canManageMembers => this == BusinessRole.owner;

  bool get canCancelIssuedInvoice => this == BusinessRole.owner;

  bool get canRestoreBackup => this == BusinessRole.owner;

  bool get canWriteBusinessData => this != BusinessRole.viewer;
}
