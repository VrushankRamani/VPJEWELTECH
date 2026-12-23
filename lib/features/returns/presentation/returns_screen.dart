import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../billing/application/billing_providers.dart';
import '../../billing/domain/billing_models.dart';
import '../../inventory/application/inventory_providers.dart';
import '../application/return_providers.dart';
import '../domain/return_models.dart';

class ReturnsScreen extends ConsumerStatefulWidget {
  const ReturnsScreen({super.key});

  @override
  ConsumerState<ReturnsScreen> createState() => _ReturnsScreenState();
}

class _ReturnsScreenState extends ConsumerState<ReturnsScreen> {
  ReturnStatus? _statusFilter;

  Future<void> _openCreateReturnDialog(BuildContext context) async {
    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final allInvoices = await ref
        .read(billingRepositoryProvider)
        .listInvoices(businessId: active.business.id);
    final eligible = allInvoices
        .where((i) => i.status.isFinal && i.status != InvoiceStatus.cancelled)
        .toList();
    if (!context.mounted) return;
    if (eligible.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No finalized invoices available for sales return.'),
        ),
      );
      return;
    }

    var selectedInvoiceId = eligible.first.id;
    var lines = <ReturnableInvoiceLine>[];
    final qtyCtrls = <String, TextEditingController>{};
    final wtCtrls = <String, TextEditingController>{};
    final selected = <String, bool>{};
    final reasonCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String? error;
    var initialized = false;

    Future<void> loadLines(
      String invId,
      void Function(void Function()) setDialogState,
    ) async {
      final fetched = await ref
          .read(returnRepositoryProvider)
          .getReturnableLines(businessId: active.business.id, invoiceId: invId);
      for (final c in qtyCtrls.values) {
        c.dispose();
      }
      for (final c in wtCtrls.values) {
        c.dispose();
      }
      qtyCtrls.clear();
      wtCtrls.clear();
      selected.clear();
      for (final l in fetched.where((x) => x.canReturn)) {
        selected[l.invoiceItemId] = true;
        qtyCtrls[l.invoiceItemId] = TextEditingController(
          text: '${l.remainingQty}',
        );
        wtCtrls[l.invoiceItemId] = TextEditingController(
          text: WeightMg(
            l.remainingWeightMg,
          ).formatGrams(trimTrailingZeros: true).replaceAll(' g', ''),
        );
      }
      setDialogState(() => lines = fetched.where((x) => x.canReturn).toList());
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!initialized) {
            initialized = true;
            Future.microtask(
              () => loadLines(selectedInvoiceId, setDialogState),
            );
          }
          return AlertDialog(
            title: const Text('Create Sales Return'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Note: Creating a return does NOT add stock or issue a credit note automatically. '
                      'Stock updates only after Inspection confirmation.',
                      style: TextStyle(
                        fontSize: 12,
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
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: selectedInvoiceId,
                      decoration: const InputDecoration(
                        labelText: 'Finalized Invoice *',
                      ),
                      items: [
                        for (final inv in eligible)
                          DropdownMenuItem(
                            value: inv.id,
                            child: Text(
                              '${inv.invoiceNumber} • ${inv.customerNameSnapshot}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setDialogState(() => selectedInvoiceId = v);
                          loadLines(v, setDialogState);
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: reasonCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Customer Reason *',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Internal Notes',
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (lines.isEmpty)
                      const Text(
                        'No remaining returnable items on this invoice.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      )
                    else
                      for (final l in lines)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                value: selected[l.invoiceItemId] ?? false,
                                onChanged: (v) => setDialogState(
                                  () => selected[l.invoiceItemId] = v ?? false,
                                ),
                                title: Text(
                                  '${l.productName} (${l.sku})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  'Returnable: ${l.remainingQty} pcs • '
                                  '${WeightMg(l.remainingWeightMg).formatGrams(trimTrailingZeros: true)}',
                                ),
                              ),
                              if (selected[l.invoiceItemId] ?? false)
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: qtyCtrls[l.invoiceItemId],
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Return Qty',
                                          isDense: true,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextField(
                                        controller: wtCtrls[l.invoiceItemId],
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        decoration: const InputDecoration(
                                          labelText: 'Return Wt (g)',
                                          isDense: true,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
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
                  try {
                    final inputLines = <CreateReturnLineInput>[];
                    for (final l in lines) {
                      if (!(selected[l.invoiceItemId] ?? false)) continue;
                      final qty =
                          int.tryParse(
                            qtyCtrls[l.invoiceItemId]!.text.trim(),
                          ) ??
                          0;
                      final wtRaw = wtCtrls[l.invoiceItemId]!.text.trim();
                      final wtMg = wtRaw.isEmpty
                          ? 0
                          : WeightMg.parseGrams(wtRaw).milligrams;
                      inputLines.add(
                        CreateReturnLineInput(
                          invoiceItemId: l.invoiceItemId,
                          returnedQty: qty,
                          returnedGrossWeightMg: wtMg,
                          touchX100: l.touchX100,
                        ),
                      );
                    }
                    final deviceId = await ref
                        .read(appSettingsRepositoryProvider)
                        .getValue(AppSettingsRepository.keyDeviceId);
                    await ref
                        .read(returnRepositoryProvider)
                        .createReturn(
                          businessId: active.business.id,
                          deviceCode: active.device?.deviceCode ?? 'W1',
                          includeFiscalYear:
                              active.settings.invoiceNumberIncludeFy,
                          input: CreateReturnInput(
                            invoiceId: selectedInvoiceId,
                            returnDate: DateTime.now().toUtc(),
                            customerReason: reasonCtrl.text,
                            internalNotes: notesCtrl.text,
                            lines: inputLines,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                    ref.invalidate(salesReturnsListProvider);
                    ref.invalidate(invoiceReturnsProvider);
                    ref.invalidate(pendingOutboxCountProvider);
                    ref.invalidate(businessAuditLogsProvider);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Save Return'),
              ),
            ],
          );
        },
      ),
    );
    reasonCtrl.dispose();
    notesCtrl.dispose();
    for (final c in qtyCtrls.values) {
      c.dispose();
    }
    for (final c in wtCtrls.values) {
      c.dispose();
    }
  }

  Future<void> _openInspectDialog(
    BuildContext context,
    SalesReturnRecord ret,
    SalesReturnItemRecord item,
  ) async {
    var outcome = ReturnOutcome.restock;
    final qtyCtrl = TextEditingController(text: '${item.returnedQty}');
    final wtCtrl = TextEditingController(
      text: item.returnedWeight
          .formatGrams(trimTrailingZeros: true)
          .replaceAll(' g', ''),
    );
    final touchCtrl = TextEditingController(
      text: item.touchX100 == null
          ? '925'
          : TouchX100(item.touchX100!).format(),
    );
    final reasonCtrl = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Inspect ${item.productName}'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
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
                  DropdownButtonFormField<ReturnOutcome>(
                    isExpanded: true,
                    initialValue: outcome,
                    decoration: const InputDecoration(labelText: 'Decision *'),
                    items: [
                      for (final o in ReturnOutcome.values)
                        if (o != ReturnOutcome.pending)
                          DropdownMenuItem(value: o, child: Text(o.label)),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => outcome = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Inspected Qty',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: wtCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Inspected Weight (g)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: touchCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Inspected Touch (per 1000)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Decision Reason *',
                    ),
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
                try {
                  final active = await ref.read(activeBusinessProvider.future);
                  if (active == null) return;
                  final deviceId = await ref
                      .read(appSettingsRepositoryProvider)
                      .getValue(AppSettingsRepository.keyDeviceId);
                  await ref
                      .read(returnRepositoryProvider)
                      .inspectItem(
                        businessId: active.business.id,
                        returnId: ret.id,
                        input: InspectReturnItemInput(
                          returnItemId: item.id,
                          outcome: outcome,
                          inspectedQty: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                          inspectedGrossWeightMg: WeightMg.parseGrams(
                            wtCtrl.text,
                          ).milligrams,
                          inspectedTouchX100: touchCtrl.text.trim().isEmpty
                              ? null
                              : TouchX100.parse(touchCtrl.text).value,
                          decisionReason: reasonCtrl.text,
                        ),
                        actorProfileId: active.profile.id,
                        deviceId: deviceId,
                      );
                  ref.invalidate(salesReturnsListProvider);
                  ref.invalidate(invoiceReturnsProvider);
                  ref.invalidate(inventoryBalancesProvider);
                  ref.invalidate(businessAuditLogsProvider);
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                } catch (e) {
                  setDialogState(() => error = '$e');
                }
              },
              child: const Text('Confirm Decision'),
            ),
          ],
        ),
      ),
    );
    qtyCtrl.dispose();
    wtCtrl.dispose();
    touchCtrl.dispose();
    reasonCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final returnsAsync = ref.watch(salesReturnsListProvider(_statusFilter));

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
                width: 200,
                child: DropdownButtonFormField<ReturnStatus?>(
                  isExpanded: true,
                  initialValue: _statusFilter,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All Returns'),
                    ),
                    for (final s in ReturnStatus.values)
                      DropdownMenuItem(value: s, child: Text(s.label)),
                  ],
                  onChanged: (v) => setState(() => _statusFilter = v),
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openCreateReturnDialog(context),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Return'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: returnsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorStateView(message: 'Failed to load returns: $e'),
              data: (returns) {
                if (returns.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.assignment_return_outlined,
                              size: 44,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'No sales returns recorded',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Returns require inspection before stock changes. Financial credit notes remain separate.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: returns.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final r = returns[i];
                    return Card(
                      child: ExpansionTile(
                        title: Text(
                          '${r.returnNumber} • ${r.customerName}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          'Invoice: ${r.invoiceNumber} • ${r.status.label} • ${r.customerReason}',
                        ),
                        children: [
                          for (final item in r.items)
                            ListTile(
                              dense: true,
                              title: Text('${item.productName} (${item.sku})'),
                              subtitle: Text(
                                'Qty: ${item.returnedQty} • Wt: ${item.returnedWeight.formatGrams(trimTrailingZeros: true)} • '
                                'Outcome: ${item.outcome.label}',
                              ),
                              trailing: item.outcome == ReturnOutcome.pending
                                  ? OutlinedButton(
                                      onPressed: () =>
                                          _openInspectDialog(context, r, item),
                                      child: const Text('Inspect'),
                                    )
                                  : Icon(
                                      item.stockMovementId != null
                                          ? Icons.inventory_2_outlined
                                          : Icons.check_circle_outline,
                                      size: 18,
                                      color:
                                          item.outcome == ReturnOutcome.reject
                                          ? AppTheme.dangerColor
                                          : AppTheme.successColor,
                                    ),
                            ),
                        ],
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
