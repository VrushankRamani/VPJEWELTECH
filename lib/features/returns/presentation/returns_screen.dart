import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/models/returns.dart';
import '../../billing/application/billing_providers.dart';
import '../../business_setup/application/business_providers.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../ledger/application/ledger_providers.dart';
import '../../orders/application/order_providers.dart';
import '../application/returns_providers.dart';
import '../data/sqlite_returns_repository.dart';

class ReturnsScreen extends ConsumerWidget {
  const ReturnsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final returnsAsync = ref.watch(returnsListProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Returns & Replacements',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Returns never auto-refund or restock. Saleable stock updates only after inspection acceptance.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () async {
                  final businessId = ref.read(activeBusinessIdProvider).value;
                  if (businessId == null) return;
                  final invoices = await ref
                      .read(invoiceRepositoryProvider)
                      .listInvoices(
                        businessId: businessId,
                        status: InvoiceStatus.issued,
                      );
                  if (!context.mounted) return;
                  if (invoices.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('No issued invoices to return against.'),
                      ),
                    );
                    return;
                  }
                  await showDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => _CreateReturnDialog(
                      businessId: businessId,
                      invoices: invoices,
                    ),
                  );
                },
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Return'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: returnsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error loading returns: $e')),
              data: (returns) {
                if (returns.isEmpty) {
                  return const Center(child: Text('No returns recorded yet.'));
                }
                return ListView.separated(
                  itemCount: returns.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final r = returns[idx];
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
                                    '${r.returnNumber} • ${r.customerName ?? 'Customer'} • Invoice: ${r.invoiceNumber ?? ''}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Chip(label: Text(r.inspectionStatus.label)),
                              ],
                            ),
                            for (final item in r.items)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(item.productName ?? 'Product'),
                                subtitle: Text(
                                  'Returned: ${item.returnedQuantity} pcs / ${AppFormatters.weightGrams(Weight.fromMilligrams(item.returnedWeightMg))}'
                                  '${item.outcome == null ? ' • Pending inspection' : ' • Outcome: ${item.outcome!.label}'}',
                                ),
                                trailing: item.outcome == null
                                    ? OutlinedButton(
                                        onPressed: () => showDialog<void>(
                                          context: context,
                                          barrierDismissible: false,
                                          builder: (_) => _InspectItemDialog(
                                            businessId: r.businessId,
                                            returnId: r.id,
                                            item: item,
                                          ),
                                        ),
                                        child: const Text('Inspect / Resolve'),
                                      )
                                    : null,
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

class _CreateReturnDialog extends ConsumerStatefulWidget {
  const _CreateReturnDialog({required this.businessId, required this.invoices});

  final String businessId;
  final List<Invoice> invoices;

  @override
  ConsumerState<_CreateReturnDialog> createState() =>
      _CreateReturnDialogState();
}

