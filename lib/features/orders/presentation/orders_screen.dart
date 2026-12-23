import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/order.dart';
import '../../business_setup/application/business_providers.dart';
import '../../customers/application/customer_providers.dart';
import '../../products/application/product_providers.dart';
import '../../silver_rates/application/silver_rate_providers.dart';
import '../application/order_providers.dart';
import '../data/sqlite_order_repository.dart';

class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> {
  Future<void> _showOrderDialog({CustomerOrder? existingDraft}) async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;

    final customers = await ref
        .read(customerRepositoryProvider)
        .listCustomers(businessId: businessId, isActive: true);
    final products = await ref
        .read(productRepositoryProvider)
        .listProducts(businessId: businessId, isActive: true);
    final rateLocks = await ref
        .read(silverRateRepositoryProvider)
        .listRateLocks(businessId: businessId, availableOnly: true);

    if (!mounted) return;
    if (customers.isEmpty || products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Add at least one active customer and one active product first.',
          ),
        ),
      );
      return;
    }

    final formKey = GlobalKey<FormState>();
    String selectedCustomerId = existingDraft?.customerId ?? customers.first.id;
    String selectedProductId = existingDraft?.items.isNotEmpty == true
        ? existingDraft!.items.first.productId
        : products.first.id;
    var rateRule = existingDraft?.rateRuleType ?? RateRuleType.atBilling;
    String? selectedRateLockId = existingDraft?.rateLockId;

    final firstItem = existingDraft?.items.isNotEmpty == true
        ? existingDraft!.items.first
        : null;
    final qtyCtrl = TextEditingController(
      text: firstItem == null ? '0' : firstItem.quantity.toString(),
    );
    final grossWtCtrl = TextEditingController(
      text: firstItem == null
          ? ''
          : Weight.fromMilligrams(
              firstItem.targetGrossWeightMg,
            ).toGramsDecimal().toString(),
    );
    final touchCtrl = TextEditingController(
      text: firstItem?.touchScaled == null
          ? (products.first.defaultTouchScaled == null
                ? ''
                : Touch.fromScaled(
                    products.first.defaultTouchScaled!,
                  ).toPerThousandDecimal().toString())
          : Touch.fromScaled(
              firstItem!.touchScaled!,
            ).toPerThousandDecimal().toString(),
    );
    final expectedDateCtrl = TextEditingController(
      text: existingDraft?.expectedCompletionDate ?? '',
    );
    final notesCtrl = TextEditingController(text: existingDraft?.notes ?? '');
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final parsedWt = double.tryParse(grossWtCtrl.text.trim());
          final parsedTouch = double.tryParse(touchCtrl.text.trim());
          String finePreview = '—';
          if (parsedWt != null &&
              parsedWt > 0 &&
              parsedTouch != null &&
              parsedTouch > 0 &&
              parsedTouch <= 1000) {
            try {
              final fine = SilverCalculator.calculateFineWeight(
                grossWeight: Weight.fromGramsString(grossWtCtrl.text),
                touch: Touch.fromPerThousandString(touchCtrl.text),
              );
              finePreview = AppFormatters.weightGrams(fine);
            } catch (_) {}
          }

          return AlertDialog(
            title: Text(
              existingDraft == null
                  ? 'New Wholesale Order'
                  : 'Edit Draft ${existingDraft.orderNumber}',
            ),
            content: SizedBox(
              width: 600,
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: selectedCustomerId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Customer *',
                        ),
                        items: [
                          for (final c in customers)
                            DropdownMenuItem(
                              value: c.id,
                              child: Text(c.businessName),
                            ),
                        ],
                        onChanged: existingDraft != null
                            ? null
                            : (v) {
                                if (v != null) {
                                  setDialogState(() => selectedCustomerId = v);
                                }
                              },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: selectedProductId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Product *',
                        ),
                        items: [
                          for (final p in products)
                            DropdownMenuItem(
                              value: p.id,
                              child: Text(
                                p.sku == null ? p.name : '${p.name} (${p.sku})',
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            final prod = products.firstWhere((p) => p.id == v);
                            setDialogState(() {
                              selectedProductId = v;
                              if (prod.defaultTouchScaled != null) {
                                touchCtrl.text = Touch.fromScaled(
                                  prod.defaultTouchScaled!,
                                ).toPerThousandDecimal().toString();
                              }
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: 170,
                            child: TextFormField(
                              controller: qtyCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Target Qty (pcs)',
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) => AppValidators.nonNegativeInt(
                                v,
                                fieldName: 'Quantity',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 185,
                            child: TextFormField(
                              controller: grossWtCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Target Gross Wt (g) *',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) {
                                final req = AppValidators.requiredText(
                                  v,
                                  fieldName: 'Gross weight',
                                );
                                if (req != null) return req;
                                return AppValidators.optionalNonNegativeAmount(
                                  v,
                                  fieldName: 'Gross weight',
                                );
                              },
                            ),
                          ),
                          SizedBox(
                            width: 175,
                            child: TextFormField(
                              controller: touchCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Touch (0.01–1000)',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: AppValidators.optionalTouchPerThousand,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Fine-weight equivalent: $finePreview',
                        style: Theme.of(dialogCtx).textTheme.bodySmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<RateRuleType>(
                        initialValue: rateRule,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Rate Rule',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: RateRuleType.atOrder,
                            child: Text('Rate at order confirmation'),
                          ),
                          DropdownMenuItem(
                            value: RateRuleType.atBilling,
                            child: Text('Rate at final billing'),
                          ),
                          DropdownMenuItem(
                            value: RateRuleType.rateLock,
                            child: Text('Use customer rate lock'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setDialogState(() {
                              rateRule = v;
                              if (v != RateRuleType.rateLock) {
                                selectedRateLockId = null;
                              }
                            });
                          }
                        },
                      ),
                      if (rateRule == RateRuleType.rateLock) ...[
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String?>(
                          initialValue: selectedRateLockId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Select Rate Lock *',
                          ),
                          items: [
                            for (final l in rateLocks.where(
                              (rl) => rl.customerId == selectedCustomerId,
                            ))
                              DropdownMenuItem(
                                value: l.id,
                                child: Text(
                                  '${l.lockNumber} — ${AppFormatters.money(Money.fromPaise(l.lockedRatePaisePerKg))}/kg',
                                ),
                              ),
                          ],
                          onChanged: (v) =>
                              setDialogState(() => selectedRateLockId = v),
                          validator: (v) => v == null || v.isEmpty
                              ? 'Create a rate lock for this customer first.'
                              : null,
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: expectedDateCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Expected Completion Date (YYYY-MM-DD)',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: notesCtrl,
                        decoration: const InputDecoration(labelText: 'Notes'),
                        maxLines: 2,
                      ),
                      if (error != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(dialogCtx).colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (!formKey.currentState!.validate()) return;
                  try {
                    final bRepo = ref.read(businessRepositoryProvider);
                    final owner = await bRepo.getLocalOwnerProfile();
                    final settings = await bRepo.getSettings(businessId);
                    final rounding =
                        settings?.roundingPolicy ?? RoundingPolicy.halfUp;

                    final prod = products.firstWhere(
                      (p) => p.id == selectedProductId,
                    );
                    final targetGrossMg = Weight.fromGramsString(
                      grossWtCtrl.text,
                      policy: rounding,
                    ).milligrams;
                    final touchScaled = touchCtrl.text.trim().isEmpty
                        ? null
                        : Touch.fromPerThousandString(touchCtrl.text).scaled;

                    final itemInput = OrderItemInput(
                      productId: prod.id,
                      quantity: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                      targetPieceWeightMg: prod.defaultPieceWeightMg,
                      targetGrossWeightMg: targetGrossMg,
                      touchScaled: touchScaled,
                      rateBasis: prod.defaultRateBasis,
                      makingChargeMode: prod.defaultMakingChargeMode,
                      makingChargePaise: prod.defaultMakingChargePaise,
                      makingChargeBps: prod.defaultMakingChargeBps,
                    );

                    final repo = ref.read(orderRepositoryProvider);
                    final today = DateTime.now()
                        .toUtc()
                        .toIso8601String()
                        .substring(0, 10);
                    if (existingDraft == null) {
                      await repo.createOrder(
                        CreateOrderInput(
                          businessId: businessId,
                          customerId: selectedCustomerId,
                          orderDate: today,
                          expectedCompletionDate: expectedDateCtrl.text,
                          rateRuleType: rateRule,
                          rateLockId: selectedRateLockId,
                          notes: notesCtrl.text,
                          items: [itemInput],
                        ),
                        actorProfileId: owner?.id,
                      );
                    } else {
                      await repo.updateDraftOrder(
                        businessId: businessId,
                        orderId: existingDraft.id,
                        orderDate: existingDraft.orderDate,
                        expectedCompletionDate: expectedDateCtrl.text,
                        rateRuleType: rateRule,
                        notes: notesCtrl.text,
                        items: [itemInput],
                        actorProfileId: owner?.id,
                      );
                    }

                    ref.invalidate(ordersListProvider);
                    ref.invalidate(customerOrdersProvider);
                    ref.invalidate(syncHealthProvider);
                    ref.invalidate(auditLogCountProvider);
                    if (!dialogCtx.mounted) return;
                    Navigator.of(dialogCtx).pop();
                  } catch (e) {
                    setDialogState(() => error = 'Could not save order: $e');
                  }
                },
                child: Text(
                  existingDraft == null ? 'Create Draft Order' : 'Save Draft',
                ),
              ),
            ],
          );
        },
      ),
    );

    qtyCtrl.dispose();
    grossWtCtrl.dispose();
    touchCtrl.dispose();
    expectedDateCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _transition(CustomerOrder order, OrderStatus next) async {
    try {
      final owner = await ref
          .read(businessRepositoryProvider)
          .getLocalOwnerProfile();
      await ref
          .read(orderRepositoryProvider)
          .transitionStatus(
            businessId: order.businessId,
            orderId: order.id,
            targetStatus: next,
            actorProfileId: owner?.id,
          );
      ref.invalidate(ordersListProvider);
      ref.invalidate(customerOrdersProvider(order.customerId));
      ref.invalidate(syncHealthProvider);
      ref.invalidate(auditLogCountProvider);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Status update failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ordersAsync = ref.watch(ordersListProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Wholesale Customer Orders',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              FilledButton.icon(
                onPressed: () => _showOrderDialog(),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Order'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ordersAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error loading orders: $e')),
              data: (orders) {
                if (orders.isEmpty) {
                  return const Center(
                    child: Text(
                      'No orders yet. Create a wholesale customer order to begin.',
                    ),
                  );
                }
                return ListView.separated(
                  itemCount: orders.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final order = orders[idx];
                    final targetG = AppFormatters.weightGrams(
                      Weight.fromMilligrams(order.totalTargetWeightMg),
                    );
                    final producedG = AppFormatters.weightGrams(
                      Weight.fromMilligrams(order.totalProducedWeightMg),
                    );
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${order.orderNumber}  •  ${order.customerName ?? 'Customer'}',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                _OrderStatusBadge(status: order.status),
                                const SizedBox(width: 8),
                                if (order.status.isEditable)
                                  IconButton(
                                    tooltip: 'Edit draft',
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                    onPressed: () =>
                                        _showOrderDialog(existingDraft: order),
                                  ),
                                if (order.status.allowedNextStatuses.isNotEmpty)
                                  PopupMenuButton<OrderStatus>(
                                    tooltip: 'Change status',
                                    icon: const Icon(Icons.more_vert),
                                    onSelected: (next) =>
                                        _transition(order, next),
                                    itemBuilder: (context) => [
                                      for (final s
                                          in order.status.allowedNextStatuses)
                                        PopupMenuItem(
                                          value: s,
                                          child: Text('Move to ${s.label}'),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Date: ${order.orderDate}  •  Target: $targetG (${order.totalQuantity} pcs)  •  Produced: $producedG (${order.totalProducedQuantity} pcs)  •  Rule: ${order.rateRuleType.label}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (order.items.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              for (final item in order.items)
                                Text(
                                  '• ${item.productName ?? 'Product'}: '
                                  '${AppFormatters.weightGrams(Weight.fromMilligrams(item.targetGrossWeightMg))} '
                                  '(Fine eq: ${AppFormatters.weightGrams(Weight.fromMilligrams(item.fineWeightMg))})',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderStatusBadge extends StatelessWidget {
  const _OrderStatusBadge({required this.status});
  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      OrderStatus.completed || OrderStatus.packed => AppTheme.success,
      OrderStatus.cancelled => AppTheme.danger,
      OrderStatus.inManufacturing ||
      OrderStatus.partiallyReady => AppTheme.warning,
      _ => Theme.of(context).colorScheme.primary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
