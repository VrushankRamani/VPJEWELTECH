import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/order_providers.dart';
import '../domain/order_models.dart';

class OrderDetailScreen extends ConsumerWidget {
  const OrderDetailScreen({super.key, required this.orderId});

  final String orderId;

  Future<void> _confirmDraft(
    BuildContext context,
    WidgetRef ref,
    WholesaleOrder order,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm Order & Lock Rate?'),
        content: Text(
          'Confirming ${order.orderNumber} will permanently lock the selling rate '
          '(${order.appliedSellingRatePaisePerKg == null ? '-' : RatePerKgPaise(order.appliedSellingRatePaisePerKg!).formatInrPerKg()}) '
          'and freeze the customer & product snapshots.\n\nFuture market rate changes will NOT alter this order.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(Icons.lock_outline, size: 16),
            label: const Text('Confirm & Lock'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final deviceId = await ref
        .read(appSettingsRepositoryProvider)
        .getValue(AppSettingsRepository.keyDeviceId);

    await ref
        .read(orderRepositoryProvider)
        .confirmOrder(
          businessId: active.business.id,
          orderId: order.id,
          deviceCode: active.device?.deviceCode ?? 'W1',
          includeFiscalYear: active.settings.invoiceNumberIncludeFy,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );

    ref.invalidate(ordersListProvider);
    ref.invalidate(orderDetailProvider(order.id));
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
  }

  Future<void> _cancelOrder(
    BuildContext context,
    WidgetRef ref,
    WholesaleOrder order,
  ) async {
    final reasonCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel ${order.orderNumber}?'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: reasonCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Cancellation Reason *',
            ),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Reason is required.' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep Order'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.dangerColor,
            ),
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(context).pop(true);
              }
            },
            child: const Text('Cancel Order'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed != true) return;

    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final deviceId = await ref
        .read(appSettingsRepositoryProvider)
        .getValue(AppSettingsRepository.keyDeviceId);

    await ref
        .read(orderRepositoryProvider)
        .cancelOrder(
          businessId: active.business.id,
          orderId: order.id,
          reason: reason,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );

    ref.invalidate(ordersListProvider);
    ref.invalidate(orderDetailProvider(order.id));
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orderAsync = ref.watch(orderDetailProvider(orderId));

    return orderAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => ErrorStateView(message: 'Failed to load order: $err'),
      data: (order) {
        if (order == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Order not found in active business.'),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => context.go('/orders'),
                  child: const Text('Back to Orders'),
                ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: () => context.go('/orders'),
                            icon: const Icon(Icons.arrow_back),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                order.orderNumber,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${order.customerName} • ${order.status.label}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (order.status == OrderStatus.draft) ...[
                            OutlinedButton.icon(
                              onPressed: () =>
                                  context.push('/orders/${order.id}/edit'),
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              label: const Text('Edit Draft'),
                            ),
                            FilledButton.icon(
                              onPressed: () =>
                                  _confirmDraft(context, ref, order),
                              icon: const Icon(Icons.lock_outline, size: 16),
                              label: const Text('Confirm & Lock'),
                            ),
                          ],
                          if (order.status != OrderStatus.cancelled)
                            OutlinedButton.icon(
                              onPressed: () =>
                                  _cancelOrder(context, ref, order),
                              icon: const Icon(Icons.cancel_outlined, size: 16),
                              label: const Text('Cancel Order'),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: order.isRateLocked
                            ? AppTheme.champagneGold
                            : AppTheme.cardBorder,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            order.isRateLocked
                                ? 'Locked Rate Snapshot (${order.lockNumber ?? ''})'
                                : 'Draft Rate Snapshot (Not Yet Locked)',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const Divider(height: 20),
                          _Row(
                            'Market Base Rate',
                            order.appliedBaseRatePaisePerKg == null
                                ? '—'
                                : RatePerKgPaise(
                                    order.appliedBaseRatePaisePerKg!,
                                  ).formatInrPerKg(),
                          ),
                          _Row(
                            'Markup Snapshot',
                            PercentageX10000(
                              order.appliedMarkupPctX10000 ?? 0,
                            ).format(),
                          ),
                          _Row(
                            'Agreed Selling Rate',
                            order.appliedSellingRatePaisePerKg == null
                                ? '—'
                                : RatePerKgPaise(
                                    order.appliedSellingRatePaisePerKg!,
                                  ).formatInrPerKg(),
                          ),
                          _Row('Source', order.rateSource ?? '—'),
                          if (order.isManualRateOverride)
                            _Row(
                              'Override Reason',
                              order.rateOverrideReason ?? '—',
                            ),
                          _Row('Rounding Mode', order.roundingMode.dbValue),
                          if (order.rateLockedAt != null)
                            _Row('Locked At (UTC)', order.rateLockedAt!),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Order Line Items (ORDER / PROFORMA — Not a Tax Invoice)',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              columns: const [
                                DataColumn(label: Text('Product')),
                                DataColumn(label: Text('SKU')),
                                DataColumn(label: Text('Qty'), numeric: true),
                                DataColumn(
                                  label: Text('Weight'),
                                  numeric: true,
                                ),
                                DataColumn(label: Text('Touch')),
                                DataColumn(label: Text('Basis')),
                                DataColumn(
                                  label: Text('Line Total'),
                                  numeric: true,
                                ),
                              ],
                              rows: [
                                for (final item in order.items)
                                  DataRow(
                                    cells: [
                                      DataCell(Text(item.productNameSnapshot)),
                                      DataCell(Text(item.skuSnapshot)),
                                      DataCell(Text('${item.quantity}')),
                                      DataCell(
                                        Text(
                                          item.grossWeight.formatGrams(
                                            trimTrailingZeros: true,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          item.touchX100 == null
                                              ? '—'
                                              : TouchX100(
                                                  item.touchX100!,
                                                ).format(),
                                        ),
                                      ),
                                      DataCell(Text(item.pricingBasis.label)),
                                      DataCell(
                                        Text(
                                          item.lineTotal.formatInr(),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                          const Divider(height: 20),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              'Order Total: ${order.orderTotal.formatInr()}',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.navy,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Status History & Notes',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const Divider(height: 20),
                          if (order.customerInstructions != null)
                            _Row('Customer Notes', order.customerInstructions!),
                          if (order.internalNotes != null)
                            _Row('Internal Notes', order.internalNotes!),
                          if (order.cancellationReason != null)
                            _Row(
                              'Cancellation Reason',
                              order.cancellationReason!,
                            ),
                          const SizedBox(height: 8),
                          for (final h in order.statusHistory)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '• ${h.fromStatus ?? 'new'} → ${h.toStatus.label} (${h.changedAt.split('T').first})'
                                '${h.reason != null ? ' — ${h.reason}' : ''}',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 180,
            child: Text(
              label,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
