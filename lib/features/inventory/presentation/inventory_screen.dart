import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/inventory_providers.dart';
import '../domain/inventory_models.dart';

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  StockBucket? _bucketFilter;
  bool _onlyLowStock = false;
  bool _onlyOutOfStock = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  InventoryQuery get _query => (
    bucketFilter: _bucketFilter,
    searchQuery: _searchQuery,
    onlyLowStock: _onlyLowStock,
    onlyOutOfStock: _onlyOutOfStock,
  );

  Future<void> _openCreateItemDialog(BuildContext context) async {
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final touchCtrl = TextEditingController(text: '999');
    final grossCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '0');
    final thresholdCtrl = TextEditingController();
    var bucket = StockBucket.rawSilver;
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Add Stock Item / Opening Stock'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (error != null) ...[
                        Text(
                          error!,
                          style: const TextStyle(color: AppTheme.dangerColor),
                        ),
                        const SizedBox(height: 8),
                      ],
                      DropdownButtonFormField<StockBucket>(
                        isExpanded: true,
                        initialValue: bucket,
                        decoration: const InputDecoration(
                          labelText: 'Inventory Bucket *',
                        ),
                        items: [
                          for (final b in StockBucket.values)
                            DropdownMenuItem(value: b, child: Text(b.label)),
                        ],
                        onChanged: (v) {
                          if (v != null) setDialogState(() => bucket = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: codeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Item Code *',
                          hintText: 'e.g. RAW-999-BAR',
                        ),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? 'Required' : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Material / Item Name *',
                          hintText: 'e.g. Pure Silver Bar 999',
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
                          labelText: 'Touch (per 1000)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: grossCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Opening Gross Weight (g)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Opening Quantity (pcs)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: thresholdCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Low-Stock Alert Threshold (g, optional)',
                        ),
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
                    final active = await ref.read(
                      activeBusinessProvider.future,
                    );
                    if (active == null) return;
                    final deviceId = await ref
                        .read(appSettingsRepositoryProvider)
                        .getValue(AppSettingsRepository.keyDeviceId);
                    await ref
                        .read(inventoryRepositoryProvider)
                        .createStockItem(
                          businessId: active.business.id,
                          input: CreateStockItemInput(
                            stockBucket: bucket,
                            itemCode: codeCtrl.text,
                            itemName: nameCtrl.text,
                            defaultTouchX100: touchCtrl.text.trim().isEmpty
                                ? null
                                : TouchX100.parse(touchCtrl.text).value,
                            openingGrossWeightMg: grossCtrl.text.trim().isEmpty
                                ? 0
                                : WeightMg.parseGrams(
                                    grossCtrl.text,
                                  ).milligrams,
                            openingQty: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                            lowStockThresholdMg:
                                thresholdCtrl.text.trim().isEmpty
                                ? null
                                : WeightMg.parseGrams(
                                    thresholdCtrl.text,
                                  ).milligrams,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                    ref.invalidate(inventoryBalancesProvider);
                    ref.invalidate(pendingOutboxCountProvider);
                    ref.invalidate(businessAuditLogsProvider);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  } catch (e) {
                    setDialogState(() {
                      error = e.toString().replaceFirst(
                        'Invalid argument(s): ',
                        '',
                      );
                    });
                  }
                },
                child: const Text('Save Item'),
              ),
            ],
          );
        },
      ),
    );
    codeCtrl.dispose();
    nameCtrl.dispose();
    touchCtrl.dispose();
    grossCtrl.dispose();
    qtyCtrl.dispose();
    thresholdCtrl.dispose();
  }

  Future<void> _openAdjustDialog(
    BuildContext context,
    StockItemBalance item,
  ) async {
    final grossCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '0');
    final reasonCtrl = TextEditingController();
    final overrideCtrl = TextEditingController();
    var movementType = StockMovementType.stockReceived;
    var isOutward = false;
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: Text('Adjust Stock: ${item.itemName}'),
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
                        'Available: ${item.availableGross.formatGrams(trimTrailingZeros: true)} '
                        '(${item.availableFine.formatGrams(trimTrailingZeros: true)} fine) • Qty: ${item.availableQty}',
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
                      DropdownButtonFormField<StockMovementType>(
                        isExpanded: true,
                        initialValue: movementType,
                        decoration: const InputDecoration(
                          labelText: 'Movement Type',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: StockMovementType.stockReceived,
                            child: Text('Stock Received (+)'),
                          ),
                          DropdownMenuItem(
                            value: StockMovementType.stockAdjustment,
                            child: Text('Manual Adjustment (+/-)'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setDialogState(() {
                              movementType = v;
                              if (v == StockMovementType.stockReceived) {
                                isOutward = false;
                              }
                            });
                          }
                        },
                      ),
                      if (movementType == StockMovementType.stockAdjustment)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Reduce Stock (-)'),
                          value: isOutward,
                          onChanged: (v) => setDialogState(() => isOutward = v),
                        ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: grossCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Gross Weight Change (g)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Quantity Change (pcs)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: reasonCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Reason *',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Reason is required.'
                            : null,
                      ),
                      if (isOutward) ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: overrideCtrl,
                          decoration: const InputDecoration(
                            labelText:
                                'Owner Override Reason (if going negative)',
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
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (!formKey.currentState!.validate()) return;
                  try {
                    final active = await ref.read(
                      activeBusinessProvider.future,
                    );
                    if (active == null) return;
                    final rawMg = grossCtrl.text.trim().isEmpty
                        ? 0
                        : WeightMg.parseGrams(grossCtrl.text).milligrams;
                    final rawQty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                    final sign = isOutward ? -1 : 1;
                    final deviceId = await ref
                        .read(appSettingsRepositoryProvider)
                        .getValue(AppSettingsRepository.keyDeviceId);
                    await ref
                        .read(inventoryRepositoryProvider)
                        .recordMovement(
                          businessId: active.business.id,
                          actorRole: active.role,
                          input: StockAdjustmentInput(
                            stockItemId: item.id,
                            movementType: movementType,
                            quantityDelta: rawQty * sign,
                            grossWeightDeltaMg: rawMg * sign,
                            reason: reasonCtrl.text,
                            allowOwnerNegativeOverride: overrideCtrl.text
                                .trim()
                                .isNotEmpty,
                            overrideReason: overrideCtrl.text,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                    ref.invalidate(inventoryBalancesProvider);
                    ref.invalidate(stockMovementsProvider(item.id));
                    ref.invalidate(pendingOutboxCountProvider);
                    ref.invalidate(businessAuditLogsProvider);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Post Movement'),
              ),
            ],
          );
        },
      ),
    );
    grossCtrl.dispose();
    qtyCtrl.dispose();
    reasonCtrl.dispose();
    overrideCtrl.dispose();
  }

  Future<void> _openMovementHistory(
    BuildContext context,
    StockItemBalance item,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Stock History • ${item.itemName}'),
        content: SizedBox(
          width: 620,
          height: 360,
          child: Consumer(
            builder: (context, ref, _) {
              final movementsAsync = ref.watch(stockMovementsProvider(item.id));
              return movementsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Text('Error: $e'),
                data: (movements) {
                  if (movements.isEmpty) {
                    return const Center(child: Text('No stock movements yet.'));
                  }
                  return ListView.separated(
                    itemCount: movements.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final m = movements[i];
                      final isIn =
                          m.grossWeightDeltaMg >= 0 && m.quantityDelta >= 0;
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          isIn
                              ? Icons.arrow_downward_rounded
                              : Icons.arrow_upward_rounded,
                          color: isIn
                              ? AppTheme.successColor
                              : AppTheme.warningColor,
                          size: 18,
                        ),
                        title: Text(
                          '${m.movementType.label} • '
                          '${WeightMg(m.grossWeightDeltaMg).formatGrams(trimTrailingZeros: true)} '
                          '(Fine: ${WeightMg(m.fineWeightDeltaMg).formatGrams(trimTrailingZeros: true)})',
                        ),
                        subtitle: Text(
                          '${m.movementDate.split('T').first} • ${m.reason ?? m.sourceType}',
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final balancesAsync = ref.watch(inventoryBalancesProvider(_query));
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isWide ? 280 : double.infinity,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: const InputDecoration(
                    hintText: 'Search stock item or code...',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              SizedBox(
                width: 190,
                child: DropdownButtonFormField<StockBucket?>(
                  isExpanded: true,
                  initialValue: _bucketFilter,
                  decoration: const InputDecoration(labelText: 'Bucket'),
                  items: [
                    const DropdownMenuItem<StockBucket?>(
                      value: null,
                      child: Text('All Buckets'),
                    ),
                    for (final b in StockBucket.values)
                      DropdownMenuItem<StockBucket?>(
                        value: b,
                        child: Text(b.label),
                      ),
                  ],
                  onChanged: (v) => setState(() => _bucketFilter = v),
                ),
              ),
              FilterChip(
                label: const Text('Low Stock'),
                selected: _onlyLowStock,
                onSelected: (v) => setState(() => _onlyLowStock = v),
              ),
              FilterChip(
                label: const Text('Out of Stock'),
                selected: _onlyOutOfStock,
                onSelected: (v) => setState(() => _onlyOutOfStock = v),
              ),
              FilledButton.icon(
                onPressed: () => _openCreateItemDialog(context),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Stock Item'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: balancesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorStateView(
                message: 'Could not load inventory: $err',
                onRetry: () =>
                    ref.invalidate(inventoryBalancesProvider(_query)),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.inventory_2_outlined,
                              size: 44,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'No stock items recorded',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Add raw silver opening stock before completing manufacturing batches. Balances are always computed from append-only movements.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () => _openCreateItemDialog(context),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Add Stock Item'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                if (isWide) {
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text('Code')),
                            DataColumn(label: Text('Material / Product')),
                            DataColumn(label: Text('Bucket')),
                            DataColumn(label: Text('Gross Wt'), numeric: true),
                            DataColumn(label: Text('Fine Wt'), numeric: true),
                            DataColumn(label: Text('Qty'), numeric: true),
                            DataColumn(label: Text('Actions')),
                          ],
                          rows: [
                            for (final item in items)
                              DataRow(
                                cells: [
                                  DataCell(Text(item.itemCode)),
                                  DataCell(
                                    Text(
                                      item.itemName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(item.stockBucket.label)),
                                  DataCell(
                                    Text(
                                      item.availableGross.formatGrams(
                                        trimTrailingZeros: true,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      item.availableFine.formatGrams(
                                        trimTrailingZeros: true,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text('${item.availableQty}')),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TextButton(
                                          onPressed: () =>
                                              _openAdjustDialog(context, item),
                                          child: const Text('Adjust'),
                                        ),
                                        TextButton(
                                          onPressed: () => _openMovementHistory(
                                            context,
                                            item,
                                          ),
                                          child: const Text('History'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final item = items[i];
                    return Card(
                      child: ListTile(
                        title: Text(
                          item.itemName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${item.stockBucket.label} • '
                          'Gross: ${item.availableGross.formatGrams(trimTrailingZeros: true)} • '
                          'Fine: ${item.availableFine.formatGrams(trimTrailingZeros: true)} • '
                          'Qty: ${item.availableQty}',
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'adjust') _openAdjustDialog(context, item);
                            if (v == 'history') {
                              _openMovementHistory(context, item);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'adjust',
                              child: Text('Adjust'),
                            ),
                            PopupMenuItem(
                              value: 'history',
                              child: Text('History'),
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
