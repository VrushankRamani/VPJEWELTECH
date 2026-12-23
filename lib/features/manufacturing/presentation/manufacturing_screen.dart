import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/manufacturing.dart';
import '../../business_setup/application/business_providers.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../orders/application/order_providers.dart';
import '../../products/application/product_providers.dart';
import '../application/manufacturing_providers.dart';
import '../data/sqlite_manufacturing_repository.dart';

class ManufacturingScreen extends ConsumerStatefulWidget {
  const ManufacturingScreen({super.key});

  @override
  ConsumerState<ManufacturingScreen> createState() =>
      _ManufacturingScreenState();
}

class _ManufacturingScreenState extends ConsumerState<ManufacturingScreen> {
  Future<void> _showBatchDialog() async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    final orders = await ref
        .read(orderRepositoryProvider)
        .listOrders(businessId: businessId);
    final products = await ref
        .read(productRepositoryProvider)
        .listProducts(businessId: businessId, isActive: true);
    if (!mounted) return;

    final formKey = GlobalKey<FormState>();
    String? selectedOrderId;
    String? selectedProductId = products.isEmpty ? null : products.first.id;
    var inputType = InputMaterialType.rawSilver;
    var completeNow = true;

    final inputWtCtrl = TextEditingController();
    final inputTouchCtrl = TextEditingController(text: '999');
    final outputWtCtrl = TextEditingController();
    final outputQtyCtrl = TextEditingController(text: '0');
    final scrapWtCtrl = TextEditingController(text: '0');
    final lossWtCtrl = TextEditingController(text: '0');
    final adjWtCtrl = TextEditingController(text: '0');
    final personCtrl = TextEditingController();
    final overrideCtrl = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          int parseMg(TextEditingController c) {
            try {
              final raw = c.text.trim();
              if (raw.isEmpty) return 0;
              return Weight.fromGramsString(raw).milligrams;
            } catch (_) {
              return 0;
            }
          }

          final recon = BatchReconciliation(
            totalInputMg: parseMg(inputWtCtrl),
            finishedAndWipOutputMg: parseMg(outputWtCtrl),
            recoverableScrapMg: parseMg(scrapWtCtrl),
            processLossMg: parseMg(lossWtCtrl),
            otherAdjustmentMg: parseMg(adjWtCtrl),
          );

