/// Business membership role for multi-business access control.
enum BusinessRole {
  owner('owner', 'Owner'),
  manager('manager', 'Manager'),
  employee('employee', 'Employee');

  const BusinessRole(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get canManageSettings => this == owner || this == manager;
  bool get canOverrideStock => this == owner || this == manager;
  bool get canManageMembers => this == owner;

  static BusinessRole fromDb(String? raw) {
    return BusinessRole.values.firstWhere(
      (r) => r.dbValue == raw,
      orElse: () => BusinessRole.employee,
    );
  }
}
