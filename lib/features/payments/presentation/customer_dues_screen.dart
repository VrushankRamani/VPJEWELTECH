import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../application/payment_providers.dart';
import '../domain/payment_models.dart';

class CustomerDuesScreen extends ConsumerStatefulWidget {
  const CustomerDuesScreen({super.key});

  @override
  ConsumerState<CustomerDuesScreen> createState() => _CustomerDuesScreenState();
}

class _CustomerDuesScreenState extends ConsumerState<CustomerDuesScreen> {
  final _searchCtrl = TextEditingController();
  String _search = '';
  CustomerDueStatus? _statusFilter;
  String _sortBy = 'outstanding';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duesAsync = ref.watch(
      customerDuesListProvider((search: _search, status: _statusFilter)),
    );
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
                width: isWide ? 260 : double.infinity,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _search = v),
                  decoration: const InputDecoration(
                    hintText: 'Search customer or phone...',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<CustomerDueStatus?>(
                  isExpanded: true,
                  initialValue: _statusFilter,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All Customers'),
                    ),
                    for (final s in CustomerDueStatus.values)
                      DropdownMenuItem(value: s, child: Text(s.label)),
                  ],
                  onChanged: (v) => setState(() => _statusFilter = v),
                ),
              ),
              SizedBox(
                width: 185,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _sortBy,
                  decoration: const InputDecoration(labelText: 'Sort By'),
                  items: const [
                    DropdownMenuItem(
                      value: 'outstanding',
                      child: Text('Highest Outstanding'),
                    ),
                    DropdownMenuItem(
                      value: 'oldest',
                      child: Text('Oldest Due Date'),
                    ),
                    DropdownMenuItem(
                      value: 'name',
                      child: Text('Customer Name'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _sortBy = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: duesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorStateView(message: 'Failed to load dues: $e'),
              data: (rawList) {
                final list = [...rawList];
                if (_sortBy == 'name') {
                  list.sort(
                    (a, b) => a.customerName.toLowerCase().compareTo(
                      b.customerName.toLowerCase(),
                    ),
                  );
                } else if (_sortBy == 'oldest') {
                  list.sort(
                    (a, b) => (a.oldestUnpaidDueDate ?? '9999').compareTo(
                      b.oldestUnpaidDueDate ?? '9999',
                    ),
                  );
                } else {
                  list.sort(
                    (a, b) => b.outstandingPaise.compareTo(a.outstandingPaise),
                  );
                }

                if (list.isEmpty) {
                  return const Center(
                    child: Text(
                      'No matching customers.',
                      style: TextStyle(color: AppTheme.textSecondary),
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
                            DataColumn(label: Text('Customer')),
                            DataColumn(label: Text('Mobile')),
                            DataColumn(label: Text('Billed'), numeric: true),
                            DataColumn(label: Text('Collected'), numeric: true),
                            DataColumn(
                              label: Text('Outstanding'),
                              numeric: true,
                            ),
                            DataColumn(label: Text('Overdue'), numeric: true),
                            DataColumn(label: Text('Status')),
                          ],
                          rows: [
                            for (final d in list)
                              DataRow(
                                onSelectChanged: (_) =>
                                    context.push('/customers/${d.customerId}'),
                                cells: [
                                  DataCell(
                                    Text(
                                      d.customerName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(d.phone)),
                                  DataCell(
                                    Text(
                                      MoneyPaise(
                                        d.totalBilledPaise,
                                      ).formatInr(),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      MoneyPaise(
                                        d.totalCollectedPaise,
                                      ).formatInr(),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      d.outstanding.formatInr(),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(d.overdue.formatInr())),
                                  DataCell(_DueChip(d.dueStatus)),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final d = list[i];
                    return Card(
                      child: ListTile(
                        onTap: () => context.push('/customers/${d.customerId}'),
                        title: Text(
                          d.customerName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${d.phone} • Billed: ${MoneyPaise(d.totalBilledPaise).formatInr()} • '
                          'Overdue: ${d.overdue.formatInr()}',
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              d.outstanding.formatInr(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            _DueChip(d.dueStatus),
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

class _DueChip extends StatelessWidget {
  const _DueChip(this.status);
  final CustomerDueStatus status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      CustomerDueStatus.clear => AppTheme.successColor,
      CustomerDueStatus.due => AppTheme.warningColor,
      CustomerDueStatus.overdue => AppTheme.dangerColor,
      CustomerDueStatus.advance => AppTheme.navy,
    };
    return Text(
      status.label,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    );
  }
}