          return AlertDialog(
            title: const Text('Record Karkhana Production Batch'),
            content: SizedBox(
              width: 640,
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String?>(
                        initialValue: selectedOrderId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Linked Customer Order (optional)',
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: null,
                            child: Text('General stock batch'),
                          ),
                          for (final o in orders)
                            DropdownMenuItem(
                              value: o.id,
                              child: Text(
                                '${o.orderNumber} — ${o.customerName ?? ''}',
                              ),
                            ),
                        ],
                        onChanged: (v) =>
                            setDialogState(() => selectedOrderId = v),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: 190,
                            child: DropdownButtonFormField<InputMaterialType>(
                              initialValue: inputType,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Input Material',
                              ),
                              items: [
                                for (final t in InputMaterialType.values)
                                  DropdownMenuItem(
                                    value: t,
                                    child: Text(t.label),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setDialogState(() => inputType = v);
                                }
                              },
                            ),
                          ),
                          SizedBox(
                            width: 185,
                            child: TextFormField(
                              controller: inputWtCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Input Weight (g) *',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) {
                                final req = AppValidators.requiredText(
                                  v,
                                  fieldName: 'Input weight',
                                );
                                if (req != null) return req;
                                return AppValidators.optionalNonNegativeAmount(
                                  v,
                                  fieldName: 'Input weight',
                                );
                              },
                            ),
                          ),
                          SizedBox(
                            width: 185,
                            child: TextFormField(
                              controller: inputTouchCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Input Touch',
                              ),
                              validator: AppValidators.optionalTouchPerThousand,
                            ),
                          ),
                          if (products.isNotEmpty)
                            SizedBox(
                              width: 280,
                              child: DropdownButtonFormField<String?>(
                                initialValue: selectedProductId,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Finished Product',
                                ),
                                items: [
                                  for (final p in products)
                                    DropdownMenuItem(
                                      value: p.id,
                                      child: Text(p.name),
                                    ),
                                ],
                                onChanged: (v) =>
                                    setDialogState(() => selectedProductId = v),
                              ),
                            ),
                          SizedBox(
                            width: 150,
                            child: TextFormField(
                              controller: outputQtyCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Qty Produced',
                              ),
                              keyboardType: TextInputType.number,
                              validator: (v) => AppValidators.nonNegativeInt(
                                v,
                                fieldName: 'Qty',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 170,
                            child: TextFormField(
                              controller: outputWtCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Finished Output (g)',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) =>
                                  AppValidators.optionalNonNegativeAmount(
                                    v,
                                    fieldName: 'Output',
                                  ),
                            ),
                          ),
                          SizedBox(
                            width: 180,
                            child: TextFormField(
                              controller: scrapWtCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Recoverable Scrap (g)',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) =>
                                  AppValidators.optionalNonNegativeAmount(
                                    v,
                                    fieldName: 'Scrap',
                                  ),
                            ),
                          ),
                          SizedBox(
                            width: 180,
                            child: TextFormField(
                              controller: lossWtCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Process Loss (g)',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) =>
                                  AppValidators.optionalNonNegativeAmount(
                                    v,
                                    fieldName: 'Process loss',
                                  ),
                            ),
                          ),
                          SizedBox(
                            width: 180,
                            child: TextFormField(
                              controller: adjWtCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Other Adjustment (g)',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) =>
                                  AppValidators.optionalSignedAmount(
                                    v,
                                    fieldName: 'Adjustment',
                                  ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      // Transparent Material Reconciliation Preview
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: recon.isBalanced
                              ? AppTheme.success.withValues(alpha: 0.08)
                              : AppTheme.warning.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: recon.isBalanced
                                ? AppTheme.success.withValues(alpha: 0.3)
                                : AppTheme.warning.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          'Material Reconciliation:\n'
                          'Input: ${AppFormatters.weightGrams(Weight.fromMilligrams(recon.totalInputMg))}  =  '
                          'Output: ${AppFormatters.weightGrams(Weight.fromMilligrams(recon.finishedAndWipOutputMg))} + '
                          'Scrap: ${AppFormatters.weightGrams(Weight.fromMilligrams(recon.recoverableScrapMg))} + '
                          'Loss: ${AppFormatters.weightGrams(Weight.fromMilligrams(recon.processLossMg))} + '
                          'Adj: ${AppFormatters.weightGrams(Weight.fromMilligrams(recon.otherAdjustmentMg))}\n'
                          'Unexplained difference: ${AppFormatters.weightGrams(Weight.fromMilligrams(recon.unexplainedDiffMg))}'
                          '${recon.isBalanced ? '' : ' (will NOT be auto-posted)'}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: personCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Responsible Person / Karigar (optional)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Complete immediately & post stock movements',
                        ),
                        value: completeNow,
                        onChanged: (v) => setDialogState(() => completeNow = v),
                      ),
                      if (completeNow)
                        TextFormField(
                          controller: overrideCtrl,
                          decoration: const InputDecoration(
                            labelText:
                                'Negative Stock Override Reason (only if permitted in Settings)',
                          ),
                        ),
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
                    final inputMg = Weight.fromGramsString(
                      inputWtCtrl.text,
                    ).milligrams;
                    final inputTouch = inputTouchCtrl.text.trim().isEmpty
                        ? null
                        : Touch.fromPerThousandString(
                            inputTouchCtrl.text,
                          ).scaled;

                    final outputs = <BatchOutputLine>[];
                    final finishedMg = parseMg(outputWtCtrl);
                    if (finishedMg > 0) {
                      String? linkedOrderItemId;
                      if (selectedOrderId != null &&
                          selectedProductId != null) {
                        final order = await ref
                            .read(orderRepositoryProvider)
                            .getOrderById(
                              businessId: businessId,
                              orderId: selectedOrderId!,
                            );
                        for (final item in order?.items ?? const []) {
                          if (item.productId == selectedProductId) {
                            linkedOrderItemId = item.id;
                            break;
                          }
                        }
                      }
                      outputs.add(
                        BatchOutputLine(
                          outputType: OutputMaterialType.finishedGoods,
                          orderItemId: linkedOrderItemId,
                          productId: selectedProductId,
                          quantity:
                              int.tryParse(outputQtyCtrl.text.trim()) ?? 0,
                          grossWeightMg: finishedMg,
                          touchScaled: inputTouch,
                        ),
                      );
                    }
                    final scrapMg = parseMg(scrapWtCtrl);
                    if (scrapMg > 0) {
                      outputs.add(
                        BatchOutputLine(
                          outputType: OutputMaterialType.recoverableScrap,
                          grossWeightMg: scrapMg,
                          touchScaled: inputTouch,
                        ),
                      );
                    }

                    final today = DateTime.now()
                        .toUtc()
                        .toIso8601String()
                        .substring(0, 10);
                    await ref
                        .read(manufacturingRepositoryProvider)
                        .createBatch(
                          CreateBatchInput(
                            businessId: businessId,
                            orderId: selectedOrderId,
                            productionDate: today,
                            responsiblePerson: personCtrl.text,
                            inputs: [
                              BatchInputLine(
                                materialType: inputType,
                                grossWeightMg: inputMg,
                                touchScaled: inputTouch,
                              ),
                            ],
                            outputs: outputs,
                            processLossMg: parseMg(lossWtCtrl),
                            otherAdjustmentMg: parseMg(adjWtCtrl),
                            completeImmediately: completeNow,
                            negativeStockOverrideReason: overrideCtrl.text,
                          ),
                          actorProfileId: owner?.id,
                        );

                    ref.invalidate(productionBatchesProvider);
                    ref.invalidate(stockSummaryProvider);
                    ref.invalidate(finishedStockByProductProvider);
                    ref.invalidate(stockMovementsProvider);
                    ref.invalidate(ordersListProvider);
                    ref.invalidate(syncHealthProvider);
                    ref.invalidate(auditLogCountProvider);
                    if (!dialogCtx.mounted) return;
                    Navigator.of(dialogCtx).pop();
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Save Batch'),
              ),
            ],
          );
        },
      ),
    );

    for (final c in [
      inputWtCtrl,
      inputTouchCtrl,
      outputWtCtrl,
      outputQtyCtrl,
      scrapWtCtrl,
      lossWtCtrl,
      adjWtCtrl,
      personCtrl,
      overrideCtrl,
    ]) {
      c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final batchesAsync = ref.watch(productionBatchesProvider);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Karkhana Production Batches',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              FilledButton.icon(
                onPressed: _showBatchDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Production Batch'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: batchesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error loading batches: $e')),
              data: (batches) {
                if (batches.isEmpty) {
                  return const Center(
                    child: Text('No production batches recorded yet.'),
                  );
                }
                return ListView.separated(
                  itemCount: batches.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final b = batches[idx];
                    final r = b.reconciliation;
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
                                    '${b.batchNumber}'
                                    '${b.orderNumber == null ? '' : '  •  Order: ${b.orderNumber}'}',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Chip(label: Text(b.status.label)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Input: ${AppFormatters.weightGrams(Weight.fromMilligrams(r.totalInputMg))}  |  '
                              'Output: ${AppFormatters.weightGrams(Weight.fromMilligrams(r.finishedAndWipOutputMg))}  |  '
                              'Scrap: ${AppFormatters.weightGrams(Weight.fromMilligrams(r.recoverableScrapMg))}  |  '
                              'Loss: ${AppFormatters.weightGrams(Weight.fromMilligrams(r.processLossMg))}  |  '
                              'Unexplained: ${AppFormatters.weightGrams(Weight.fromMilligrams(r.unexplainedDiffMg))}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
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
