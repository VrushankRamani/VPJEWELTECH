import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/finance.dart';
import '../../../shared/models/invoice.dart';
import '../../billing/application/billing_providers.dart';
import '../../business_setup/application/business_providers.dart';
import '../../customers/application/customer_providers.dart';
import '../../ledger/application/ledger_providers.dart';
import '../application/payment_providers.dart';
import '../data/sqlite_payment_repository.dart';

class PaymentsScreen extends ConsumerWidget {
  const PaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paymentsAsync = ref.watch(paymentsListProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Payments & Invoice Allocation',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              FilledButton.icon(
                onPressed: () async {
                  final businessId = ref.read(activeBusinessIdProvider).value;
                  if (businessId == null) return;
                  final customers = await ref
                      .read(customerRepositoryProvider)
                      .listCustomers(businessId: businessId, isActive: true);
                  final invoices = await ref
                      .read(invoiceRepositoryProvider)
                      .listInvoices(
                        businessId: businessId,
                        status: InvoiceStatus.issued,
                      );
                  if (!context.mounted) return;
                  if (customers.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Add an active customer first.'),
                      ),
                    );
                    return;
                  }
                  await showDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => _RecordPaymentDialog(
                      businessId: businessId,
                      customers: customers,
                      issuedInvoices: invoices,
                    ),
                  );
                },
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Record Payment'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: paymentsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  Center(child: Text('Error loading payments: $e')),
              data: (payments) {
                if (payments.isEmpty) {
                  return const Center(child: Text('No payments recorded yet.'));
                }
                return ListView.separated(
                  itemCount: payments.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final p = payments[idx];
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          p.status == PaymentStatus.reversed
                              ? Icons.undo
                              : Icons.payments_outlined,
                          color: p.status == PaymentStatus.reversed
                              ? AppTheme.danger
                              : AppTheme.success,
                        ),
                        title: Text(
                          '${p.paymentNumber} • ${p.customerName ?? 'Customer'} • ${p.status.label}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${p.paymentDate} • ${AppFormatters.money(Money.fromPaise(p.amountPaise))} (${p.method.label})'
                          '${p.unallocatedAdvancePaise > 0 ? ' • Advance: ${AppFormatters.money(Money.fromPaise(p.unallocatedAdvancePaise))}' : ''}'
                          '${p.referenceNo == null ? '' : ' • Ref: ${p.referenceNo}'}',
                        ),
                        trailing: p.status == PaymentStatus.posted
                            ? TextButton(
                                onPressed: () async {
                                  final reason = await showDialog<String>(
                                    context: context,
                                    builder: (_) =>
                                        const _ReverseReasonDialog(),
                                  );
                                  if (reason == null || reason.trim().isEmpty) {
                                    return;
                                  }
                                  final owner = await ref
                                      .read(businessRepositoryProvider)
                                      .getLocalOwnerProfile();
                                  await ref
                                      .read(paymentRepositoryProvider)
                                      .reversePayment(
                                        businessId: p.businessId,
                                        paymentId: p.id,
                                        reason: reason,
                                        actorProfileId: owner?.id,
                                      );
                                  ref.invalidate(paymentsListProvider);
                                  ref.invalidate(customerPaymentsProvider);
                                  ref.invalidate(customerDuesListProvider);
                                  ref.invalidate(customerLedgerProvider);
                                  ref.invalidate(invoicePaymentSummaryProvider);
                                },
                                child: const Text('Reverse'),
                              )
                            : null,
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

class _RecordPaymentDialog extends ConsumerStatefulWidget {
  const _RecordPaymentDialog({
    required this.businessId,
    required this.customers,
    required this.issuedInvoices,
  });

  final String businessId;
  final List<Customer> customers;
  final List<Invoice> issuedInvoices;

  @override
  ConsumerState<_RecordPaymentDialog> createState() =>
      _RecordPaymentDialogState();
}

class _RecordPaymentDialogState extends ConsumerState<_RecordPaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  late String _customerId;
  String? _invoiceId;
  var _method = PaymentMethod.bankTransfer;
  final _amountCtrl = TextEditingController();
  final _allocCtrl = TextEditingController();
  final _refCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _customerId = widget.customers.first.id;
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _allocCtrl.dispose();
    _refCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final custInvoices = widget.issuedInvoices
        .where((i) => i.customerId == _customerId)
        .toList();

    return AlertDialog(
      title: const Text('Record Customer Payment'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _customerId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Customer *'),
                  items: [
                    for (final c in widget.customers)
                      DropdownMenuItem(
                        value: c.id,
                        child: Text(c.businessName),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _customerId = v;
                        _invoiceId = null;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _amountCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Amount Received (₹) *',
                  ),
                  validator: (v) {
                    final req = AppValidators.requiredText(
                      v,
                      fieldName: 'Amount',
                    );
                    if (req != null) return req;
                    try {
                      if (Money.fromRupeesString(v!).paise <= 0) {
                        return 'Amount must be greater than zero.';
                      }
                    } catch (_) {
                      return 'Enter a valid positive amount.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<PaymentMethod>(
                  initialValue: _method,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Payment Method',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: PaymentMethod.cash,
                      child: Text('Cash'),
                    ),
                    DropdownMenuItem(
                      value: PaymentMethod.bankTransfer,
                      child: Text('Bank Transfer'),
                    ),
                    DropdownMenuItem(
                      value: PaymentMethod.upi,
                      child: Text('UPI'),
                    ),
                    DropdownMenuItem(
                      value: PaymentMethod.cheque,
                      child: Text('Cheque'),
                    ),
                    DropdownMenuItem(
                      value: PaymentMethod.other,
                      child: Text('Other'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _method = v);
                  },
                ),
                const SizedBox(height: 12),
                if (custInvoices.isNotEmpty) ...[
                  DropdownButtonFormField<String?>(
                    initialValue: _invoiceId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Allocate to Invoice (optional)',
                      helperText:
                          'Unallocated remainder stays as advance credit.',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Keep full amount as advance'),
                      ),
                      for (final inv in custInvoices)
                        DropdownMenuItem(
                          value: inv.id,
                          child: Text(
                            '${inv.invoiceNumber} (${AppFormatters.money(Money.fromPaise(inv.totalPaise))})',
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => _invoiceId = v),
                  ),
                  if (_invoiceId != null) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _allocCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Allocation Amount (₹, blank = full)',
                      ),
                      validator: (v) => AppValidators.optionalNonNegativeAmount(
                        v,
                        fieldName: 'Allocation',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  controller: _refCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Reference / Transaction ID',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesCtrl,
                  decoration: const InputDecoration(labelText: 'Notes'),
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
            if (!_formKey.currentState!.validate()) return;
            try {
              final owner = await ref
                  .read(businessRepositoryProvider)
                  .getLocalOwnerProfile();
              final amountPaise = Money.fromRupeesString(
                _amountCtrl.text,
              ).paise;
              final allocations = <PaymentAllocationInput>[];
              if (_invoiceId != null) {
                final allocPaise = _allocCtrl.text.trim().isEmpty
                    ? amountPaise
                    : Money.fromRupeesString(_allocCtrl.text).paise;
                if (allocPaise > 0) {
                  allocations.add(
                    PaymentAllocationInput(
                      invoiceId: _invoiceId!,
                      allocatedPaise: allocPaise,
                    ),
                  );
                }
              }
              final today = DateTime.now().toUtc().toIso8601String().substring(
                0,
                10,
              );
              await ref
                  .read(paymentRepositoryProvider)
                  .recordPayment(
                    RecordPaymentInput(
                      businessId: widget.businessId,
                      customerId: _customerId,
                      paymentDate: today,
                      amountPaise: amountPaise,
                      method: _method,
                      referenceNo: _refCtrl.text,
                      notes: _notesCtrl.text,
                      allocations: allocations,
                    ),
                    actorProfileId: owner?.id,
                  );
              ref.invalidate(paymentsListProvider);
              ref.invalidate(customerPaymentsProvider);
              ref.invalidate(customerDuesListProvider);
              ref.invalidate(customerLedgerProvider);
              ref.invalidate(invoicePaymentSummaryProvider);
              ref.invalidate(syncHealthProvider);
              ref.invalidate(auditLogCountProvider);
              if (!context.mounted) return;
              Navigator.of(context).pop();
            } catch (e) {
              setState(() => _error = '$e');
            }
          },
          child: const Text('Save Payment'),
        ),
      ],
    );
  }
}

class _ReverseReasonDialog extends StatefulWidget {
  const _ReverseReasonDialog();
  @override
  State<_ReverseReasonDialog> createState() => _ReverseReasonDialogState();
}

class _ReverseReasonDialogState extends State<_ReverseReasonDialog> {
  final _ctrl = TextEditingController();
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Reverse Payment'),
      content: TextField(
        controller: _ctrl,
        decoration: const InputDecoration(labelText: 'Reversal Reason *'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Confirm Reversal'),
        ),
      ],
    );
  }
}
