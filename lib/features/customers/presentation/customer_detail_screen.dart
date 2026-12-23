import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/core_providers.dart';
import '../../../core/services/statement_pdf_service.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../billing/application/billing_providers.dart';
import '../../fine_silver/application/fine_silver_providers.dart';
import '../../orders/application/order_providers.dart';
import '../../orders/domain/order_models.dart';
import '../../payments/application/payment_providers.dart';
import '../application/customer_providers.dart';
import '../domain/customer_models.dart';

class CustomerDetailScreen extends ConsumerWidget {
  const CustomerDetailScreen({super.key, required this.customerId});

  final String customerId;

  Future<void> _toggleActive(
    BuildContext context,
    WidgetRef ref,
    Customer customer,
  ) async {
    final willActivate = !customer.isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          willActivate ? 'Activate Customer?' : 'Deactivate Customer?',
        ),
        content: Text(
          willActivate
              ? '${customer.name} will appear in active customer lists.'
              : '${customer.name} will be marked inactive without deleting history or ledger entries.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(willActivate ? 'Activate' : 'Deactivate'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final deviceId = await ref
        .read(appSettingsRepositoryProvider)
        .getValue(AppSettingsRepository.keyDeviceId);

    await ref
        .read(customerRepositoryProvider)
        .setCustomerActive(
          businessId: active.business.id,
          customerId: customer.id,
          isActive: willActivate,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );

    ref.invalidate(customersListProvider);
    ref.invalidate(customerDetailProvider(customer.id));
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            willActivate ? 'Customer activated.' : 'Customer deactivated.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customerAsync = ref.watch(customerDetailProvider(customerId));
    final ledgerAsync = ref.watch(customerLedgerEntriesProvider(customerId));

    return customerAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => ErrorStateView(
        message: 'Could not load customer: $err',
        onRetry: () => ref.invalidate(customerDetailProvider(customerId)),
      ),
      data: (customer) {
        if (customer == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Customer not found in active business.'),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => context.go('/customers'),
                  child: const Text('Back to Customers'),
                ),
              ],
            ),
          );
        }

        final openingType = OpeningBalanceType.fromSignedPaise(
          customer.openingBalancePaise,
        );

        return DefaultTabController(
          length: 6,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back to Customers',
                      onPressed: () => context.go('/customers'),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            customer.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${customer.isActive ? 'Active' : 'Inactive'} • '
                            '${customer.phone}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Print or share INR customer statement PDF',
                      onPressed: () async {
                        final active = await ref.read(
                          activeBusinessProvider.future,
                        );
                        if (active == null) return;
                        final entries = await ref.read(
                          customerLedgerEntriesProvider(customer.id).future,
                        );
                        await StatementPdfService.printCustomerStatement(
                          businessName: active.business.name,
                          businessGstin: active.business.gstin,
                          businessAddress: active.business.address,
                          customer: customer,
                          entries: entries,
                        );
                      },
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 20),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: customer.isActive
                          ? 'Deactivate Customer'
                          : 'Activate Customer',
                      onPressed: () => _toggleActive(context, ref, customer),
                      icon: Icon(
                        customer.isActive
                            ? Icons.pause_circle_outline
                            : Icons.play_circle_outline,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.icon(
                      onPressed: () =>
                          context.push('/customers/${customer.id}/edit'),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('Edit'),
                    ),
                  ],
                ),
              ),
              const TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  Tab(text: 'Overview'),
                  Tab(text: 'Ledger'),
                  Tab(text: 'Orders'),
                  Tab(text: 'Invoices'),
                  Tab(text: 'Payments'),
                  Tab(text: 'Fine Silver'),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: TabBarView(
                  children: [
                    _OverviewTab(customer: customer, openingType: openingType),
                    _LedgerTab(ledgerAsync: ledgerAsync),
                    _CustomerOrdersTab(customerId: customer.id),
                    _CustomerInvoicesTab(customerId: customer.id),
                    _CustomerPaymentsTab(customerId: customer.id),
                    _CustomerFineSilverTab(customerId: customer.id),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({required this.customer, required this.openingType});

  final Customer customer;
  final OpeningBalanceType openingType;

  @override
  Widget build(BuildContext context) {
    final balMoney = MoneyPaise(customer.outstandingPaise.abs());
    final balLabel = customer.outstandingPaise > 0
        ? '${balMoney.formatInr()} (Receivable / Dr)'
        : customer.outstandingPaise < 0
        ? '${balMoney.formatInr()} (Advance / Cr)'
        : '₹0.00 (Settled)';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _DetailRow('Business / Name', customer.name),
                  _DetailRow('Contact Person', customer.contactPerson ?? '—'),
                  _DetailRow('Mobile', customer.phone),
                  _DetailRow('Alternate Phone', customer.alternatePhone ?? '—'),
                  _DetailRow('Email', customer.email ?? '—'),
                  _DetailRow('GSTIN', customer.gstin ?? '—'),
                  _DetailRow('Billing Address', customer.billingAddress ?? '—'),
                  _DetailRow('City', customer.city ?? '—'),
                  _DetailRow('State', customer.state ?? '—'),
                  _DetailRow('PIN Code', customer.pinCode ?? '—'),
                  const Divider(height: 24),
                  _DetailRow('Current Ledger Balance', balLabel),
                  _DetailRow(
                    'Opening Balance',
                    '${MoneyPaise(customer.openingBalancePaise.abs()).formatInr()} (${openingType.label})',
                  ),
                  _DetailRow(
                    'Credit Limit',
                    customer.creditLimitPaise == null
                        ? 'Not set'
                        : MoneyPaise(customer.creditLimitPaise!).formatInr(),
                  ),
                  _DetailRow(
                    'Payment Terms',
                    customer.paymentTermsDays == null
                        ? 'Business default'
                        : '${customer.paymentTermsDays} day(s)',
                  ),
                  _DetailRow('Notes', customer.notes ?? '—'),
                  const Divider(height: 24),
                  _DetailRow('Created At (UTC)', customer.createdAt),
                  _DetailRow('Last Updated (UTC)', customer.updatedAt),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LedgerTab extends StatelessWidget {
  const _LedgerTab({required this.ledgerAsync});

  final AsyncValue<List<CustomerLedgerEntry>> ledgerAsync;

  @override
  Widget build(BuildContext context) {
    return ledgerAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => ErrorStateView(message: 'Failed to load ledger: $err'),
      data: (entries) {
        if (entries.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No ledger entries yet. Invoices, payments, credit notes, and reversals arrive in Phases 5–6.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF64748B)),
              ),
            ),
          );
        }

        var runningPaise = 0;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('Date (UTC)')),
                  DataColumn(label: Text('Type')),
                  DataColumn(label: Text('Description')),
                  DataColumn(label: Text('Debit'), numeric: true),
                  DataColumn(label: Text('Credit'), numeric: true),
                  DataColumn(label: Text('Running Balance'), numeric: true),
                ],
                rows: [
                  for (final e in entries)
                    () {
                      runningPaise += e.debitPaise - e.creditPaise;
                      final bal = MoneyPaise(runningPaise.abs()).formatInr();
                      final balSuffix = runningPaise > 0
                          ? ' Dr'
                          : runningPaise < 0
                          ? ' Cr'
                          : '';
                      return DataRow(
                        cells: [
                          DataCell(Text(e.entryDate.split('T').first)),
                          DataCell(Text(e.entryType)),
                          DataCell(Text(e.description ?? '—')),
                          DataCell(
                            Text(e.debitPaise > 0 ? e.debit.formatInr() : '—'),
                          ),
                          DataCell(
                            Text(
                              e.creditPaise > 0 ? e.credit.formatInr() : '—',
                            ),
                          ),
                          DataCell(
                            Text(
                              '$bal$balSuffix',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      );
                    }(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CustomerOrdersTab extends ConsumerWidget {
  const _CustomerOrdersTab({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(
      ordersListProvider((
        searchQuery: '',
        statusFilter: OrderStatusFilter.all,
        sortOption: OrderSortOption.dateDesc,
        fromDate: null,
        toDate: null,
      )),
    );
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorStateView(message: 'Failed to load orders: $e'),
      data: (allOrders) {
        final orders = allOrders
            .where((o) => o.customerId == customerId)
            .toList();
        if (orders.isEmpty) {
          return const Center(
            child: Text(
              'No wholesale orders placed by this customer yet.',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: orders.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final o = orders[i];
            return Card(
              child: ListTile(
                onTap: () => context.push('/orders/${o.id}'),
                title: Text(
                  o.orderNumber,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${o.orderDate.substring(0, 10)} • ${o.status.label} • ${WeightMg(o.totalWeightMg).formatGrams(trimTrailingZeros: true)}',
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      MoneyPaise(o.orderTotalPaise).formatInr(),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      o.isRateLocked ? 'Rate Locked' : 'Draft Rate',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _CustomerInvoicesTab extends ConsumerWidget {
  const _CustomerInvoicesTab({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(customerInvoicesProvider(customerId));
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorStateView(message: 'Failed to load invoices: $e'),
      data: (invoices) {
        if (invoices.isEmpty) {
          return const Center(
            child: Text(
              'No invoices issued to this customer yet.',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: invoices.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final inv = invoices[i];
            return Card(
              child: ListTile(
                onTap: () => context.push('/billing/${inv.id}'),
                title: Text(
                  inv.invoiceNumber,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${inv.invoiceDate.substring(0, 10)} • ${inv.invoiceType.label} • ${inv.status.label}',
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      inv.grandTotal.formatInr(),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      'Due: ${inv.balanceDue.formatInr()}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _CustomerPaymentsTab extends ConsumerWidget {
  const _CustomerPaymentsTab({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(customerPaymentsProvider(customerId));
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorStateView(message: 'Failed to load payments: $e'),
      data: (payments) {
        if (payments.isEmpty) {
          return const Center(
            child: Text(
              'No payments recorded for this customer yet.',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: payments.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final p = payments[i];
            return Card(
              child: ListTile(
                title: Text(
                  p.paymentNumber,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${p.paymentDate.substring(0, 10)} • ${p.method.label} • ${p.status.label}',
                ),
                trailing: Text(
                  p.amount.formatInr(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _CustomerFineSilverTab extends ConsumerWidget {
  const _CustomerFineSilverTab({required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balAsync = ref.watch(customerMetalBalanceProvider(customerId));
    final lotsAsync = ref.watch(customerFineSilverDepositsProvider(customerId));
    return lotsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) =>
          ErrorStateView(message: 'Failed to load fine silver: $e'),
      data: (lots) {
        final metalBal = balAsync.value ?? 0;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Customer-Owned Fine Silver Balance (Separate from Cash Dues)',
                      style: TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      WeightMg(metalBal).formatGrams(trimTrailingZeros: true),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (lots.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'No fine silver deposits recorded for this customer yet.',
                  style: TextStyle(color: Color(0xFF64748B)),
                ),
              )
            else
              for (final l in lots)
                Card(
                  child: ListTile(
                    title: Text(
                      '${l.depositNumber} • ${l.ownershipMode.label}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      'Gross: ${l.grossWeight.formatGrams(trimTrailingZeros: true)} • '
                      'Fine: ${l.fineWeight.formatGrams(trimTrailingZeros: true)} • '
                      'Remaining: ${l.remainingFineWeight.formatGrams(trimTrailingZeros: true)}',
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 190,
            child: Text(
              label,
              style: const TextStyle(
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
