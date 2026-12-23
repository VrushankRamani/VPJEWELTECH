import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../orders/application/order_providers.dart';
import '../../orders/domain/order_models.dart';
import '../../products/application/product_providers.dart';
import '../../products/domain/product_models.dart';
import '../application/manufacturing_providers.dart';
import '../domain/manufacturing_models.dart';

class ManufacturingScreen extends ConsumerStatefulWidget {
  const ManufacturingScreen({super.key});

  @override
  ConsumerState<ManufacturingScreen> createState() =>
      _ManufacturingScreenState();
}

class _ManufacturingScreenState extends ConsumerState<ManufacturingScreen> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  BatchStatus? _statusFilter;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openCreateBatchDialog(BuildContext context) async {
    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final products = await ref
        .read(productRepositoryProvider)
        .listProducts(
          businessId: active.business.id,
          statusFilter: ProductStatusFilter.active,
        );
    if (!context.mounted) return;
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one active product first.')),
      );
      return;
    }

    final orders = await ref
        .read(orderRepositoryProvider)
        .listOrders(
          businessId: active.business.id,
          statusFilter: OrderStatusFilter.confirmed,
        );
    if (!context.mounted) return;

    var selectedProductId = products.first.id;
    String? selectedOrderId;
    var basis = ReconciliationBasis.fineWeight;
    final qtyCtrl = TextEditingController(text: '0');
    final weightCtrl = TextEditingController();
    final touchCtrl = TextEditingController(
      text: products.first.defaultTouchX100 == null
          ? ''
          : TouchX100(products.first.defaultTouchX100!).format(),
    );
    final responsibleCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Create Manufacturing Batch'),
            content: SizedBox(
              width: 460,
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
                      DropdownButtonFormField<String?>(
                        isExpanded: true,
                        initialValue: selectedOrderId,
                        decoration: const InputDecoration(
                          labelText: 'Linked Confirmed Order (optional)',
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('None (Stock Manufacturing)'),
                          ),
                          for (final o in orders)
                            DropdownMenuItem<String?>(
                              value: o.id,
                              child: Text(
                                '${o.orderNumber} • ${o.customerName}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) =>
                            setDialogState(() => selectedOrderId = v),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: selectedProductId,
                        decoration: const InputDecoration(
                          labelText: 'Target Product *',
                        ),
                        items: [
                          for (final p in products)
                            DropdownMenuItem(
                              value: p.id,
                              child: Text(
                                '${p.name} (${p.sku})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setDialogState(() => selectedProductId = v);
                          }
                        },
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<ReconciliationBasis>(
                        isExpanded: true,
                        initialValue: basis,
                        decoration: const InputDecoration(
                          labelText: 'Reconciliation Basis *',
                        ),
                        items: [
                          for (final b in ReconciliationBasis.values)
                            DropdownMenuItem(value: b, child: Text(b.label)),
                        ],
                        onChanged: (v) {
                          if (v != null) setDialogState(() => basis = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Planned Quantity (pcs)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: weightCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Planned Gross Weight (g)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: touchCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Planned Touch (per 1000)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: responsibleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Responsible Person / Karigar',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: notesCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(labelText: 'Notes'),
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
                    final batch = await ref
                        .read(manufacturingRepositoryProvider)
                        .createBatch(
                          businessId: active.business.id,
                          deviceCode: active.device?.deviceCode ?? 'W1',
                          includeFiscalYear:
                              active.settings.invoiceNumberIncludeFy,
                          input: CreateBatchInput(
                            orderId: selectedOrderId,
                            productId: selectedProductId,
                            plannedQty: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                            plannedGrossWeightMg: weightCtrl.text.trim().isEmpty
                                ? 0
                                : WeightMg.parseGrams(
                                    weightCtrl.text,
                                  ).milligrams,
                            plannedTouchX100: touchCtrl.text.trim().isEmpty
                                ? null
                                : TouchX100.parse(touchCtrl.text).value,
                            reconciliationBasis: basis,
                            responsiblePerson: responsibleCtrl.text,
                            notes: notesCtrl.text,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                    ref.invalidate(manufacturingSummaryProvider);
                    ref.invalidate(manufacturingBatchesProvider);
                    ref.invalidate(pendingOutboxCountProvider);
                    ref.invalidate(businessAuditLogsProvider);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                      context.push('/manufacturing/${batch.id}');
                    }
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Create Batch'),
              ),
            ],
          );
        },
      ),
    );
    qtyCtrl.dispose();
    weightCtrl.dispose();
    touchCtrl.dispose();
    responsibleCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summary = ref.watch(manufacturingSummaryProvider).value;
    final query = (searchQuery: _searchQuery, statusFilter: _statusFilter);
    final batchesAsync = ref.watch(manufacturingBatchesProvider(query));
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _KpiTile('Total Batches', '${summary?.totalBatches ?? 0}'),
              _KpiTile('In Progress', '${summary?.inProgressBatches ?? 0}'),
              _KpiTile('Completed', '${summary?.completedBatches ?? 0}'),
              _KpiTile(
                'Raw Fine Used',
                WeightMg(
                  summary?.totalRawConsumedFineMg ?? 0,
                ).formatGrams(trimTrailingZeros: true),
              ),
              _KpiTile(
                'Finished Wt',
                WeightMg(
                  summary?.totalFinishedGrossMg ?? 0,
                ).formatGrams(trimTrailingZeros: true),
              ),
              _KpiTile(
                'Scrap Fine',
                WeightMg(
                  summary?.totalRecoverableScrapFineMg ?? 0,
                ).formatGrams(trimTrailingZeros: true),
              ),
            ],
          ),
          const SizedBox(height: 14),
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
                    hintText: 'Search batch #, product, or order #...',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<BatchStatus?>(
                  isExpanded: true,
                  initialValue: _statusFilter,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    const DropdownMenuItem<BatchStatus?>(
                      value: null,
                      child: Text('All Statuses'),
                    ),
                    for (final s in BatchStatus.values)
                      DropdownMenuItem<BatchStatus?>(
                        value: s,
                        child: Text(s.label),
                      ),
                  ],
                  onChanged: (v) => setState(() => _statusFilter = v),
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openCreateBatchDialog(context),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Batch'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: batchesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorStateView(message: 'Could not load batches: $e'),
              data: (batches) {
                if (batches.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.precision_manufacturing_outlined,
                              size: 44,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'No manufacturing batches yet',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Create a batch for a confirmed order or general stock production.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () => _openCreateBatchDialog(context),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Create Batch'),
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
                          showCheckboxColumn: false,
                          columns: const [
                            DataColumn(label: Text('Batch #')),
                            DataColumn(label: Text('Product')),
                            DataColumn(label: Text('Order')),
                            DataColumn(
                              label: Text('Input Fine'),
                              numeric: true,
                            ),
                            DataColumn(label: Text('Output Wt'), numeric: true),
                            DataColumn(
                              label: Text('Unexplained Fine'),
                              numeric: true,
                            ),
                            DataColumn(label: Text('Status')),
                          ],
                          rows: [
                            for (final b in batches)
                              DataRow(
                                onSelectChanged: (_) =>
                                    context.push('/manufacturing/${b.id}'),
                                cells: [
                                  DataCell(
                                    Text(
                                      b.batchNumber,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(b.productName)),
                                  DataCell(Text(b.orderNumber ?? 'Stock')),
                                  DataCell(
                                    Text(
                                      b.totalInputFine.formatGrams(
                                        trimTrailingZeros: true,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      b.totalOutputGross.formatGrams(
                                        trimTrailingZeros: true,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      b.unexplainedFineDiff.formatGrams(
                                        trimTrailingZeros: true,
                                      ),
                                      style: TextStyle(
                                        color: b.unexplainedFineDiffMg != 0
                                            ? AppTheme.warningColor
                                            : AppTheme.textSecondary,
                                        fontWeight: b.unexplainedFineDiffMg != 0
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(b.status.label)),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: batches.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final b = batches[i];
                    return Card(
                      child: ListTile(
                        onTap: () => context.push('/manufacturing/${b.id}'),
                        title: Text(
                          '${b.batchNumber} • ${b.productName}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${b.status.label} • Input Fine: ${b.totalInputFine.formatGrams(trimTrailingZeros: true)} • '
                          'Output: ${b.totalOutputGross.formatGrams(trimTrailingZeros: true)}',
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

class _KpiTile extends StatelessWidget {
  const _KpiTile(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.navy,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
