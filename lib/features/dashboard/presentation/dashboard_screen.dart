import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../silver_rates/application/silver_rate_providers.dart';
import '../../silver_rates/domain/silver_rate_models.dart';
import '../../silver_rates/presentation/quick_rate_dialog.dart';
import '../application/dashboard_providers.dart';
import '../domain/dashboard_models.dart';

/// Simplified, high-clarity Business Dashboard derived strictly from SQLite:
/// - Quick Actions: New Order, New Bill, Record Payment, Update Rate
/// - 4 Primary KPI Cards: Today's Sales, Outstanding Dues,
///   Stock / Customer Metal (kept strictly separate), Orders in Queue
/// - Needs Attention list: stale rate, overdue customers, unexplained
///   manufacturing differences, pending returns, and sync conflicts
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  DashboardDatePreset _preset = DashboardDatePreset.last30Days;

  @override
  Widget build(BuildContext context) {
    final activeAsync = ref.watch(activeBusinessProvider);
    final summaryAsync = ref.watch(dashboardSummaryProvider(_preset));
    final rateSummary = ref.watch(silverRateDashboardProvider).value;

    return activeAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => ErrorStateView(
        message: 'Could not load active business: $err',
        onRetry: () => ref.invalidate(activeBusinessProvider),
      ),
      data: (active) {
        if (active == null) {
          return const Center(child: Text('No active business selected.'));
        }

        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(dashboardSummaryProvider(_preset));
            ref.invalidate(silverRateDashboardProvider);
            ref.invalidate(businessAuditLogsProvider);
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Quick Actions + Date Filter Row
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () => context.push('/orders/new'),
                      icon: const Icon(Icons.add_shopping_cart, size: 17),
                      label: const Text('New Order'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => context.push('/billing/new'),
                      icon: const Icon(Icons.receipt_long_outlined, size: 17),
                      label: const Text('New Bill'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => context.go('/payments'),
                      icon: const Icon(Icons.payments_outlined, size: 17),
                      label: const Text('Record Payment'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => showQuickUpdateRateDialog(context, ref),
                      icon: const Icon(Icons.trending_up_rounded, size: 17),
                      label: const Text('Update Rate'),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<DashboardDatePreset>(
                      segments: [
                        for (final p in DashboardDatePreset.values)
                          ButtonSegment(value: p, label: Text(p.label)),
                      ],
                      selected: {_preset},
                      onSelectionChanged: (s) =>
                          setState(() => _preset = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                summaryAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (e, _) => ErrorStateView(
                    message: 'Could not compute dashboard KPIs: $e',
                    onRetry: () =>
                        ref.invalidate(dashboardSummaryProvider(_preset)),
                  ),
                  data: (s) {
                    final attentionItems = _buildAttentionItems(
                      context,
                      s,
                      rateSummary,
                    );

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 4 Primary KPI Cards
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final w = constraints.maxWidth;
                            final cols = w >= 1060
                                ? 4
                                : w >= 660
                                ? 2
                                : 1;
                            final cardWidth = (w - (cols - 1) * 12) / cols;

                            return Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                _KpiCard(
                                  width: cardWidth,
                                  title: "Today's Sales",
                                  value: s.todaySales.formatInr(),
                                  subtitle:
                                      '${_preset.label}: ${s.periodSales.formatInr()} (${s.periodInvoiceCount} inv)\n'
                                      'Collected: ${s.paymentsReceived.formatInr()}',
                                  icon: Icons.receipt_long_outlined,
                                  onTap: () => context.go('/billing'),
                                ),
                                _KpiCard(
                                  width: cardWidth,
                                  title: 'Outstanding Dues',
                                  value: s.totalOutstanding.formatInr(),
                                  subtitle: s.overdueCustomersCount == 0
                                      ? 'No overdue customers\nINR cash ledger only'
                                      : '${s.overdueCustomersCount} overdue customer(s)\nINR cash ledger only',
                                  icon: Icons.account_balance_wallet_outlined,
                                  accent: s.overdueCustomersCount > 0
                                      ? AppTheme.warningColor
                                      : AppTheme.champagneGold,
                                  onTap: () => context.go('/customer-dues'),
                                ),
                                _KpiCard(
                                  width: cardWidth,
                                  title: 'Stock / Customer Metal',
                                  value: s.finishedStockGross.formatGrams(
                                    trimTrailingZeros: true,
                                  ),
                                  subtitle:
                                      'Own Raw: ${s.rawSilverGross.formatGrams(trimTrailingZeros: true)} • ${s.finishedStockQty} pcs\n'
                                      'Customer-Owned Fine: ${s.customerOwnedFine.formatGrams(trimTrailingZeros: true)} (separate)',
                                  icon: Icons.inventory_2_outlined,
                                  onTap: () => context.go('/inventory'),
                                ),
                                _KpiCard(
                                  width: cardWidth,
                                  title: 'Orders in Queue',
                                  value: '${s.totalOrdersCount} Orders',
                                  subtitle:
                                      '${s.ordersAwaitingManufacturing} awaiting karkhana\n'
                                      '${s.ordersAwaitingPacking} awaiting packing',
                                  icon: Icons.precision_manufacturing_outlined,
                                  onTap: () => context.go('/orders'),
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 18),

                        // Needs Attention Section
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      attentionItems.isEmpty
                                          ? Icons.check_circle_outline
                                          : Icons.notifications_active_outlined,
                                      size: 18,
                                      color: attentionItems.isEmpty
                                          ? AppTheme.successColor
                                          : AppTheme.warningColor,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Needs Attention',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.navy,
                                          ),
                                    ),
                                  ],
                                ),
                                const Divider(height: 14),
                                if (attentionItems.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 6),
                                    child: Text(
                                      'All caught up — silver rate is fresh, no overdue dues, no unexplained manufacturing gaps, no pending returns or sync conflicts.',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  )
                                else
                                  for (final item in attentionItems)
                                    ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(
                                        item.icon,
                                        size: 19,
                                        color: item.color,
                                      ),
                                      title: Text(
                                        item.title,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      subtitle: Text(
                                        item.subtitle,
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      trailing: TextButton(
                                        onPressed: item.onAction,
                                        child: Text(item.actionLabel),
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Recent Activity Row
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final isWide = constraints.maxWidth >= 900;
                            final cards = [
                              _RecentCard(
                                title: 'Recent Invoices',
                                emptyText: 'No invoices created yet.',
                                items: s.recentInvoices,
                                onViewAll: () => context.go('/billing'),
                              ),
                              _RecentCard(
                                title: 'Recent Orders',
                                emptyText: 'No orders created yet.',
                                items: s.recentOrders,
                                onViewAll: () => context.go('/orders'),
                              ),
                              _RecentCard(
                                title: 'Recent Payments',
                                emptyText: 'No payments recorded yet.',
                                items: s.recentPayments,
                                onViewAll: () => context.go('/payments'),
                              ),
                            ];
                            if (isWide) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (var i = 0; i < cards.length; i++) ...[
                                    Expanded(child: cards[i]),
                                    if (i < cards.length - 1)
                                      const SizedBox(width: 12),
                                  ],
                                ],
                              );
                            }
                            return Column(
                              children: [
                                for (final c in cards) ...[
                                  c,
                                  const SizedBox(height: 12),
                                ],
                              ],
                            );
                          },
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<_AttentionItem> _buildAttentionItems(
    BuildContext context,
    DashboardSummary s,
    SilverRateDashboardSummary? rateSummary,
  ) {
    final items = <_AttentionItem>[];

    if (rateSummary == null ||
        rateSummary.freshness == RateFreshnessStatus.unavailable) {
      items.add(
        _AttentionItem(
          icon: Icons.warning_amber_rounded,
          color: AppTheme.warningColor,
          title: 'Silver market rate not set yet',
          subtitle:
              'Enter today\'s market rate (₹/kg or ₹/g) before quoting orders.',
          actionLabel: 'Update Rate',
          onAction: () => showQuickUpdateRateDialog(context, ref),
        ),
      );
    } else if (rateSummary.freshness == RateFreshnessStatus.stale) {
      items.add(
        _AttentionItem(
          icon: Icons.schedule_outlined,
          color: AppTheme.warningColor,
          title:
              'Silver rate is stale (${rateSummary.currentRate?.basePerKg.formatInrPerKg()})',
          subtitle:
              'Update to a fresh market rate before confirming new orders.',
          actionLabel: 'Update Rate',
          onAction: () => showQuickUpdateRateDialog(context, ref),
        ),
      );
    }

    if (s.overdueCustomersCount > 0) {
      items.add(
        _AttentionItem(
          icon: Icons.account_balance_wallet_outlined,
          color: AppTheme.dangerColor,
          title: '${s.overdueCustomersCount} customer(s) have overdue invoices',
          subtitle: 'Review ageing and follow up on pending rupee dues.',
          actionLabel: 'Open Dues',
          onAction: () => context.go('/customer-dues'),
        ),
      );
    }

    if (s.unexplainedMfgBatchCount > 0) {
      items.add(
        _AttentionItem(
          icon: Icons.precision_manufacturing_outlined,
          color: AppTheme.warningColor,
          title:
              '${s.unexplainedMfgBatchCount} manufacturing batch(es) have unexplained loss gap',
          subtitle:
              'Raw fine in vs finished + scrap out needs review before completion.',
          actionLabel: 'Inspect',
          onAction: () => context.go('/manufacturing'),
        ),
      );
    }

    if (s.returnsAwaitingInspection > 0) {
      items.add(
        _AttentionItem(
          icon: Icons.assignment_return_outlined,
          color: AppTheme.navy,
          title: '${s.returnsAwaitingInspection} return(s) awaiting inspection',
          subtitle:
              'Stock only updates after confirming Restock or Scrap outcome.',
          actionLabel: 'Review',
          onAction: () => context.go('/returns'),
        ),
      );
    }

    if (s.openConflictCount > 0) {
      items.add(
        _AttentionItem(
          icon: Icons.sync_problem_outlined,
          color: AppTheme.dangerColor,
          title: '${s.openConflictCount} sync conflict(s) require review',
          subtitle: 'Open Settings → Cloud Sync to resolve safely.',
          actionLabel: 'Resolve',
          onAction: () => context.go('/settings'),
        ),
      );
    }

    return items;
  }
}

class _AttentionItem {
  const _AttentionItem({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.width,
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    this.accent = AppTheme.champagneGold,
    this.onTap,
  });

  final double width;
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, color: AppTheme.navy, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.navy,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({
    required this.title,
    required this.emptyText,
    required this.items,
    required this.onViewAll,
  });

  final String title;
  final String emptyText;
  final List<DashboardRecentItem> items;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.navy,
                    ),
                  ),
                ),
                TextButton(onPressed: onViewAll, child: const Text('View all')),
              ],
            ),
            const Divider(height: 8),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  emptyText,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              )
            else
              for (final item in items)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  onTap: () => context.push(item.route),
                  title: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    item.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        item.amountText,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        item.statusLabel,
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
