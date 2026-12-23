import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/services/pdf_service.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/customer.dart';
import '../../billing/application/billing_providers.dart';
import '../../business_setup/application/business_providers.dart';
import '../../fine_silver/application/fine_silver_providers.dart';
import '../../ledger/application/ledger_providers.dart';
import '../../orders/application/order_providers.dart';
import '../../payments/application/payment_providers.dart';
import '../application/customer_providers.dart';
import 'customer_form_dialog.dart';

class CustomerDetailScreen extends ConsumerWidget {
  const CustomerDetailScreen({super.key, required this.customerId});

  final String customerId;

  Future<void> _toggleActive(
    BuildContext context,
    WidgetRef ref,
    Customer customer,
  ) async {
    final nextActive = !customer.isActive;
    final owner = await ref
        .read(businessRepositoryProvider)
        .getLocalOwnerProfile();
    await ref
        .read(customerRepositoryProvider)
        .setCustomerActive(
          businessId: customer.businessId,
          customerId: customer.id,
          isActive: nextActive,
          actorProfileId: owner?.id,
        );
    ref.invalidate(customerDetailProvider(customer.id));
    ref.invalidate(customersListProvider);
    ref.invalidate(syncHealthProvider);
    ref.invalidate(auditLogCountProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final customerAsync = ref.watch(customerDetailProvider(customerId));

    return customerAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(
        child: Text(
          'Could not load customer: $err',
          style: TextStyle(color: scheme.error),
        ),
      ),
      data: (customer) {
        if (customer == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Customer not found in the active business.'),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => context.go('/customers'),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Back to Customers'),
                ),
              ],
            ),
          );
        }

        final openingMoney = Money.fromPaise(customer.openingBalancePaise);
        final openingLabel = customer.openingBalancePaise > 0
            ? '${AppFormatters.money(openingMoney)} (customer owes)'
            : customer.openingBalancePaise < 0
            ? '${AppFormatters.money(Money.fromPaise(customer.openingBalancePaise.abs()))} (advance)'
            : AppFormatters.money(Money.zero);

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Back to Customers',
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () => context.go('/customers'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            customer.businessName,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            [
                              if (customer.customerCode != null)
                                'Code: ${customer.customerCode}',
                              if (customer.city != null) customer.city!,
                              customer.isActive ? 'Active' : 'Inactive',
                            ].join(' • '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          showCustomerFormDialog(context, existing: customer),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('Edit'),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: () => _toggleActive(context, ref, customer),
                      icon: Icon(
                        customer.isActive
                            ? Icons.person_off_outlined
                            : Icons.restore_outlined,
                        size: 18,
                      ),
                      label: Text(
                        customer.isActive ? 'Deactivate' : 'Reactivate',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Wrap(
                      spacing: 32,
                      runSpacing: 16,
                      children: [
                        _DetailField(
                          'Contact Person',
                          customer.contactPerson ?? '—',
                        ),
                        _DetailField('Phone', customer.phone ?? '—'),
                        _DetailField('Alt Phone', customer.altPhone ?? '—'),
                        _DetailField('Email', customer.email ?? '—'),
                        _DetailField('GSTIN', customer.gstin ?? '—'),
                        _DetailField('Opening Balance', openingLabel),
                        _DetailField(
                          'Credit Limit',
                          customer.creditLimitPaise == null
                              ? 'Not set'
                              : AppFormatters.money(
                                  Money.fromPaise(customer.creditLimitPaise!),
                                ),
                        ),
                        _DetailField(
                          'Payment Terms',
                          '${customer.paymentTermsDays} days',
                        ),
                        _DetailField(
                          'Billing Address',
                          [
                                    customer.billingAddress,
                                    customer.city,
                                    customer.state,
                                    customer.pinCode,
                                  ]
                                  .whereType<String>()
                                  .where((s) => s.isNotEmpty)
                                  .join(', ')
                                  .isEmpty
                              ? '—'
                              : [
                                      customer.billingAddress,
                                      customer.city,
                                      customer.state,
                                      customer.pinCode,
                                    ]
                                    .whereType<String>()
                                    .where((s) => s.isNotEmpty)
                                    .join(', '),
                        ),
                        _DetailField(
                          'Shipping Address (records only)',
                          customer.shippingAddress ?? '—',
                        ),
                        _DetailField('Notes', customer.notes ?? '—'),
                        _DetailField(
                          'Sync Status',
                          '${customer.syncStatus.label} (v${customer.version})',
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppTheme.warning.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Text(
                    'Note: Opening balance is a signed master value (+ customer owes, − advance). Phase 6 will reconcile it with ledger_entries without double-counting.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  'Orders',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                _CustomerOrdersSection(customerId: customer.id),
                const SizedBox(height: 22),
                Text(
                  'Fine Silver Account (Separate Metal Liability)',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                _CustomerFineSilverSection(customerId: customer.id),
                const SizedBox(height: 22),
                Text(
                  'Invoices',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                _CustomerInvoicesSection(customerId: customer.id),
                const SizedBox(height: 22),
                Text(
                  'Payments',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                _CustomerPaymentsSection(customerId: customer.id),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Financial Ledger & Ageing',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final biz = ref.read(activeBusinessProvider);
                        final entries = await ref
                            .read(ledgerRepositoryProvider)
                            .getCustomerLedger(
                              businessId: customer.businessId,
                              customerId: customer.id,
                            );
                        final closing = entries.isEmpty
                            ? 0
                            : entries.last.runningBalancePaise;
                        const pdf = PdfService();
                        final bytes = await pdf.buildCustomerStatementPdf(
                          businessName: biz?.name ?? 'Business',
                          businessAddress: biz?.address,
                          customerName: customer.businessName,
                          entries: entries,
                          closingBalancePaise: closing,
                        );
                        await pdf.printPdf(
                          bytes,
                          name: 'statement_${customer.businessName}.pdf',
                        );
                      },
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                      label: const Text('Statement PDF'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _CustomerLedgerSection(customerId: customer.id),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CustomerOrdersSection extends ConsumerWidget {
  const _CustomerOrdersSection({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(customerOrdersProvider(customerId));
    return ordersAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: CircularProgressIndicator(),
      ),
      error: (e, _) => Text('Could not load orders: $e'),
      data: (orders) {
        if (orders.isEmpty) {
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('No orders recorded for this customer yet.'),
                  ),
                  TextButton(
                    onPressed: () => context.go('/orders'),
                    child: const Text('Go to Orders'),
                  ),
                ],
              ),
            ),
          );
        }
        return Card(
          child: Column(
            children: [
              for (final order in orders)
                ListTile(
                  title: Text(
                    '${order.orderNumber} • ${order.status.label}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${order.orderDate} • Target: ${AppFormatters.weightGrams(Weight.fromMilligrams(order.totalTargetWeightMg))} • Produced: ${AppFormatters.weightGrams(Weight.fromMilligrams(order.totalProducedWeightMg))}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.go('/orders'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CustomerFineSilverSection extends ConsumerWidget {
  const _CustomerFineSilverSection({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lotsAsync = ref.watch(customerFineSilverDepositsProvider(customerId));
    return lotsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: CircularProgressIndicator(),
      ),
      error: (e, _) => Text('Could not load fine-silver lots: $e'),
      data: (lots) {
        if (lots.isEmpty) {
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'No fine-silver deposit lots for this customer.',
                    ),
                  ),
                  TextButton(
                    onPressed: () => context.go('/fine-silver'),
                    child: const Text('Go to Fine Silver'),
                  ),
                ],
              ),
            ),
          );
        }
        return Card(
          child: Column(
            children: [
              for (final d in lots)
                ListTile(
                  title: Text(
                    '${d.receiptNumber} • ${d.status.label}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Remaining: ${AppFormatters.weightGrams(Weight.fromMilligrams(d.remainingFineWeightMg))} • '
                    'Accepted: ${AppFormatters.money(Money.fromPaise(d.acceptedValuePaise))}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.go('/fine-silver'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CustomerInvoicesSection extends ConsumerWidget {
  const _CustomerInvoicesSection({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invoicesAsync = ref.watch(customerInvoicesProvider(customerId));
    return invoicesAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: CircularProgressIndicator(),
      ),
      error: (e, _) => Text('Could not load invoices: $e'),
      data: (invoices) {
        if (invoices.isEmpty) {
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('No invoices recorded for this customer yet.'),
                  ),
                  TextButton(
                    onPressed: () => context.go('/billing'),
                    child: const Text('Go to Billing'),
                  ),
                ],
              ),
            ),
          );
        }
        return Card(
          child: Column(
            children: [
              for (final inv in invoices)
                ListTile(
                  title: Text(
                    '${inv.invoiceNumber} • ${inv.status.label}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${inv.invoiceDate} • ${AppFormatters.money(Money.fromPaise(inv.totalPaise))}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.go('/billing'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CustomerPaymentsSection extends ConsumerWidget {
  const _CustomerPaymentsSection({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paymentsAsync = ref.watch(customerPaymentsProvider(customerId));
    return paymentsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: CircularProgressIndicator(),
      ),
      error: (e, _) => Text('Could not load payments: $e'),
      data: (payments) {
        if (payments.isEmpty) {
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Expanded(child: Text('No payments recorded yet.')),
                  TextButton(
                    onPressed: () => context.go('/payments'),
                    child: const Text('Go to Payments'),
                  ),
                ],
              ),
            ),
          );
        }
        return Card(
          child: Column(
            children: [
              for (final p in payments)
                ListTile(
                  title: Text(
                    '${p.paymentNumber} • ${p.method.label} • ${p.status.label}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${p.paymentDate} • ${AppFormatters.money(Money.fromPaise(p.amountPaise))}',
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CustomerLedgerSection extends ConsumerWidget {
  const _CustomerLedgerSection({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledgerAsync = ref.watch(customerLedgerProvider(customerId));
    return ledgerAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: CircularProgressIndicator(),
      ),
      error: (e, _) => Text('Could not load ledger: $e'),
      data: (entries) {
        if (entries.isEmpty) {
          return const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No ledger entries yet.'),
            ),
          );
        }
        final closing = entries.last.runningBalancePaise;
        return Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'Closing Balance: ${AppFormatters.money(Money.fromPaise(closing))}'
                  '${closing > 0
                      ? ' (Due)'
                      : closing < 0
                      ? ' (Advance)'
                      : ' (Clear)'}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              const Divider(),
              for (final e in entries)
                ListTile(
                  dense: true,
                  title: Text('${e.entryDate} • ${e.description}'),
                  subtitle: Text(
                    '${e.entryType.label} • Dr: ${AppFormatters.money(Money.fromPaise(e.debitPaise))} • '
                    'Cr: ${AppFormatters.money(Money.fromPaise(e.creditPaise))}',
                  ),
                  trailing: Text(
                    AppFormatters.money(Money.fromPaise(e.runningBalancePaise)),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DetailField extends StatelessWidget {
  const _DetailField(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 260,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
