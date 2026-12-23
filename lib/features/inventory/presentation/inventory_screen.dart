import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/stock_movement.dart';
import '../../business_setup/application/business_providers.dart';
import '../../fine_silver/application/fine_silver_providers.dart';
import '../../products/application/product_providers.dart';
import '../application/inventory_providers.dart';
import '../data/sqlite_inventory_repository.dart';

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  Future<void> _showMovementDialog({
    required StockMovementType initialType,
  }) async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    final products = await ref
        .read(productRepositoryProvider)
        .listProducts(businessId: businessId, isActive: true);
    if (!mounted) return;

    final formKey = GlobalKey<FormState>();
    var bucket = StockBucket.rawSilver;
    var direction = MovementDirection.stockIn;
    String? productId;
    final wtCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '0');
    final touchCtrl = TextEditingController(text: '999');
    final notesCtrl = TextEditingController();
    final overrideCtrl = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Text(initialType.label),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<StockBucket>(
                      initialValue: bucket,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Stock Bucket',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: StockBucket.rawSilver,
                          child: Text('Raw Silver'),
                        ),
                        DropdownMenuItem(
                          value: StockBucket.wip,
                          child: Text('Work in Progress'),
                        ),
                        DropdownMenuItem(
                          value: StockBucket.finishedGoods,
                          child: Text('Finished Goods'),
                        ),
                        DropdownMenuItem(
                          value: StockBucket.recoverableScrap,
                          child: Text('Recoverable Scrap'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setDialogState(() => bucket = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    if (initialType == StockMovementType.adjustment) ...[
                      DropdownButtonFormField<MovementDirection>(
                        initialValue: direction,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Direction',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: MovementDirection.stockIn,
                            child: Text('In (+)'),
                          ),
                          DropdownMenuItem(
                            value: MovementDirection.stockOut,
                            child: Text('Out (−)'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) setDialogState(() => direction = v);
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (bucket == StockBucket.finishedGoods &&
                        products.isNotEmpty) ...[
                      DropdownButtonFormField<String?>(
                        initialValue: productId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Product (optional)',
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: null,
                            child: Text('General finished goods'),
                          ),
                          for (final p in products)
                            DropdownMenuItem(value: p.id, child: Text(p.name)),
                        ],
                        onChanged: (v) => setDialogState(() => productId = v),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: 170,
                          child: TextFormField(
                            controller: wtCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Weight (g) *',
                            ),
                            validator: (v) {
                              final req = AppValidators.requiredText(
                                v,
                                fieldName: 'Weight',
                              );
                              if (req != null) return req;
                              return AppValidators.optionalNonNegativeAmount(
                                v,
                                fieldName: 'Weight',
                              );
                            },
                          ),
                        ),
                        SizedBox(
                          width: 140,
                          child: TextFormField(
                            controller: qtyCtrl,
                            decoration: const InputDecoration(labelText: 'Qty'),
                            keyboardType: TextInputType.number,
                            validator: (v) => AppValidators.nonNegativeInt(
                              v,
                              fieldName: 'Qty',
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 150,
                          child: TextFormField(
                            controller: touchCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Touch',
                            ),
                            validator: AppValidators.optionalTouchPerThousand,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: notesCtrl,
                      decoration: InputDecoration(
                        labelText: initialType == StockMovementType.adjustment
                            ? 'Reason *'
                            : 'Notes',
                      ),
                      validator: initialType == StockMovementType.adjustment
                          ? (v) => AppValidators.requiredText(
                              v,
                              fieldName: 'Reason',
                            )
                          : null,
                    ),
                    if (direction == MovementDirection.stockOut) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: overrideCtrl,
                        decoration: const InputDecoration(
                          labelText:
                              'Negative Stock Override Reason (if enabled in Settings)',
                        ),
                      ),
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 10),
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
                  final owner = await ref
                      .read(businessRepositoryProvider)
                      .getLocalOwnerProfile();
                  final today = DateTime.now()
                      .toUtc()
                      .toIso8601String()
                      .substring(0, 10);
                  await ref
                      .read(inventoryRepositoryProvider)
                      .postMovement(
                        PostStockMovementInput(
                          businessId: businessId,
                          movementDate: today,
                          stockBucket: bucket,
                          productId: productId,
                          movementType: initialType,
                          direction: direction,
                          quantity: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                          weightMg: Weight.fromGramsString(
                            wtCtrl.text,
                          ).milligrams,
                          touchScaled: touchCtrl.text.trim().isEmpty
                              ? null
                              : Touch.fromPerThousandString(
                                  touchCtrl.text,
                                ).scaled,
                          notes: notesCtrl.text,
                          overrideReason: overrideCtrl.text,
                        ),
                        actorProfileId: owner?.id,
                      );
                  ref.invalidate(stockSummaryProvider);
                  ref.invalidate(finishedStockByProductProvider);
                  ref.invalidate(stockMovementsProvider);
                  ref.invalidate(syncHealthProvider);
                  ref.invalidate(auditLogCountProvider);
                  if (!dialogCtx.mounted) return;
                  Navigator.of(dialogCtx).pop();
                } catch (e) {
                  setDialogState(() => error = '$e');
                }
              },
              child: const Text('Post Movement'),
            ),
          ],
        ),
      ),
    );
    wtCtrl.dispose();
    qtyCtrl.dispose();
    touchCtrl.dispose();
    notesCtrl.dispose();
    overrideCtrl.dispose();
  }

  Future<void> _reverseMovement(StockMovement movement) async {
    final reasonCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Reverse Stock Movement'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: reasonCtrl,
            decoration: const InputDecoration(labelText: 'Reversal Reason *'),
            validator: (v) =>
                AppValidators.requiredText(v, fieldName: 'Reason'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(dialogCtx).pop(true);
              }
            },
            child: const Text('Reverse'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      reasonCtrl.dispose();
      return;
    }
    try {
      final owner = await ref
          .read(businessRepositoryProvider)
          .getLocalOwnerProfile();
      await ref
          .read(inventoryRepositoryProvider)
          .reverseMovement(
            businessId: movement.businessId,
            movementId: movement.id,
            reason: reasonCtrl.text,
            actorProfileId: owner?.id,
          );
      ref.invalidate(stockSummaryProvider);
      ref.invalidate(finishedStockByProductProvider);
      ref.invalidate(stockMovementsProvider);
      ref.invalidate(syncHealthProvider);
      ref.invalidate(auditLogCountProvider);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Reversal failed: $e')));
    } finally {
      reasonCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = ref.watch(stockSummaryProvider).value ?? const {};
    final fineSummary = ref.watch(fineSilverSummaryProvider).value;
    final movementsAsync = ref.watch(stockMovementsProvider);
    final settings = ref.watch(activeBusinessSettingsProvider).value;

    final buckets = [
      StockBucket.rawSilver,
      if (settings?.enableWipTracking ?? false) StockBucket.wip,
      StockBucket.finishedGoods,
      StockBucket.recoverableScrap,
    ];

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: () =>
                    _showMovementDialog(initialType: StockMovementType.opening),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Opening / Receipt'),
              ),
              OutlinedButton.icon(
                onPressed: () => _showMovementDialog(
                  initialType: StockMovementType.adjustment,
                ),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Manual Adjustment'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final bucket in buckets)
                SizedBox(
                  width: 220,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bucket.label,
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            AppFormatters.weightGrams(
                              Weight.fromMilligrams(
                                summary[bucket]?.weightMg ?? 0,
                              ),
                            ),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            'Qty: ${summary[bucket]?.quantity ?? 0}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              SizedBox(
                width: 240,
                child: Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => context.go('/fine-silver'),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Customer Fine Silver',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            AppFormatters.weightGrams(
                              Weight.fromMilligrams(
                                fineSummary?.totalFineWeightMg ?? 0,
                              ),
                            ),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            'Separate account (${fineSummary?.lotCount ?? 0} lots) →',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Append-Only Stock Movements',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: movementsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error loading ledger: $e')),
              data: (movements) {
                if (movements.isEmpty) {
                  return const Center(
                    child: Text('No stock movements recorded yet.'),
                  );
                }
                return ListView.separated(
                  itemCount: movements.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final m = movements[idx];
                    final isOut = m.direction == MovementDirection.stockOut;
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          isOut
                              ? Icons.remove_circle_outline
                              : Icons.add_circle_outline,
                          color: isOut ? AppTheme.danger : AppTheme.success,
                        ),
                        title: Text(
                          '${m.stockBucket.label} • ${m.movementType.label}'
                          '${m.productName == null ? '' : ' (${m.productName})'}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${m.movementDate} • ${AppFormatters.weightGrams(Weight.fromMilligrams(m.weightDeltaMg))}'
                          ' • Qty: ${m.quantityDelta}'
                          '${m.notes == null ? '' : ' • ${m.notes}'}',
                        ),
                        trailing: m.reversalOfId == null
                            ? TextButton(
                                onPressed: () => _reverseMovement(m),
                                child: const Text('Reverse'),
                              )
                            : const Text('Reversal'),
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
