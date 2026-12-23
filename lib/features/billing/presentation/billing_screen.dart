import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/master_detail_shell.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../application/billing_providers.dart';
import '../domain/billing_models.dart';

class BillingScreen extends ConsumerStatefulWidget {
  const BillingScreen({super.key});

  @override
  ConsumerState<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends ConsumerState<BillingScreen> {
  final _searchCtrl = TextEditingController();
  String _search = '';
  InvoiceType? _typeFilter;
  InvoiceStatus? _statusFilter;
  InvoiceRecord? _selectedInvoice;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summaryAsync = ref.watch(billingSummaryProvider);
    final invoicesAsync = ref.watch(
      invoicesListProvider((
        search: _search,
        type: _typeFilter,
        status: _statusFilter,
      )),
    );
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          summaryAsync.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => const SizedBox.shrink(),
            data: (s) => Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _KpiCard('Total Invoices', '${s.totalInvoices}'),
                _KpiCard('Today', '${s.todayInvoices}'),
                _KpiCard(
                  'Billed',
                  MoneyPaise(s.totalInvoicedPaise).formatInr(),
                ),
                _KpiCard(
                  'Collected',
                  MoneyPaise(s.totalCollectedPaise).formatInr(),
                ),
                _KpiCard(
                  'Outstanding',
                  MoneyPaise(s.outstandingPaise).formatInr(),
                ),
                _KpiCard('Overdue', '${s.overdueInvoices}'),
                _KpiCard('Drafts', '${s.draftInvoices}'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isWide ? 260 : double.infinity,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _search = v),
                  decoration: const InputDecoration(
                    hintText: 'Search invoice # or customer...',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<InvoiceType?>(
                  isExpanded: true,
                  initialValue: _typeFilter,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All Types'),
                    ),
                    for (final t in InvoiceType.values)
                      DropdownMenuItem(value: t, child: Text(t.label)),
                  ],
                  onChanged: (v) => setState(() => _typeFilter = v),
                ),
              ),
              SizedBox(
                width: 165,
                child: DropdownButtonFormField<InvoiceStatus?>(
                  isExpanded: true,
                  initialValue: _statusFilter,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All Statuses'),
                    ),
                    for (final st in InvoiceStatus.values)
                      DropdownMenuItem(value: st, child: Text(st.label)),
                  ],
                  onChanged: (v) => setState(() => _statusFilter = v),
                ),
              ),
              FilledButton.icon(
                onPressed: () => context.push('/billing/new'),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Invoice'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: invoicesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorStateView(message: 'Failed to load invoices: $e'),
              data: (invoices) {
                if (invoices.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.receipt_long_outlined,
                              size: 44,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'No invoices yet',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Create a GST or Non-GST invoice from a confirmed wholesale order.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: () => context.push('/billing/new'),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Create Invoice'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                if (isWide) {
                  final table = Card(
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          showCheckboxColumn: false,
                          columns: const [
                            DataColumn(label: Text('Invoice #')),
                            DataColumn(label: Text('Date')),
                            DataColumn(label: Text('Customer')),
                            DataColumn(label: Text('Type')),
                            DataColumn(label: Text('Total'), numeric: true),
                            DataColumn(label: Text('Due'), numeric: true),
                            DataColumn(label: Text('Status')),
                          ],
                          rows: [
                            for (final inv in invoices)
                              DataRow(
                                selected: inv.id == _selectedInvoice?.id,
                                onSelectChanged: (_) =>
                                    setState(() => _selectedInvoice = inv),
                                cells: [
                                  DataCell(
                                    Text(
                                      inv.invoiceNumber,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(inv.invoiceDate.substring(0, 10)),
                                  ),
                                  DataCell(Text(inv.customerNameSnapshot)),
                                  DataCell(
                                    Text(
                                      inv.invoiceType == InvoiceType.gst
                                          ? 'GST'
                                          : 'Non-GST',
                                    ),
                                  ),
                                  DataCell(Text(inv.grandTotal.formatInr())),
                                  DataCell(Text(inv.balanceDue.formatInr())),
                                  DataCell(_StatusPill(inv.status)),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                  return MasterDetailShell(
                    master: table,
                    detail: _selectedInvoice == null
                        ? null
                        : _InvoiceSidePanel(
                            invoice: _selectedInvoice!,
                            onClose: () =>
                                setState(() => _selectedInvoice = null),
                          ),
                  );
                }

                return ListView.separated(
                  itemCount: invoices.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final inv = invoices[i];
                    return Card(
                      child: ListTile(
                        onTap: () => context.push('/billing/${inv.id}'),
                        title: Text(
                          '${inv.invoiceNumber} • ${inv.customerNameSnapshot}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${inv.invoiceType == InvoiceType.gst ? 'GST' : 'Non-GST'} • '
                          'Total: ${inv.grandTotal.formatInr()} • '
                          'Due: ${inv.balanceDue.formatInr()} • ${inv.status.label}',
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

class _InvoiceSidePanel extends StatelessWidget {
  const _InvoiceSidePanel({required this.invoice, required this.onClose});

  final InvoiceRecord invoice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final isGst = invoice.invoiceType == InvoiceType.gst;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidePanelHeader(
          title: invoice.invoiceNumber,
          subtitle: invoice.customerNameSnapshot,
          badge: '${isGst ? 'GST' : 'Non-GST'} • ${invoice.status.label}',
          onClose: onClose,
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              SidePanelField('Date', invoice.invoiceDate.split('T').first),
              SidePanelField('Due Date', invoice.dueDate.split('T').first),
              SidePanelField(
                'Gross / Fine Wt',
                '${WeightMg(invoice.totalGrossWeightMg).formatGrams(trimTrailingZeros: true)} / '
                    '${WeightMg(invoice.totalFineWeightMg).formatGrams(trimTrailingZeros: true)}',
              ),
              const Divider(height: 16),
              SidePanelField(
                'Silver Value',
                MoneyPaise(invoice.silverSubtotalPaise).formatInr(),
              ),
              SidePanelField(
                'Making Charges',
                MoneyPaise(invoice.makingChargesTotalPaise).formatInr(),
              ),
              SidePanelField(
                'Wastage',
                MoneyPaise(invoice.wastageTotalPaise).formatInr(),
              ),
              if (invoice.discountTotalPaise > 0)
                SidePanelField(
                  'Discount',
                  '- ${MoneyPaise(invoice.discountTotalPaise).formatInr()}',
                ),
              if (isGst)
                SidePanelField(
                  'GST Total',
                  MoneyPaise(invoice.taxTotalPaise).formatInr(),
                ),
              const Divider(height: 12),
              SidePanelField(
                'Grand Total',
                invoice.grandTotal.formatInr(),
                bold: true,
              ),
              SidePanelField(
                'Balance Due',
                invoice.balanceDue.formatInr(),
                bold: true,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            onPressed: () => context.push('/billing/${invoice.id}'),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open Invoice & PDF'),
          ),
        ),
      ],
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 155,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
              const SizedBox(height: 3),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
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

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.status);
  final InvoiceStatus status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      InvoiceStatus.paid => AppTheme.successColor,
      InvoiceStatus.overdue => AppTheme.dangerColor,
      InvoiceStatus.cancelled => AppTheme.textSecondary,
      InvoiceStatus.partiallyPaid => AppTheme.warningColor,
      InvoiceStatus.finalized => AppTheme.navy,
      InvoiceStatus.draft => AppTheme.champagneGold,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