class _CreateReturnDialogState extends ConsumerState<_CreateReturnDialog> {
  final _formKey = GlobalKey<FormState>();
  late String _invoiceId;
  String? _invoiceItemId;
  var _reason = ReturnReason.defect;
  final _qtyCtrl = TextEditingController(text: '1');
  final _wtCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _overrideCtrl = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _invoiceId = widget.invoices.first.id;
    if (widget.invoices.first.items.isNotEmpty) {
      _invoiceItemId = widget.invoices.first.items.first.id;
    }
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _wtCtrl.dispose();
    _notesCtrl.dispose();
    _overrideCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedInv = widget.invoices.firstWhere((i) => i.id == _invoiceId);
    return AlertDialog(
      title: const Text('Create Return Against Invoice'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _invoiceId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Invoice *'),
                  items: [
                    for (final inv in widget.invoices)
                      DropdownMenuItem(
                        value: inv.id,
                        child: Text(
                          '${inv.invoiceNumber} — ${inv.customerDisplayName}',
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      final inv = widget.invoices.firstWhere((i) => i.id == v);
                      setState(() {
                        _invoiceId = v;
                        _invoiceItemId = inv.items.isEmpty
                            ? null
                            : inv.items.first.id;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                if (selectedInv.items.isNotEmpty)
                  DropdownButtonFormField<String?>(
                    initialValue: _invoiceItemId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Line Item *'),
                    items: [
                      for (final ii in selectedInv.items)
                        DropdownMenuItem(
                          value: ii.id,
                          child: Text(
                            '${ii.productNameSnapshot} (Invoiced: ${ii.quantity} pcs)',
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => _invoiceItemId = v),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<ReturnReason>(
                  initialValue: _reason,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Reason'),
                  items: [
                    for (final r in ReturnReason.values)
                      DropdownMenuItem(value: r, child: Text(r.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _reason = v);
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 180,
                      child: TextFormField(
                        controller: _qtyCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Returned Qty',
                        ),
                        keyboardType: TextInputType.number,
                        validator: (v) =>
                            AppValidators.nonNegativeInt(v, fieldName: 'Qty'),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: TextFormField(
                        controller: _wtCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Returned Wt (g) *',
                        ),
                        validator: (v) =>
                            AppValidators.requiredText(v, fieldName: 'Weight'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesCtrl,
                  decoration: const InputDecoration(labelText: 'Reason Notes'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _overrideCtrl,
                  decoration: const InputDecoration(
                    labelText:
                        'Override Reason (only if exceeding invoiced qty)',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            if (!_formKey.currentState!.validate() || _invoiceItemId == null) {
              return;
            }
            try {
              final owner = await ref
                  .read(businessRepositoryProvider)
                  .getLocalOwnerProfile();
              final today = DateTime.now().toUtc().toIso8601String().substring(
                0,
                10,
              );
              await ref
                  .read(returnsRepositoryProvider)
                  .createReturn(
                    CreateReturnInput(
                      businessId: widget.businessId,
                      invoiceId: _invoiceId,
                      returnDate: today,
                      reasonCategory: _reason,
                      reasonNotes: _notesCtrl.text,
                      items: [
                        CreateReturnItemInput(
                          invoiceItemId: _invoiceItemId!,
                          returnedQuantity:
                              int.tryParse(_qtyCtrl.text.trim()) ?? 0,
                          returnedWeightMg: Weight.fromGramsString(
                            _wtCtrl.text,
                          ).milligrams,
                          overrideReason: _overrideCtrl.text,
                        ),
                      ],
                    ),
                    actorProfileId: owner?.id,
                  );
              ref.invalidate(returnsListProvider);
              ref.invalidate(syncHealthProvider);
              if (!context.mounted) return;
              Navigator.of(context).pop();
            } catch (e) {
              setState(() => _error = '$e');
            }
          },
          child: const Text('Save Return'),
        ),
      ],
    );
  }
}

class _InspectItemDialog extends ConsumerStatefulWidget {
  const _InspectItemDialog({
    required this.businessId,
    required this.returnId,
    required this.item,
  });

  final String businessId;
  final String returnId;
  final ReturnItem item;

  @override
  ConsumerState<_InspectItemDialog> createState() => _InspectItemDialogState();
}

class _InspectItemDialogState extends ConsumerState<_InspectItemDialog> {
  var _outcome = ReturnOutcome.restock;
  late final TextEditingController _accQtyCtrl;
  late final TextEditingController _accWtCtrl;
  final _rejQtyCtrl = TextEditingController(text: '0');
  final _rejWtCtrl = TextEditingController(text: '0');
  final _cnAmountCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _accQtyCtrl = TextEditingController(
      text: widget.item.returnedQuantity.toString(),
    );
    _accWtCtrl = TextEditingController(
      text: Weight.fromMilligrams(
        widget.item.returnedWeightMg,
      ).toGramsDecimal().toString(),
    );
  }

  @override
  void dispose() {
    _accQtyCtrl.dispose();
    _accWtCtrl.dispose();
    _rejQtyCtrl.dispose();
    _rejWtCtrl.dispose();
    _cnAmountCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Inspect & Resolve Return Item'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<ReturnOutcome>(
                initialValue: _outcome,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Outcome'),
                items: [
                  for (final o in ReturnOutcome.values)
                    DropdownMenuItem(value: o, child: Text(o.label)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _outcome = v);
                },
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: 190,
                    child: TextField(
                      controller: _accQtyCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Accepted Qty',
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 210,
                    child: TextField(
                      controller: _accWtCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Accepted Wt (g)',
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 190,
                    child: TextField(
                      controller: _rejQtyCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Rejected Qty',
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 210,
                    child: TextField(
                      controller: _rejWtCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Rejected Wt (g)',
                      ),
                    ),
                  ),
                ],
              ),
              if (_outcome == ReturnOutcome.creditNote) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _cnAmountCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Credit Note Amount (₹) *',
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _notesCtrl,
                decoration: const InputDecoration(
                  labelText: 'Inspection Notes',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            try {
              final owner = await ref
                  .read(businessRepositoryProvider)
                  .getLocalOwnerProfile();
              final cnPaise = _outcome == ReturnOutcome.creditNote
                  ? Money.fromRupeesString(_cnAmountCtrl.text).paise
                  : null;
              await ref
                  .read(returnsRepositoryProvider)
                  .resolveReturnItem(
                    ResolveReturnItemInput(
                      businessId: widget.businessId,
                      returnId: widget.returnId,
                      returnItemId: widget.item.id,
                      acceptedQuantity:
                          int.tryParse(_accQtyCtrl.text.trim()) ?? 0,
                      acceptedWeightMg: Weight.fromGramsString(
                        _accWtCtrl.text,
                      ).milligrams,
                      rejectedQuantity:
                          int.tryParse(_rejQtyCtrl.text.trim()) ?? 0,
                      rejectedWeightMg: Weight.fromGramsString(
                        _rejWtCtrl.text,
                      ).milligrams,
                      outcome: _outcome,
                      inspectionNotes: _notesCtrl.text,
                      creditNoteAmountPaise: cnPaise,
                    ),
                    actorProfileId: owner?.id,
                  );
              ref.invalidate(returnsListProvider);
              ref.invalidate(stockSummaryProvider);
              ref.invalidate(stockMovementsProvider);
              ref.invalidate(customerDuesListProvider);
              ref.invalidate(customerLedgerProvider);
              ref.invalidate(ordersListProvider);
              if (!context.mounted) return;
              Navigator.of(context).pop();
            } catch (e) {
              setState(() => _error = '$e');
            }
          },
          child: const Text('Apply Outcome'),
        ),
      ],
    );
  }
}
