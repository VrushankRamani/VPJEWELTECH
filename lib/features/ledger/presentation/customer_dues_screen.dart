import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/services/pdf_service.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/finance.dart';
import '../../business_setup/application/business_providers.dart';
import '../application/ledger_providers.dart';

class CustomerDuesScreen extends ConsumerStatefulWidget {
  const CustomerDuesScreen({super.key});

  @override
  ConsumerState<CustomerDuesScreen> createState() => _CustomerDuesScreenState();
}

class _CustomerDuesScreenState extends ConsumerState<CustomerDuesScreen> {
  final _searchCtrl = TextEditingController();
  DueStatus? _statusFilter;
  String _sortBy = 'highest'; // 'highest' | 'oldest'

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duesAsync = ref.watch(customerDuesListProvider);
    final biz = ref.watch(activeBusinessProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _searchCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Search customer or phone...',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              ChoiceChip(
                label: const Text('All'),
                selected: _statusFilter == null,
                onSelected: (_) => setState(() => _statusFilter = null),
              ),
              for (final s in DueStatus.values)
                ChoiceChip(
                  label: Text(s.label),
                  selected: _statusFilter == s,
                  onSelected: (_) => setState(() => _statusFilter = s),
                ),
              SizedBox(
                width: 200,
                child: DropdownButtonFormField<String>(
                  initialValue: _sortBy,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Sort by'),
                  items: const [
                    DropdownMenuItem(
                      value: 'highest',
                      child: Text('Highest outstanding'),
                    ),
                    DropdownMenuItem(
                      value: 'oldest',
                      child: Text('Oldest due / overdue'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _sortBy = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: duesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error loading dues: $e')),
              data: (allDues) {
                final q = _searchCtrl.text.trim().toLowerCase();
                final filtered = allDues.where((d) {
                  if (_statusFilter != null && d.status != _statusFilter) {
                    return false;
                  }
                  if (q.isNotEmpty) {
                    final matchName = d.customerName.toLowerCase().contains(q);
                    final matchPhone = (d.phone ?? '').toLowerCase().contains(
                      q,
                    );
                    if (!matchName && !matchPhone) return false;
                  }
                  return true;
                }).toList();

                if (_sortBy == 'highest') {
                  filtered.sort(
                    (a, b) => b.outstandingPaise.compareTo(a.outstandingPaise),
                  );
                } else {
                  filtered.sort(
                    (a, b) => b.daysOverdue.compareTo(a.daysOverdue),
                  );
                }

                final totalOutstanding = allDues.fold<int>(
                  0,
                  (sum, d) => sum + d.outstandingPaise,
                );
                final overdueCount = allDues
                    .where((d) => d.status == DueStatus.overdue)
                    .length;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          'Total Reconciled Outstanding: ${AppFormatters.money(Money.fromPaise(totalOutstanding))}  •  '
                          'Overdue Customers: $overdueCount  •  '
                          'Total Customers: ${allDues.length}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text('No matching customers found.'),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, idx) {
                                final d = filtered[idx];
                                final color = switch (d.status) {
                                  DueStatus.overdue => AppTheme.danger,
                                  DueStatus.due => AppTheme.warning,
                                  DueStatus.advance => AppTheme.success,
                                  DueStatus.clear => Theme.of(
                                    context,
                                  ).colorScheme.outline,
                                };
                                return Card(
                                  child: ListTile(
                                    onTap: () => context.go(
                                      '/customers/${d.customerId}',
                                    ),
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            d.customerName,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: color.withValues(
                                              alpha: 0.12,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Text(
                                            d.status.label,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: color,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Text(
                                      'Outstanding: ${AppFormatters.money(Money.fromPaise(d.outstandingPaise))}  •  '
                                      'Billed: ${AppFormatters.money(Money.fromPaise(d.totalBilledPaise))}  •  '
                                      'Paid: ${AppFormatters.money(Money.fromPaise(d.totalPaymentsPaise))}  •  '
                                      'CN: ${AppFormatters.money(Money.fromPaise(d.creditNotesAndAdjPaise))}'
                                      '${d.daysOverdue > 0 ? '  •  ${d.daysOverdue}d overdue' : ''}'
                                      '${d.lastPaymentDate == null ? '' : '  •  Last pay: ${d.lastPaymentDate}'}',
                                    ),
                                    trailing: IconButton(
                                      tooltip: 'Statement PDF',
                                      icon: const Icon(
                                        Icons.picture_as_pdf_outlined,
                                      ),
                                      onPressed: () async {
                                        final entries = await ref
                                            .read(ledgerRepositoryProvider)
                                            .getCustomerLedger(
                                              businessId: biz?.id ?? '',
                                              customerId: d.customerId,
                                            );
                                        const pdf = PdfService();
                                        final bytes = await pdf
                                            .buildCustomerStatementPdf(
                                              businessName:
                                                  biz?.name ?? 'Business',
                                              businessAddress: biz?.address,
                                              customerName: d.customerName,
                                              entries: entries,
                                              closingBalancePaise:
                                                  d.outstandingPaise,
                                            );
                                        await pdf.printPdf(
                                          bytes,
                                          name:
                                              'statement_${d.customerName}.pdf',
                                        );
                                      },
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
