import 'package:flutter/material.dart';

/// Logical sidebar / drawer grouping for clean navigation across all 15 routes.
enum NavSection {
  overview('Overview'),
  sales('Sales & Orders'),
  workshop('Workshop & Stock'),
  metals('Metal & Rates'),
  accounts('Accounts & Reports'),
  system('System');

  const NavSection(this.label);
  final String label;
}

/// Metadata for each primary navigation destination.
class NavDestinationItem {
  const NavDestinationItem({
    required this.id,
    required this.label,
    required this.path,
    required this.icon,
    required this.selectedIcon,
    required this.plannedPhase,
    required this.scopeSummary,
    required this.section,
    this.mobileBarLabel,
    this.isImplemented = false,
    this.showInMobileBar = false,
  });

  final String id;
  final String label;
  final String path;
  final IconData icon;
  final IconData selectedIcon;
  final int plannedPhase;
  final String scopeSummary;
  final NavSection section;

  /// Optional shorter label for the 5-tab mobile bottom bar (`360px` width).
  final String? mobileBarLabel;
  final bool isImplemented;
  final bool showInMobileBar;

  String get effectiveMobileLabel => mobileBarLabel ?? label;
}

/// Ordered canonically by [NavSection] so desktop sidebar, tablet rail, and
/// mobile drawer share the exact same grouping.
const List<NavDestinationItem> appNavDestinations = [
  // Overview
  NavDestinationItem(
    id: 'dashboard',
    label: 'Dashboard',
    path: '/dashboard',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard,
    plannedPhase: 1,
    section: NavSection.overview,
    scopeSummary:
        'Overview of sales, dues, silver rate, stock, and recent activity.',
    isImplemented: true,
    showInMobileBar: true,
  ),

  // Sales & Orders
  NavDestinationItem(
    id: 'customers',
    label: 'Customers',
    path: '/customers',
    icon: Icons.people_outline,
    selectedIcon: Icons.people,
    plannedPhase: 2,
    section: NavSection.sales,
    scopeSummary:
        'Wholesale customer directory, GSTIN validation, credit limits, and history.',
    isImplemented: true,
    showInMobileBar: true,
  ),
  NavDestinationItem(
    id: 'products',
    label: 'Products',
    path: '/products',
    icon: Icons.category_outlined,
    selectedIcon: Icons.category,
    plannedPhase: 2,
    section: NavSection.sales,
    scopeSummary:
        'Silver product catalog and categories with SKU, touch, and making charges.',
    isImplemented: true,
  ),
  NavDestinationItem(
    id: 'orders',
    label: 'Orders',
    path: '/orders',
    icon: Icons.assignment_outlined,
    selectedIcon: Icons.assignment,
    plannedPhase: 3,
    section: NavSection.sales,
    scopeSummary:
        'Wholesale customer orders with status transitions and partial completion.',
    isImplemented: true,
    showInMobileBar: true,
  ),
  NavDestinationItem(
    id: 'billing',
    label: 'Billing',
    path: '/billing',
    icon: Icons.receipt_long_outlined,
    selectedIcon: Icons.receipt_long,
    plannedPhase: 5,
    section: NavSection.sales,
    scopeSummary:
        'GST/non-GST invoices with immutable snapshots, PDF export, print, and share.',
    isImplemented: true,
    showInMobileBar: true,
  ),
  NavDestinationItem(
    id: 'returns',
    label: 'Returns',
    path: '/returns',
    icon: Icons.assignment_return_outlined,
    selectedIcon: Icons.assignment_return,
    plannedPhase: 6,
    section: NavSection.sales,
    scopeSummary:
        'Invoice-linked returns with inspection, restock, replacement, and credit notes.',
    isImplemented: true,
  ),

  // Workshop & Stock
  NavDestinationItem(
    id: 'manufacturing',
    label: 'Manufacturing',
    path: '/manufacturing',
    icon: Icons.precision_manufacturing_outlined,
    selectedIcon: Icons.precision_manufacturing,
    plannedPhase: 3,
    section: NavSection.workshop,
    scopeSummary:
        'Karkhana batches, input vs output, scrap recovery, loss, and reconciliation.',
    isImplemented: true,
  ),
  NavDestinationItem(
    id: 'inventory',
    label: 'Inventory',
    path: '/inventory',
    icon: Icons.inventory_2_outlined,
    selectedIcon: Icons.inventory_2,
    plannedPhase: 3,
    section: NavSection.workshop,
    scopeSummary:
        'Append-only stock movements across raw silver, WIP, finished goods, and scrap.',
    isImplemented: true,
  ),
  NavDestinationItem(
    id: 'packing',
    label: 'Packing',
    path: '/packing',
    icon: Icons.mark_chat_read_outlined,
    selectedIcon: Icons.mark_chat_read,
    plannedPhase: 3,
    section: NavSection.workshop,
    scopeSummary:
        'Order readiness and packing completion records (packet count, weight, notes).',
    isImplemented: true,
  ),

  // Metal & Rates
  NavDestinationItem(
    id: 'silver_rates',
    label: 'Silver Rates',
    path: '/silver-rates',
    icon: Icons.trending_up_outlined,
    selectedIcon: Icons.trending_up,
    plannedPhase: 4,
    section: NavSection.metals,
    scopeSummary:
        'Live spot API fetch, manual entry, stale warnings, markup rules, and rate locks.',
    isImplemented: true,
  ),
  NavDestinationItem(
    id: 'fine_silver',
    label: 'Fine Silver',
    path: '/fine-silver',
    icon: Icons.savings_outlined,
    selectedIcon: Icons.savings,
    plannedPhase: 4,
    section: NavSection.metals,
    scopeSummary:
        'Separate customer-owned metal liability lots, deductions, and receipt PDFs.',
    isImplemented: true,
  ),

  // Accounts & Reports
  NavDestinationItem(
    id: 'customer_dues',
    label: 'Customer Dues',
    mobileBarLabel: 'Dues',
    path: '/dues',
    icon: Icons.account_balance_wallet_outlined,
    selectedIcon: Icons.account_balance_wallet,
    plannedPhase: 6,
    section: NavSection.accounts,
    scopeSummary:
        'Outstanding balances, overdue filters, ageing, and statement PDF export.',
    isImplemented: true,
    showInMobileBar: true,
  ),
  NavDestinationItem(
    id: 'payments',
    label: 'Payments',
    path: '/payments',
    icon: Icons.payments_outlined,
    selectedIcon: Icons.payments,
    plannedPhase: 6,
    section: NavSection.accounts,
    scopeSummary:
        'Full, partial, and advance payments allocated across invoices by method.',
    isImplemented: true,
  ),
  NavDestinationItem(
    id: 'reports',
    label: 'Reports',
    path: '/reports',
    icon: Icons.bar_chart_outlined,
    selectedIcon: Icons.bar_chart,
    plannedPhase: 8,
    section: NavSection.accounts,
    scopeSummary:
        '9 wholesale reports with branded PDF preview/share and RFC 4180 CSV export.',
    isImplemented: true,
  ),

  // System (pinned at bottom of drawer/sidebar)
  NavDestinationItem(
    id: 'settings',
    label: 'Settings',
    path: '/settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    plannedPhase: 1,
    section: NavSection.system,
    scopeSummary:
        'Business profile, tax/rounding defaults, device series, backups, and cloud sync.',
    isImplemented: true,
  ),
];

/// Returns destinations belonging to [section] preserving canonical order.
List<NavDestinationItem> navItemsInSection(NavSection section) =>
    appNavDestinations.where((item) => item.section == section).toList();
