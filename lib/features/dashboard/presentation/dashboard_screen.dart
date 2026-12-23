import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/demo_data_seeder.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/finance.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/models/order.dart';
import '../../../shared/models/returns.dart';
import '../../../shared/models/stock_movement.dart';
import '../../billing/application/billing_providers.dart';
import '../../business_setup/application/business_providers.dart';
import '../../customers/application/customer_providers.dart';
import '../../fine_silver/application/fine_silver_providers.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../ledger/application/ledger_providers.dart';
import '../../orders/application/order_providers.dart';
import '../../payments/application/payment_providers.dart';
import '../../returns/application/returns_providers.dart';
import '../../silver_rates/application/silver_rate_providers.dart';

enum _ActivityTab { bills, orders, payments }

/// Priority-first wholesale Dashboard redesigned for both Android phones
/// (down to 360px wide) and wide desktop displays (1280px+).
///
/// Every figure is derived live from local SQLite records — zero fabricated
/// metrics, zero dead links, and quiet offline-first status messaging.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  _ActivityTab _activityTab = _ActivityTab.bills;
  bool _loadingDemo = false;

  static const _tabular = [FontFeature.tabularFigures()];

  String _fmtDate(DateTime d) {
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}-$m-$day';
  }

  String _shortDate(DateTime d) => '${d.day}/${d.month}';

  Future<void> _pickCustomRange() async {
    final existing = ref.read(dashboardCustomRangeProvider);
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      initialDateRange:
          existing ??
          DateTimeRange(start: now.subtract(const Duration(days: 6)), end: now),
    );
    if (picked != null) {
      ref.read(dashboardCustomRangeProvider.notifier).setRange(picked);
    }
  }

  Future<void> _loadDemoData() async {
    setState(() => _loadingDemo = true);
    try {
      final msg = await DemoDataSeeder.seedSampleWorkflow(ref);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Demo load failed: $e')));
    } finally {
      if (mounted) setState(() => _loadingDemo = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final business = ref.watch(activeBusinessProvider);
    final settings = ref.watch(activeBusinessSettingsProvider).value;
    final syncHealth = ref.watch(syncHealthProvider).value;
    final customers = ref.watch(customersListProvider).value ?? const [];
    final orders = ref.watch(ordersListProvider).value ?? const [];
    final invoices = ref.watch(invoicesListProvider).value ?? const [];
    final payments = ref.watch(paymentsListProvider).value ?? const [];
    final returnsList = ref.watch(returnsListProvider).value ?? const [];
    final dues = ref.watch(customerDuesListProvider).value ?? const [];
    final stockSummary = ref.watch(stockSummaryProvider).value ?? const {};
    final latestRate = ref.watch(latestSilverRateProvider).value;
    final fineSummary = ref.watch(fineSilverSummaryProvider).value;

    final periodDays = ref.watch(salesPeriodDaysProvider);
    final customRange = ref.watch(dashboardCustomRangeProvider);
    final salesSummary = ref.watch(dashboardSalesSummaryProvider).value;

    // Filter posted payments to match selected Dashboard date range.
    final nowUtc = DateTime.now().toUtc();
    final rangeStart = customRange != null
        ? _fmtDate(customRange.start)
        : _fmtDate(nowUtc.subtract(Duration(days: periodDays - 1)));
    final rangeEnd = customRange != null
        ? _fmtDate(customRange.end)
        : _fmtDate(nowUtc);

    final periodPayments = payments.where((p) {
      if (p.status != PaymentStatus.posted) return false;
      return p.paymentDate.compareTo(rangeStart) >= 0 &&
          p.paymentDate.compareTo(rangeEnd) <= 0;
    }).toList();
    final periodPaymentsPaise = periodPayments.fold<int>(
      0,
      (sum, p) => sum + p.amountPaise,
    );

    final totalOutstandingPaise = dues.fold<int>(
      0,
      (sum, d) => sum + d.outstandingPaise,
    );
    final overdueCount = dues
        .where((d) => d.status == DueStatus.overdue)
        .length;
    final awaitingMfgOrPacking = orders
        .where(
          (o) =>
              o.status == OrderStatus.confirmed ||
              o.status == OrderStatus.inManufacturing ||
              o.status == OrderStatus.partiallyReady ||
              o.status == OrderStatus.readyForPacking,
        )
        .length;
    final pendingReturnsCount = returnsList
        .where((r) => r.inspectionStatus != ReturnInspectionStatus.resolved)
        .length;

    final finishedBal = stockSummary[StockBucket.finishedGoods];
    final rawBal = stockSummary[StockBucket.rawSilver];
    final showRawSilver = settings?.enableRawMaterialTracking ?? true;

    final rateThreshold = settings?.staleRateThresholdMinutes ?? 1440;
    final rateIsStale =
        latestRate == null ||
        latestRate.isStale(thresholdMinutes: rateThreshold);

    final periodLabel = customRange != null
        ? '${_shortDate(customRange.start)}–${_shortDate(customRange.end)}'
        : periodDays == 1
        ? 'Today'
        : '${periodDays}D';

    final pendingSync = syncHealth?.pendingCount ?? 0;
    final isEmptyWorkspace = customers.isEmpty && orders.isEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Compact Hero Header Card
              _HeroHeaderCard(
                businessName: business?.name ?? 'Silver Wholesale',
                pendingSyncCount: pendingSync,
                latestRate: latestRate == null
                    ? null
                    : _HeroRateInfo(
                        perKgText: AppFormatters.money(
                          Money.fromPaise(latestRate.baseRatePaisePerKg),
                        ),
                        perGramText:
                            '₹${RatePerGram.fromE4(latestRate.effectiveSellingE4PerG).toRupeesPerGramDecimal()}/g',
                        updatedText: AppFormatters.formatIsoDateTime(
                          latestRate.fetchedAt,
                        ),
                        isStale: rateIsStale,
                      ),
                selectedDays: customRange == null ? periodDays : null,
                customRangeLabel: customRange == null
                    ? null
                    : '${_shortDate(customRange.start)}–${_shortDate(customRange.end)}',
                onSelectDays: (days) {
                  ref
                      .read(dashboardCustomRangeProvider.notifier)
                      .setRange(null);
                  ref.read(salesPeriodDaysProvider.notifier).setDays(days);
                },
                onPickCustom: _pickCustomRange,
                onTapRate: () => context.go('/silver-rates'),
              ),
              const SizedBox(height: 16),

              // 2. Primary Money KPI Grid (2x2 on phones, 4x1 on desktop >= 1024px)
              LayoutBuilder(
                builder: (context, constraints) {
                  final isDesktop = constraints.maxWidth >= 960;
                  final cards = [
                    _MoneyKpiCard(
                      icon: Icons.today_outlined,
                      tint: AppTheme.success,
                      label: "Today's Sales",
                      value: AppFormatters.money(
                        Money.fromPaise(salesSummary?.todaySalesPaise ?? 0),
                      ),
                      subtext:
                          '${salesSummary?.todayBillCount ?? 0} bill(s) today',
                      onTap: () => context.go('/billing'),
                    ),
                    _MoneyKpiCard(
                      icon: Icons.receipt_long_outlined,
                      tint: scheme.primary,
                      label: 'Period Sales ($periodLabel)',
                      value: AppFormatters.money(
                        Money.fromPaise(salesSummary?.periodSalesPaise ?? 0),
                      ),
                      subtext:
                          '${salesSummary?.periodBillCount ?? 0} issued bill(s)',
                      onTap: () => context.go('/billing'),
                    ),
                    _MoneyKpiCard(
                      icon: Icons.payments_outlined,
                      tint: AppTheme.success,
                      label: 'Payments ($periodLabel)',
                      value: AppFormatters.money(
                        Money.fromPaise(periodPaymentsPaise),
                      ),
                      subtext: '${periodPayments.length} posted receipt(s)',
                      onTap: () => context.go('/payments'),
                    ),
                    _MoneyKpiCard(
                      icon: Icons.account_balance_wallet_outlined,
                      tint: totalOutstandingPaise > 0
                          ? AppTheme.warning
                          : AppTheme.success,
                      label: 'Customer Dues',
                      value: AppFormatters.money(
                        Money.fromPaise(totalOutstandingPaise),
                      ),
                      subtext: overdueCount > 0
                          ? '$overdueCount overdue customer(s)'
                          : 'No overdue dues',
                      badgeText: overdueCount > 0
                          ? '$overdueCount overdue'
                          : null,
                      onTap: () => context.go('/dues'),
                    ),
                  ];

                  if (isDesktop) {
                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < cards.length; i++) ...[
                            if (i > 0) const SizedBox(width: 12),
                            Expanded(child: cards[i]),
                          ],
                        ],
                      ),
                    );
                  }
                  return Column(
                    children: [
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: cards[0]),
                            const SizedBox(width: 12),
                            Expanded(child: cards[1]),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: cards[2]),
                            const SizedBox(width: 12),
                            Expanded(child: cards[3]),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),

              // 3. Quick Actions Row
              _QuickActionsBar(
                onNewOrder: () => context.go('/orders'),
                onNewInvoice: () => context.go('/billing'),
                onAddPayment: () => context.go('/payments'),
                onUpdateRate: () => context.go('/silver-rates'),
                onFineSilver: () => context.go('/fine-silver'),
              ),

              if (isEmptyWorkspace) ...[
                const SizedBox(height: 12),
                Card(
                  color: scheme.primary.withValues(alpha: 0.05),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.science_outlined,
                              size: 20,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 10),
                            const Flexible(
                              child: Text(
                                'New workspace? Load 1 sample DEMO entry per module.',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: _loadingDemo ? null : _loadDemoData,
                              icon: _loadingDemo
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.playlist_add, size: 17),
                              label: const Text('Load Demo Data'),
                            ),
                            TextButton(
                              onPressed: () => context.go('/settings'),
                              child: const Text('Settings'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),

              // 4. Needs Attention Strip
              _NeedsAttentionStrip(
                awaitingOrders: awaitingMfgOrPacking,
                pendingReturns: pendingReturnsCount,
                overdueCustomers: overdueCount,
                onTapOrders: () => context.go('/orders'),
                onTapReturns: () => context.go('/returns'),
                onTapDues: () => context.go('/dues'),
              ),
              const SizedBox(height: 18),

              // 5. Workshop & Metal Balances Section
              Text(
                'Workshop & Metal Balances',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.1,
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cards = <Widget>[
                    _MetalBalanceCard(
                      icon: Icons.inventory_2_outlined,
                      tint: scheme.primary,
                      label: 'Finished Stock',
                      value: AppFormatters.weightGrams(
                        Weight.fromMilligrams(finishedBal?.weightMg ?? 0),
                      ),
                      helper: '${finishedBal?.quantity ?? 0} pc(s) in stock',
                      onTap: () => context.go('/inventory'),
                    ),
                    if (showRawSilver)
                      _MetalBalanceCard(
                        icon: Icons.scale_outlined,
                        tint: scheme.secondary,
                        label: 'Raw Silver',
                        value: AppFormatters.weightGrams(
                          Weight.fromMilligrams(rawBal?.weightMg ?? 0),
                        ),
                        helper: 'Shop bullion balance',
                        onTap: () => context.go('/inventory'),
                      ),
                    _MetalBalanceCard(
                      icon: Icons.savings_outlined,
                      tint: AppTheme.warning,
                      label: 'Customer Fine Silver',
                      tag: 'Held Separately',
                      isDistinct: true,
                      value: AppFormatters.weightGrams(
                        Weight.fromMilligrams(
                          fineSummary?.totalFineWeightMg ?? 0,
                        ),
                      ),
                      helper: '${fineSummary?.lotCount ?? 0} active lot(s)',
                      onTap: () => context.go('/fine-silver'),
                    ),
                  ];

                  if (constraints.maxWidth >= 700) {
                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < cards.length; i++) ...[
                            if (i > 0) const SizedBox(width: 12),
                            Expanded(child: cards[i]),
                          ],
                        ],
                      ),
                    );
                  }
                  if (cards.length == 3) {
                    return Column(
                      children: [
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: cards[0]),
                              const SizedBox(width: 12),
                              Expanded(child: cards[1]),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        cards[2],
                      ],
                    );
                  }
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: cards[0]),
                        const SizedBox(width: 12),
                        Expanded(child: cards[1]),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),

              // 6. Recent Activity (Single Tabbed Card: Bills | Orders | Payments)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Recent Activity',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SegmentedButton<_ActivityTab>(
                            showSelectedIcon: false,
                            style: ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(horizontal: 10),
                              ),
                              textStyle: WidgetStatePropertyAll(
                                theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            segments: const [
                              ButtonSegment(
                                value: _ActivityTab.bills,
                                label: Text('Bills'),
                              ),
                              ButtonSegment(
                                value: _ActivityTab.orders,
                                label: Text('Orders'),
                              ),
                              ButtonSegment(
                                value: _ActivityTab.payments,
                                label: Text('Payments'),
                              ),
                            ],
                            selected: {_activityTab},
                            onSelectionChanged: (s) =>
                                setState(() => _activityTab = s.first),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Divider(),
                      _buildActivityContent(
                        context,
                        invoices: invoices,
                        orders: orders,
                        payments: payments,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 7. Minimal Single-Line Footer
              Center(
                child: Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Local SQLite v${AppDatabase.latestVersion}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text('•', style: TextStyle(color: scheme.onSurfaceVariant)),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      onPressed: () => context.go('/settings'),
                      icon: const Icon(Icons.backup_outlined, size: 15),
                      label: const Text('Backup'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActivityContent(
    BuildContext context, {
    required List<Invoice> invoices,
    required List<CustomerOrder> orders,
    required List<Payment> payments,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    switch (_activityTab) {
      case _ActivityTab.bills:
        final recent = invoices.take(5).toList();
        if (recent.isEmpty) {
          return _EmptyActivity(
            icon: Icons.receipt_long_outlined,
            message: 'No bills issued yet.',
            actionLabel: 'Open Billing',
            onAction: () => context.go('/billing'),
          );
        }
        return Column(
          children: [
            for (final inv in recent)
              _ActivityRow(
                title: inv.invoiceNumber,
                subtitle: '${inv.invoiceDate}  •  ${inv.status.label}',
                trailing: AppFormatters.money(Money.fromPaise(inv.totalPaise)),
                statusColor: inv.status == InvoiceStatus.cancelled
                    ? AppTheme.danger
                    : inv.status == InvoiceStatus.issued
                    ? AppTheme.success
                    : AppTheme.warning,
                tabular: _tabular,
                onTap: () => context.go('/billing'),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => context.go('/billing'),
                child: const Text('View all bills'),
              ),
            ),
          ],
        );

      case _ActivityTab.orders:
        final recent = orders.take(5).toList();
        if (recent.isEmpty) {
          return _EmptyActivity(
            icon: Icons.assignment_outlined,
            message: 'No orders created yet.',
            actionLabel: 'Open Orders',
            onAction: () => context.go('/orders'),
          );
        }
        return Column(
          children: [
            for (final ord in recent)
              _ActivityRow(
                title: ord.orderNumber,
                subtitle: '${ord.orderDate}  •  ${ord.status.label}',
                trailing: '${ord.totalQuantity} pcs',
                statusColor: ord.status == OrderStatus.cancelled
                    ? AppTheme.danger
                    : ord.status == OrderStatus.completed
                    ? AppTheme.success
                    : scheme.primary,
                tabular: _tabular,
                onTap: () => context.go('/orders'),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => context.go('/orders'),
                child: const Text('View all orders'),
              ),
            ),
          ],
        );

      case _ActivityTab.payments:
        final recent = payments.take(5).toList();
        if (recent.isEmpty) {
          return _EmptyActivity(
            icon: Icons.payments_outlined,
            message: 'No payments recorded yet.',
            actionLabel: 'Open Payments',
            onAction: () => context.go('/payments'),
          );
        }
        return Column(
          children: [
            for (final pay in recent)
              _ActivityRow(
                title: pay.paymentNumber,
                subtitle: '${pay.paymentDate}  •  ${pay.method.label}',
                trailing: AppFormatters.money(Money.fromPaise(pay.amountPaise)),
                statusColor: pay.status == PaymentStatus.reversed
                    ? AppTheme.danger
                    : AppTheme.success,
                tabular: _tabular,
                onTap: () => context.go('/payments'),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => context.go('/payments'),
                child: const Text('View all payments'),
              ),
            ),
          ],
        );
    }
  }
}

class _HeroRateInfo {
  const _HeroRateInfo({
    required this.perKgText,
    required this.perGramText,
    required this.updatedText,
    required this.isStale,
  });

  final String perKgText;
  final String perGramText;
  final String updatedText;
  final bool isStale;
}

class _HeroHeaderCard extends StatelessWidget {
  const _HeroHeaderCard({
    required this.businessName,
    required this.pendingSyncCount,
    required this.latestRate,
    required this.selectedDays,
    required this.customRangeLabel,
    required this.onSelectDays,
    required this.onPickCustom,
    required this.onTapRate,
  });

  final String businessName;
  final int pendingSyncCount;
  final _HeroRateInfo? latestRate;
  final int? selectedDays;
  final String? customRangeLabel;
  final ValueChanged<int> onSelectDays;
  final VoidCallback onPickCustom;
  final VoidCallback onTapRate;

  @override
  Widget build(BuildContext context) {
    final pillText = pendingSyncCount > 0
        ? 'Offline • $pendingSyncCount queued'
        : 'Offline • Local';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppTheme.brandNavy, Color(0xFF0E7490)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppTheme.brandNavy.withValues(alpha: 0.16),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Business name + quiet Offline • Local pill
          Row(
            children: [
              Expanded(
                child: Text(
                  businessName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.offline_pin_outlined,
                      size: 13,
                      color: Colors.white.withValues(alpha: 0.92),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      pillText,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.95),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Middle row: Tappable Silver Rate tile directly inside hero
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTapRate,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.trending_up, color: Colors.white, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: latestRate == null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Silver Rate not set',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Tap to fetch live spot or enter manually',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.8),
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    '${latestRate!.perKgText}/kg',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '(${latestRate!.perGramText} selling)',
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.88,
                                      ),
                                      fontSize: 12,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                'Updated: ${latestRate!.updatedText}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.78),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(width: 8),
                  if (latestRate == null || latestRate!.isStale)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Stale',
                        style: TextStyle(
                          color: Color(0xFF451A03),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  else
                    const Icon(
                      Icons.chevron_right,
                      color: Colors.white70,
                      size: 18,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Bottom row: Horizontal date range chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _HeroRangeChip(
                  label: 'Today',
                  selected: selectedDays == 1,
                  onTap: () => onSelectDays(1),
                ),
                const SizedBox(width: 8),
                _HeroRangeChip(
                  label: '7D',
                  selected: selectedDays == 7,
                  onTap: () => onSelectDays(7),
                ),
                const SizedBox(width: 8),
                _HeroRangeChip(
                  label: '30D',
                  selected: selectedDays == 30,
                  onTap: () => onSelectDays(30),
                ),
                const SizedBox(width: 8),
                _HeroRangeChip(
                  label: customRangeLabel ?? 'Custom',
                  selected: customRangeLabel != null,
                  icon: Icons.calendar_today_outlined,
                  onTap: onPickCustom,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroRangeChip extends StatelessWidget {
  const _HeroRangeChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? Colors.white
                : Colors.white.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13,
                color: selected ? AppTheme.brandNavy : Colors.white,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? AppTheme.brandNavy : Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoneyKpiCard extends StatelessWidget {
  const _MoneyKpiCard({
    required this.icon,
    required this.tint,
    required this.label,
    required this.value,
    required this.subtext,
    this.badgeText,
    required this.onTap,
  });

  final IconData icon;
  final Color tint;
  final String label;
  final String value;
  final String subtext;
  final String? badgeText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, size: 17, color: tint),
                  ),
                  const Spacer(),
                  if (badgeText != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.danger.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        badgeText!,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.danger,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtext,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionsBar extends StatelessWidget {
  const _QuickActionsBar({
    required this.onNewOrder,
    required this.onNewInvoice,
    required this.onAddPayment,
    required this.onUpdateRate,
    required this.onFineSilver,
  });

  final VoidCallback onNewOrder;
  final VoidCallback onNewInvoice;
  final VoidCallback onAddPayment;
  final VoidCallback onUpdateRate;
  final VoidCallback onFineSilver;

  @override
  Widget build(BuildContext context) {
    final actions = [
      (Icons.add_task_outlined, 'New Order', onNewOrder),
      (Icons.receipt_long_outlined, 'New Invoice', onNewInvoice),
      (Icons.payments_outlined, 'Add Payment', onAddPayment),
      (Icons.trending_up_outlined, 'Update Rate', onUpdateRate),
      (Icons.savings_outlined, 'Fine Silver', onFineSilver),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 780) {
          return Row(
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: _QuickActionChip(
                    icon: actions[i].$1,
                    label: actions[i].$2,
                    onTap: actions[i].$3,
                  ),
                ),
              ],
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _QuickActionChip(
                  icon: actions[i].$1,
                  label: actions[i].$2,
                  onTap: actions[i].$3,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: scheme.primary),
              const SizedBox(width: 7),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NeedsAttentionStrip extends StatelessWidget {
  const _NeedsAttentionStrip({
    required this.awaitingOrders,
    required this.pendingReturns,
    required this.overdueCustomers,
    required this.onTapOrders,
    required this.onTapReturns,
    required this.onTapDues,
  });

  final int awaitingOrders;
  final int pendingReturns;
  final int overdueCustomers;
  final VoidCallback onTapOrders;
  final VoidCallback onTapReturns;
  final VoidCallback onTapDues;

  @override
  Widget build(BuildContext context) {
    final total = awaitingOrders + pendingReturns + overdueCustomers;
    if (total == 0) {
      return Card(
        color: AppTheme.success.withValues(alpha: 0.06),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              const Icon(
                Icons.check_circle_outline,
                size: 18,
                color: AppTheme.success,
              ),
              const SizedBox(width: 8),
              const Text(
                'All caught up',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: AppTheme.success,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'No pending alerts',
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (awaitingOrders > 0)
          _AttentionPill(
            icon: Icons.precision_manufacturing_outlined,
            color: AppTheme.brandNavy,
            label: '$awaitingOrders order(s) awaiting Mfg / Packing',
            onTap: onTapOrders,
          ),
        if (pendingReturns > 0)
          _AttentionPill(
            icon: Icons.assignment_return_outlined,
            color: AppTheme.warning,
            label: '$pendingReturns return(s) awaiting Inspection',
            onTap: onTapReturns,
          ),
        if (overdueCustomers > 0)
          _AttentionPill(
            icon: Icons.warning_amber_rounded,
            color: AppTheme.danger,
            label: '$overdueCustomers overdue customer(s)',
            onTap: onTapDues,
          ),
      ],
    );
  }
}

class _AttentionPill extends StatelessWidget {
  const _AttentionPill({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.28)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 15, color: color),
          ],
        ),
      ),
    );
  }
}

class _MetalBalanceCard extends StatelessWidget {
  const _MetalBalanceCard({
    required this.icon,
    required this.tint,
    required this.label,
    required this.value,
    required this.helper,
    this.tag,
    this.isDistinct = false,
    required this.onTap,
  });

  final IconData icon;
  final Color tint;
  final String label;
  final String value;
  final String helper;
  final String? tag;
  final bool isDistinct;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      color: isDistinct ? AppTheme.warning.withValues(alpha: 0.05) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isDistinct
              ? AppTheme.warning.withValues(alpha: 0.4)
              : scheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: tint),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (tag != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.warning.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        tag!,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.warning,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                helper,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.statusColor,
    required this.tabular,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String trailing;
  final Color statusColor;
  final List<FontFeature> tabular;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              trailing,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: tabular,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyActivity extends StatelessWidget {
  const _EmptyActivity({
    required this.icon,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    );
  }
}
