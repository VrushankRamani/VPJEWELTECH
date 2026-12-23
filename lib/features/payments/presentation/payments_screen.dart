import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../billing/application/billing_providers.dart';
import '../../billing/domain/billing_models.dart';
import '../../customers/application/customer_providers.dart';
import '../../customers/domain/customer_models.dart';
import '../application/payment_providers.dart';
import '../domain/payment_models.dart';

class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});

  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends ConsumerState<PaymentsScreen> {
  final _searchCtrl = TextEditingController();
  String _search = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openRecordPaymentDialog(BuildContext context) async {
    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final customers = await ref
        .read(customerRepositoryProvider)
        .listCustomers(
          businessId: active.business.id,
          statusFilter: CustomerStatusFilter.active,
        );
    if (!context.mounted) return;
    if (customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add a customer before recording payments.'),
        ),
      );
      return;
    }

    var selectedCustomerId = customers.first.id;
    var method = PaymentMethod.bankTransfer;
    final amountCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    var openInvoices = <InvoiceRecord>[];
    final allocCtrls = <String, TextEditingController>{};
    String? error;

    Future<void> loadInvoices(
      String customerId,
      void Function(void Function()) setDialogState,
    ) async {
      final list = await ref
          .read(billingRepositoryProvider)
          .listInvoices(businessId: active.business.id, customerId: customerId);
      final open = list
          .where((i) => i.status.isOpenForPayment && i.balanceDuePaise > 0)
          .toList();
      for (final c in allocCtrls.values) {
        c.dispose();
      }
      allocCtrls.clear();
      for (final inv in open) {
        allocCtrls[inv.id] = TextEditingController();
      }
      setDialogState(() => openInvoices = open);
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (allocCtrls.isEmpty && openInvoices.isEmpty) {
            Future.microtask(
              () => loadInvoices(selectedCustomerId, setDialogState),
            );
          }
          return AlertDialog(
            title: const Text('Record Customer Payment'),
            content: SizedBox(
              width: 480,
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
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: selectedCustomerId,
                      decoration: const InputDecoration(
                        labelText: 'Customer *',
                      ),
                      items: [
                        for (final c in customers)
                          DropdownMenuItem(
                            value: c.id,
                            child: Text(
                              c.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setDialogState(() => selectedCustomerId = v);
                          loadInvoices(v, setDialogState);
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Amount Received (₹) *',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<PaymentMethod>(
                      isExpanded: true,
                      initialValue: method,
                      decoration: const InputDecoration(
                        labelText: 'Payment Method',
                      ),
                      items: [
                        for (final m in PaymentMethod.values)
                          DropdownMenuItem(value: m, child: Text(m.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) setDialogState(() => method = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: refCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Reference # / UTR / Cheque #',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'Notes'),
                    ),
                    if (openInvoices.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Text(
                        'Optional Invoice Allocation (unallocated stays as customer advance):',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final inv in openInvoices)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${inv.invoiceNumber}\nDue: ${inv.balanceDue.formatInr()}',
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                              SizedBox(
                                width: 130,
                                child: TextField(
                                  controller: allocCtrls[inv.id],
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    labelText: 'Allocate (₹)',
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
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
                    final amtPaise = MoneyPaise.parse(amountCtrl.text).paise;
                    final allocs = <PaymentAllocationInput>[];
                    for (final entry in allocCtrls.entries) {
                      final raw = entry.value.text.trim();
                      if (raw.isEmpty) continue;
                      final p = MoneyPaise.parse(raw).paise;
                      if (p > 0) {
                        allocs.add(
                          PaymentAllocationInput(
                            invoiceId: entry.key,
                            amountPaise: p,
                          ),
                        );
                      }
                    }
                    final deviceId = await ref
                        .read(appSettingsRepositoryProvider)
                        .getValue(AppSettingsRepository.keyDeviceId);
                    await ref
                        .read(paymentRepositoryProvider)
                        .recordPayment(
                          businessId: active.business.id,
                          deviceCode: active.device?.deviceCode ?? 'W1',
                          includeFiscalYear:
                              active.settings.invoiceNumberIncludeFy,
                          input: CreatePaymentInput(
                            customerId: selectedCustomerId,
                            paymentDate: DateTime.now().toUtc(),
                            amountPaise: amtPaise,
                            method: method,
                            referenceNumber: refCtrl.text,
                            notes: notesCtrl.text,
                            allocations: allocs,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                    ref.invalidate(paymentsListProvider);
                    ref.invalidate(customerDuesListProvider);
                    ref.invalidate(invoicesListProvider);
                    ref.invalidate(billingSummaryProvider);
                    ref.invalidate(customerDetailProvider(selectedCustomerId));
                    ref.invalidate(
                      customerLedgerEntriesProvider(selectedCustomerId),
                    );
                    ref.invalidate(pendingOutboxCountProvider);
                    ref.invalidate(businessAuditLogsProvider);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Save Payment'),
              ),
            ],
          );
        },
      ),
    );
    amountCtrl.dispose();
    refCtrl.dispose();
    notesCtrl.dispose();
    for (final c in allocCtrls.values) {
      c.dispose();
    }
  }

  Future<void> _reverseDialog(BuildContext context, PaymentRecord p) async {
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Reverse ${p.paymentNumber}?'),
        content: TextField(
          controller: reasonCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Reversal Reason *',
            hintText: 'e.g. Cheque bounced, entered in error',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.dangerColor,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reverse Payment'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (ok != true) return;
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      await ref
          .read(paymentRepositoryProvider)
          .reversePayment(
            businessId: active.business.id,
            paymentId: p.id,
            reason: reason,
            actorProfileId: active.profile.id,
          );
      ref.invalidate(paymentsListProvider);
      ref.invalidate(customerDuesListProvider);
      ref.invalidate(invoicesListProvider);
      ref.invalidate(billingSummaryProvider);
      ref.invalidate(customerDetailProvider(p.customerId));
      ref.invalidate(customerLedgerEntriesProvider(p.customerId));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final paymentsAsync = ref.watch(paymentsListProvider(_search));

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
                width: 280,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _search = v),
                  decoration: const InputDecoration(
                    hintText: 'Search payment # or customer...',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openRecordPaymentDialog(context),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Record Payment'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: paymentsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorStateView(message: 'Failed to load payments: $e'),
              data: (payments) {
                if (payments.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.payments_outlined,
                              size: 44,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'No payments recorded yet',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: () =>
                                  _openRecordPaymentDialog(context),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Record Payment'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: payments.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final p = payments[i];
                    return Card(
                      child: ListTile(
                        title: Text(
                          '${p.paymentNumber} • ${p.customerName}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${p.paymentDate.substring(0, 10)} • ${p.method.label}'
                          '${p.referenceNumber != null ? ' • Ref: ${p.referenceNumber}' : ''}'
                          '\nAllocated: ${MoneyPaise(p.allocatedAmountPaise).formatInr()} • '
                          'Advance: ${p.unallocated.formatInr()} • ${p.status.label}',
                        ),
                        isThreeLine: true,
                        trailing: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          children: [
                            Text(
                              p.amount.formatInr(),
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: p.status == PaymentStatus.reversed
                                    ? AppTheme.textSecondary
                                    : AppTheme.navy,
                                decoration: p.status == PaymentStatus.reversed
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            if (p.status == PaymentStatus.posted)
                              IconButton(
                                tooltip: 'Reverse payment',
                                icon: const Icon(
                                  Icons.undo,
                                  size: 18,
                                  color: AppTheme.dangerColor,
                                ),
                                onPressed: () => _reverseDialog(context, p),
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
