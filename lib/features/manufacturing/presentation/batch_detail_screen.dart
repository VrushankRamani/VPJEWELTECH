import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../fine_silver/application/fine_silver_providers.dart';
import '../../fine_silver/domain/fine_silver_models.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../inventory/domain/inventory_models.dart';
import '../../packing/application/packing_providers.dart';
import '../application/manufacturing_providers.dart';
import '../domain/manufacturing_models.dart';

class BatchDetailScreen extends ConsumerWidget {
  const BatchDetailScreen({super.key, required this.batchId});

  final String batchId;

  Future<void> _addInputDialog(
    BuildContext context,
    WidgetRef ref,
    ProductionBatch batch,
  ) async {
    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final allItems = await ref
        .read(inventoryRepositoryProvider)
        .listBalances(businessId: active.business.id);
    final rawItems = allItems
        .where((i) => i.stockBucket != StockBucket.finishedGoods)
        .toList();
    final allLots = await ref
        .read(fineSilverRepositoryProvider)
        .listDeposits(
          businessId: active.business.id,
          ownershipFilter: FineSilverOwnershipMode.customerOwned,
        );
    final customerLots = allLots.where((l) => l.remainingFineMg > 0).toList();
    if (!context.mounted) return;
    if (rawItems.isEmpty && customerLots.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Add a raw silver item in Inventory or a customer-owned Fine Silver deposit lot first.',
          ),
        ),
      );
      return;
    }

    var inputSource = rawItems.isNotEmpty ? 'business' : 'customer';
    String? selectedStockId = rawItems.isNotEmpty ? rawItems.first.id : null;
    String? selectedLotId = customerLots.isNotEmpty
        ? customerLots.first.id
        : null;
    final grossCtrl = TextEditingController();
    final touchCtrl = TextEditingController(
      text: inputSource == 'business'
          ? (rawItems.first.defaultTouchX100 == null
                ? '925'
                : TouchX100(rawItems.first.defaultTouchX100!).format())
          : TouchX100(customerLots.first.appliedTouchX100).format(),
    );
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Add Manufacturing Input'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (error != null) ...[
                        Text(
                          error!,
                          style: const TextStyle(color: AppTheme.dangerColor),
                        ),
                        const SizedBox(height: 8),
                      ],
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: inputSource,
                        decoration: const InputDecoration(
                          labelText: 'Ownership / Source Type *',
                        ),
                        items: [
                          if (rawItems.isNotEmpty)
                            const DropdownMenuItem(
                              value: 'business',
                              child: Text('Business-Owned Stock (Raw / Scrap)'),
                            ),
                          if (customerLots.isNotEmpty)
                            const DropdownMenuItem(
                              value: 'customer',
                              child: Text('Customer-Owned Fine Silver Lot'),
                            ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setDialogState(() {
                            inputSource = v;
                            error = null;
                            if (v == 'customer' && selectedLotId != null) {
                              final lot = customerLots.firstWhere(
                                (l) => l.id == selectedLotId,
                              );
                              touchCtrl.text = TouchX100(
                                lot.appliedTouchX100,
                              ).format();
                            } else if (v == 'business' &&
                                selectedStockId != null) {
                              final item = rawItems.firstWhere(
                                (i) => i.id == selectedStockId,
                              );
                              touchCtrl.text = item.defaultTouchX100 == null
                                  ? '925'
                                  : TouchX100(item.defaultTouchX100!).format();
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      if (inputSource == 'business')
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: selectedStockId,
                          decoration: const InputDecoration(
                            labelText: 'Source Stock Item *',
                          ),
                          items: [
                            for (final item in rawItems)
                              DropdownMenuItem(
                                value: item.id,
                                child: Text(
                                  '${item.itemName} (${item.availableGross.formatGrams(trimTrailingZeros: true)})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setDialogState(() => selectedStockId = v);
                            }
                          },
                        )
                      else ...[
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: selectedLotId,
                          decoration: const InputDecoration(
                            labelText: 'Customer Fine Silver Lot *',
                          ),
                          items: [
                            for (final lot in customerLots)
                              DropdownMenuItem(
                                value: lot.id,
                                child: Text(
                                  '${lot.depositNumber} • ${lot.customerName} (Rem: ${lot.remainingFineWeight.formatGrams(trimTrailingZeros: true)} fine)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              final lot = customerLots.firstWhere(
                                (l) => l.id == v,
                              );
                              setDialogState(() {
                                selectedLotId = v;
                                touchCtrl.text = TouchX100(
                                  lot.appliedTouchX100,
                                ).format();
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Ownership stays separate: completion debits the customer metal ledger, NOT business Raw Silver stock.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: grossCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Gross Input Weight (g) *',
                        ),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? 'Required' : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: touchCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Touch (per 1000) *',
                        ),
                        validator: (v) {
                          try {
                            TouchX100.parse(v ?? '');
                            return null;
                          } catch (_) {
                            return 'Enter 0 to 1000.';
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (!formKey.currentState!.validate()) return;
                  try {
                    final deviceId = await ref
                        .read(appSettingsRepositoryProvider)
                        .getValue(AppSettingsRepository.keyDeviceId);
                    await ref
                        .read(manufacturingRepositoryProvider)
                        .addInput(
                          businessId: active.business.id,
                          batchId: batch.id,
                          input: AddBatchInputParams(
                            stockItemId: inputSource == 'business'
                                ? selectedStockId
                                : null,
                            fineSilverDepositId: inputSource == 'customer'
                                ? selectedLotId
                                : null,
                            grossWeightMg: WeightMg.parseGrams(
                              grossCtrl.text,
                            ).milligrams,
                            touchX100: TouchX100.parse(touchCtrl.text).value,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                    ref.invalidate(manufacturingBatchDetailProvider(batch.id));
                    ref.invalidate(manufacturingBatchesProvider);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Add Input'),
              ),
            ],
          );
        },
      ),
    );
    grossCtrl.dispose();
    touchCtrl.dispose();
  }

  Future<void> _addOutputDialog(
    BuildContext context,
    WidgetRef ref,
    ProductionBatch batch,
  ) async {
    var type = ProductionOutputType.finishedGoods;
    final qtyCtrl = TextEditingController(text: '0');
    final grossCtrl = TextEditingController();
    final touchCtrl = TextEditingController(text: '925');
    final formKey = GlobalKey<FormState>();

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Record Output / Recoverable Scrap'),
            content: SizedBox(
              width: 420,
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<ProductionOutputType>(
                      isExpanded: true,
                      initialValue: type,
                      decoration: const InputDecoration(
                        labelText: 'Output Type *',
                      ),
                      items: [
                        for (final t in ProductionOutputType.values)
                          DropdownMenuItem(value: t, child: Text(t.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) setDialogState(() => type = v);
                      },
                    ),
                    if (type == ProductionOutputType.finishedGoods) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Quantity Produced (pcs)',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: grossCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Gross Weight (g) *',
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: touchCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Measured Touch (per 1000) *',
                      ),
                      validator: (v) {
                        try {
                          TouchX100.parse(v ?? '');
                          return null;
                        } catch (_) {
                          return 'Enter 0 to 1000.';
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (!formKey.currentState!.validate()) return;
                  final active = await ref.read(activeBusinessProvider.future);
                  if (active == null) return;
                  final deviceId = await ref
                      .read(appSettingsRepositoryProvider)
                      .getValue(AppSettingsRepository.keyDeviceId);
                  await ref
                      .read(manufacturingRepositoryProvider)
                      .addOutput(
                        businessId: active.business.id,
                        batchId: batch.id,
                        output: AddBatchOutputParams(
                          outputType: type,
                          productId: type == ProductionOutputType.finishedGoods
                              ? batch.productId
                              : null,
                          quantity: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                          grossWeightMg: WeightMg.parseGrams(
                            grossCtrl.text,
                          ).milligrams,
                          touchX100: TouchX100.parse(touchCtrl.text).value,
                        ),
                        actorProfileId: active.profile.id,
                        deviceId: deviceId,
                      );
                  ref.invalidate(manufacturingBatchDetailProvider(batch.id));
                  ref.invalidate(manufacturingBatchesProvider);
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                },
                child: const Text('Save Output'),
              ),
            ],
          );
        },
      ),
    );
    qtyCtrl.dispose();
    grossCtrl.dispose();
    touchCtrl.dispose();
  }

  Future<void> _classifyReconciliationDialog(
    BuildContext context,
    WidgetRef ref,
    ProductionBatch batch,
  ) async {
    final lossGrossCtrl = TextEditingController(
      text: WeightMg(
        batch.processLossGrossMg,
      ).formatGrams(trimTrailingZeros: true).replaceAll(' g', ''),
    );
    final lossFineCtrl = TextEditingController(
      text: WeightMg(
        batch.processLossFineMg,
      ).formatGrams(trimTrailingZeros: true).replaceAll(' g', ''),
    );
    final otherGrossCtrl = TextEditingController(
      text: WeightMg(
        batch.otherAdjustmentGrossMg,
      ).formatGrams(trimTrailingZeros: true).replaceAll(' g', ''),
    );
    final otherFineCtrl = TextEditingController(
      text: WeightMg(
        batch.otherAdjustmentFineMg,
      ).formatGrams(trimTrailingZeros: true).replaceAll(' g', ''),
    );
    final reasonCtrl = TextEditingController(
      text: batch.adjustmentReason ?? '',
    );
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Classify Loss / Adjustment'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Unexplained difference right now:\n'
                      'Gross: ${WeightMg(batch.unexplainedGrossDiffMg).formatGrams(trimTrailingZeros: true)} • '
                      'Fine: ${batch.unexplainedFineDiff.formatGrams(trimTrailingZeros: true)}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (error != null) ...[
                      Text(
                        error!,
                        style: const TextStyle(color: AppTheme.dangerColor),
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextFormField(
                      controller: lossGrossCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Confirmed Process Loss Gross (g)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: lossFineCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Confirmed Process Loss Fine (g)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: otherGrossCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Other Adjustment Gross (g)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: otherFineCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Other Adjustment Fine (g)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: reasonCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Reason / Audit Note *',
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Please explain the loss or adjustment.'
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                try {
                  final active = await ref.read(activeBusinessProvider.future);
                  if (active == null) return;
                  final deviceId = await ref
                      .read(appSettingsRepositoryProvider)
                      .getValue(AppSettingsRepository.keyDeviceId);
                  int parseSigned(String raw) {
                    final trimmed = raw.trim();
                    if (trimmed.isEmpty) return 0;
                    if (trimmed.startsWith('-')) {
                      return -WeightMg.parseGrams(
                        trimmed.substring(1),
                      ).milligrams;
                    }
                    return WeightMg.parseGrams(trimmed).milligrams;
                  }

                  await ref
                      .read(manufacturingRepositoryProvider)
                      .updateReconciliation(
                        businessId: active.business.id,
                        batchId: batch.id,
                        classification: ReconciliationClassification(
                          processLossGrossMg: parseSigned(lossGrossCtrl.text),
                          processLossFineMg: parseSigned(lossFineCtrl.text),
                          otherAdjustmentGrossMg: parseSigned(
                            otherGrossCtrl.text,
                          ),
                          otherAdjustmentFineMg: parseSigned(
                            otherFineCtrl.text,
                          ),
                          reason: reasonCtrl.text.trim(),
                        ),
                        actorProfileId: active.profile.id,
                        deviceId: deviceId,
                      );
                  ref.invalidate(manufacturingBatchDetailProvider(batch.id));
                  ref.invalidate(manufacturingBatchesProvider);
                  ref.invalidate(businessAuditLogsProvider);
                  ref.invalidate(pendingOutboxCountProvider);
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                } catch (e) {
                  setDialogState(() => error = '$e');
                }
              },
              child: const Text('Save Classification'),
            ),
          ],
        ),
      ),
    );
    lossGrossCtrl.dispose();
    lossFineCtrl.dispose();
    otherGrossCtrl.dispose();
    otherFineCtrl.dispose();
    reasonCtrl.dispose();
  }

  Future<void> _cancelBatchDialog(
    BuildContext context,
    WidgetRef ref,
    ProductionBatch batch,
  ) async {
    final reasonCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Cancel ${batch.batchNumber}?'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: reasonCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Cancellation Reason *',
              hintText: 'Why is this batch being cancelled?',
            ),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Reason is required.' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep Batch'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.dangerColor,
            ),
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(dialogContext).pop(true);
            },
            child: const Text('Cancel Batch'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed != true) return;

    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final deviceId = await ref
          .read(appSettingsRepositoryProvider)
          .getValue(AppSettingsRepository.keyDeviceId);
      await ref
          .read(manufacturingRepositoryProvider)
          .cancelBatch(
            businessId: active.business.id,
            batchId: batch.id,
            reason: reason,
            actorProfileId: active.profile.id,
            deviceId: deviceId,
          );
      ref.invalidate(manufacturingBatchDetailProvider(batch.id));
      ref.invalidate(manufacturingBatchesProvider);
      ref.invalidate(manufacturingSummaryProvider);
      ref.invalidate(businessAuditLogsProvider);
      ref.invalidate(pendingOutboxCountProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _completeBatch(
    BuildContext context,
    WidgetRef ref,
    ProductionBatch batch,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Complete ${batch.batchNumber}?'),
        content: Text(
          'This will atomically consume raw/scrap inputs and post finished goods & recoverable scrap to Inventory.\n\n'
          'Unexplained fine difference: ${batch.unexplainedFineDiff.formatGrams(trimTrailingZeros: true)}.\n'
          'It will NOT be silently converted into process loss.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Complete Batch'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final deviceId = await ref
          .read(appSettingsRepositoryProvider)
          .getValue(AppSettingsRepository.keyDeviceId);
      await ref
          .read(manufacturingRepositoryProvider)
          .completeBatch(
            businessId: active.business.id,
            batchId: batch.id,
            actorRole: active.role,
            actorProfileId: active.profile.id,
            deviceId: deviceId,
          );
      ref.invalidate(manufacturingBatchDetailProvider(batch.id));
      ref.invalidate(manufacturingBatchesProvider);
      ref.invalidate(manufacturingSummaryProvider);
      ref.invalidate(inventoryBalancesProvider);
      ref.invalidate(fineSilverDepositsProvider);
      ref.invalidate(customerFineSilverDepositsProvider);
      ref.invalidate(customerMetalBalanceProvider);
      ref.invalidate(packableOutputsProvider);
      ref.invalidate(pendingOutboxCountProvider);
      ref.invalidate(businessAuditLogsProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batchAsync = ref.watch(manufacturingBatchDetailProvider(batchId));

    return batchAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorStateView(message: 'Failed to load batch: $e'),
      data: (batch) {
        if (batch == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Batch not found.'),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => context.go('/manufacturing'),
                  child: const Text('Back'),
                ),
              ],
            ),
          );
        }

        final isEditable =
            batch.status == BatchStatus.planned ||
            batch.status == BatchStatus.inProgress;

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
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: () => context.go('/manufacturing'),
                            icon: const Icon(Icons.arrow_back),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                batch.batchNumber,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${batch.productName} • ${batch.status.label}'
                                '${batch.orderNumber != null ? ' • Order ${batch.orderNumber}' : ''}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (isEditable)
                        Wrap(
                          spacing: 8,
                          children: [
                            if (batch.status == BatchStatus.planned)
                              OutlinedButton(
                                onPressed: () async {
                                  final active = await ref.read(
                                    activeBusinessProvider.future,
                                  );
                                  if (active == null) return;
                                  await ref
                                      .read(manufacturingRepositoryProvider)
                                      .startBatch(
                                        businessId: active.business.id,
                                        batchId: batch.id,
                                        actorProfileId: active.profile.id,
                                      );
                                  ref.invalidate(
                                    manufacturingBatchDetailProvider(batch.id),
                                  );
                                  ref.invalidate(manufacturingBatchesProvider);
                                  ref.invalidate(manufacturingSummaryProvider);
                                },
                                child: const Text('Start Batch'),
                              ),
                            OutlinedButton(
                              onPressed: () =>
                                  _cancelBatchDialog(context, ref, batch),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.dangerColor,
                              ),
                              child: const Text('Cancel Batch'),
                            ),
                            FilledButton.icon(
                              onPressed: () =>
                                  _completeBatch(context, ref, batch),
                              icon: const Icon(Icons.check, size: 18),
                              label: const Text('Complete Batch'),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Reconciliation Card
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: batch.unexplainedFineDiffMg != 0
                            ? AppTheme.champagneGold
                            : AppTheme.cardBorder,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Material Reconciliation (Basis: ${batch.reconciliationBasis.label})',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (isEditable)
                                TextButton.icon(
                                  onPressed: () =>
                                      _classifyReconciliationDialog(
                                        context,
                                        ref,
                                        batch,
                                      ),
                                  icon: const Icon(
                                    Icons.balance_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('Classify'),
                                ),
                            ],
                          ),
                          const Divider(height: 20),
                          _RecRow(
                            'Raw / Scrap Input',
                            'Gross: ${batch.totalInputGross.formatGrams(trimTrailingZeros: true)}',
                            'Fine: ${batch.totalInputFine.formatGrams(trimTrailingZeros: true)}',
                          ),
                          _RecRow(
                            'Finished Output',
                            'Gross: ${batch.totalOutputGross.formatGrams(trimTrailingZeros: true)}',
                            'Fine: ${batch.totalOutputFine.formatGrams(trimTrailingZeros: true)}',
                          ),
                          _RecRow(
                            'Recoverable Scrap',
                            'Gross: ${WeightMg(batch.recoverableScrapGrossMg).formatGrams(trimTrailingZeros: true)}',
                            'Fine: ${batch.recoverableScrapFine.formatGrams(trimTrailingZeros: true)}',
                          ),
                          _RecRow(
                            'Confirmed Process Loss',
                            'Gross: ${WeightMg(batch.processLossGrossMg).formatGrams(trimTrailingZeros: true)}',
                            'Fine: ${WeightMg(batch.processLossFineMg).formatGrams(trimTrailingZeros: true)}',
                          ),
                          if (batch.otherAdjustmentGrossMg != 0 ||
                              batch.otherAdjustmentFineMg != 0)
                            _RecRow(
                              'Other Adjustment',
                              'Gross: ${WeightMg(batch.otherAdjustmentGrossMg).formatGrams(trimTrailingZeros: true)}',
                              'Fine: ${WeightMg(batch.otherAdjustmentFineMg).formatGrams(trimTrailingZeros: true)}',
                            ),
                          const Divider(height: 16),
                          _RecRow(
                            'Unexplained Difference',
                            'Gross: ${WeightMg(batch.unexplainedGrossDiffMg).formatGrams(trimTrailingZeros: true)}',
                            'Fine: ${batch.unexplainedFineDiff.formatGrams(trimTrailingZeros: true)}',
                            highlight: batch.unexplainedFineDiffMg != 0,
                          ),
                          if (batch.adjustmentReason != null &&
                              batch.adjustmentReason!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Classification note: ${batch.adjustmentReason}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                          if (batch.cancellationReason != null &&
                              batch.cancellationReason!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Cancelled: ${batch.cancellationReason}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.dangerColor,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Inputs
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Inputs Consumed',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (isEditable)
                                TextButton.icon(
                                  onPressed: () =>
                                      _addInputDialog(context, ref, batch),
                                  icon: const Icon(Icons.add, size: 16),
                                  label: const Text('Add Input'),
                                ),
                            ],
                          ),
                          if (batch.inputs.isEmpty)
                            const Text(
                              'No inputs added yet.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            )
                          else
                            for (final inp in batch.inputs)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text(inp.displayName),
                                subtitle: Text(
                                  'Gross: ${WeightMg(inp.grossWeightMg).formatGrams(trimTrailingZeros: true)} • '
                                  'Touch: ${TouchX100(inp.touchX100).format()} • '
                                  'Fine: ${WeightMg(inp.fineWeightMg).formatGrams(trimTrailingZeros: true)}',
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Outputs
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Outputs & Recoverable Scrap',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (isEditable)
                                TextButton.icon(
                                  onPressed: () =>
                                      _addOutputDialog(context, ref, batch),
                                  icon: const Icon(Icons.add, size: 16),
                                  label: const Text('Add Output'),
                                ),
                            ],
                          ),
                          if (batch.outputs.isEmpty)
                            const Text(
                              'No outputs recorded yet.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            )
                          else
                            for (final out in batch.outputs)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text(
                                  '${out.outputType.label} • ${out.productName}',
                                ),
                                subtitle: Text(
                                  'Qty: ${out.quantity} • '
                                  'Gross: ${WeightMg(out.grossWeightMg).formatGrams(trimTrailingZeros: true)} • '
                                  'Touch: ${TouchX100(out.touchX100).format()} • '
                                  'Fine: ${WeightMg(out.fineWeightMg).formatGrams(trimTrailingZeros: true)}',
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

class _RecRow extends StatelessWidget {
  const _RecRow(
    this.label,
    this.grossText,
    this.fineText, {
    this.highlight = false,
  });

  final String label;
  final String grossText;
  final String fineText;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final color = highlight ? AppTheme.warningColor : AppTheme.textPrimary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ),
          Expanded(
            child: Text(
              grossText,
              style: TextStyle(
                fontSize: 12.5,
                color: highlight ? color : AppTheme.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              fineText,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
