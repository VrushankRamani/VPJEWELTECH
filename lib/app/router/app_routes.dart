import 'package:flutter/material.dart';

/// Logical navigation groups for the sidebar & mobile drawer.
enum AppNavGroup {
  overview('Overview'),
  salesBilling('Sales & Billing'),
  karkhanaStock('Karkhana & Stock'),
  accountsFine('Accounts & Fine Silver'),
  system('System');

  const AppNavGroup(this.label);
  final String label;
}

/// The main navigation destinations defined in IMPLEMENTATION_PLAN.md §6.
///
/// Suppliers UI is intentionally deferred from main navigation per Phase 0
/// Owner Review (`OQ-TECH-04`).
enum AppModule {
  dashboard(
    path: '/dashboard',
    label: 'Dashboard',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard,
    phase: 'Phase 1 Foundation',
    group: AppNavGroup.overview,
    isPlannedOnly: false,
  ),
  customers(
    path: '/customers',
    label: 'Customers',
    icon: Icons.groups_outlined,
    selectedIcon: Icons.groups,
    phase: 'Phase 2',
    group: AppNavGroup.salesBilling,
    isPlannedOnly: false,
  ),
  products(
    path: '/products',
    label: 'Products',
    icon: Icons.category_outlined,
    selectedIcon: Icons.category,
    phase: 'Phase 2',
    group: AppNavGroup.salesBilling,
    isPlannedOnly: false,
  ),
  orders(
    path: '/orders',
    label: 'Orders',
    icon: Icons.assignment_outlined,
    selectedIcon: Icons.assignment,
    phase: 'Phase 3',
    group: AppNavGroup.salesBilling,
    isPlannedOnly: false,
  ),
  billing(
    path: '/billing',
    label: 'Billing',
    icon: Icons.receipt_long_outlined,
    selectedIcon: Icons.receipt_long,
    phase: 'Phase 5',
    group: AppNavGroup.salesBilling,
    isPlannedOnly: false,
  ),
  returns(
    path: '/returns',
    label: 'Returns',
    icon: Icons.assignment_return_outlined,
    selectedIcon: Icons.assignment_return,
    phase: 'Phase 6',
    group: AppNavGroup.salesBilling,
    isPlannedOnly: false,
  ),
  manufacturing(
    path: '/manufacturing',
    label: 'Manufacturing',
    icon: Icons.precision_manufacturing_outlined,
    selectedIcon: Icons.precision_manufacturing,
    phase: 'Phase 4',
    group: AppNavGroup.karkhanaStock,
    isPlannedOnly: false,
  ),
  inventory(
    path: '/inventory',
    label: 'Inventory',
    icon: Icons.inventory_2_outlined,
    selectedIcon: Icons.inventory_2,
    phase: 'Phase 4',
    group: AppNavGroup.karkhanaStock,
    isPlannedOnly: false,
  ),
  packing(
    path: '/packing',
    label: 'Packing',
    icon: Icons.inventory_outlined,
    selectedIcon: Icons.inventory,
    phase: 'Phase 4',
    group: AppNavGroup.karkhanaStock,
    isPlannedOnly: false,
  ),
  silverRates(
    path: '/silver-rates',
    label: 'Silver Rates',
    icon: Icons.trending_up_outlined,
    selectedIcon: Icons.trending_up,
    phase: 'Phase 3',
    group: AppNavGroup.accountsFine,
    isPlannedOnly: false,
  ),
  fineSilver(
    path: '/fine-silver',
    label: 'Fine Silver',
    icon: Icons.diamond_outlined,
    selectedIcon: Icons.diamond,
    phase: 'Phase 6',
    group: AppNavGroup.accountsFine,
    isPlannedOnly: false,
  ),
  customerDues(
    path: '/customer-dues',
    label: 'Customer Dues',
    icon: Icons.account_balance_wallet_outlined,
    selectedIcon: Icons.account_balance_wallet,
    phase: 'Phase 5',
    group: AppNavGroup.accountsFine,
    isPlannedOnly: false,
  ),
  payments(
    path: '/payments',
    label: 'Payments',
    icon: Icons.payments_outlined,
    selectedIcon: Icons.payments,
    phase: 'Phase 5',
    group: AppNavGroup.accountsFine,
    isPlannedOnly: false,
  ),
  reports(
    path: '/reports',
    label: 'Reports',
    icon: Icons.bar_chart_outlined,
    selectedIcon: Icons.bar_chart,
    phase: 'Phase 6',
    group: AppNavGroup.system,
    isPlannedOnly: false,
  ),
  settings(
    path: '/settings',
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    phase: 'Phase 2',
    group: AppNavGroup.system,
    isPlannedOnly: false,
  );

  const AppModule({
    required this.path,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.phase,
    required this.group,
    required this.isPlannedOnly,
  });

  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String phase;
  final AppNavGroup group;
  final bool isPlannedOnly;

  static List<AppModule> modulesInGroup(AppNavGroup group) =>
      AppModule.values.where((m) => m.group == group).toList();

  /// Primary items shown on Android bottom navigation (remaining modules live in Drawer).
  static const List<AppModule> mobilePrimaryTabs = [
    AppModule.dashboard,
    AppModule.customers,
    AppModule.orders,
    AppModule.billing,
    AppModule.settings,
  ];
}
