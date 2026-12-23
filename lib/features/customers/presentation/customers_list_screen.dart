import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/master_detail_shell.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../application/customer_providers.dart';
import '../domain/customer_models.dart';

class CustomersListScreen extends ConsumerStatefulWidget {
  const CustomersListScreen({super.key});

  @override
  ConsumerState<CustomersListScreen> createState() =>
      _CustomersListScreenState();
}

class _CustomersListScreenState extends ConsumerState<CustomersListScreen> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  CustomerStatusFilter _statusFilter = CustomerStatusFilter.active;
  CustomerSortOption _sortOption = CustomerSortOption.nameAsc;
  Customer? _selectedCustomer;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  CustomerListQuery get _query => (
    searchQuery: _searchQuery,
    statusFilter: _statusFilter,
    sortOption: _sortOption,
  );

  @override
  Widget build(BuildContext context) {
    final customersAsync = ref.watch(customersListProvider(_query));
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolbar(context, isWide),
          const SizedBox(height: 12),
          Expanded(
            child: customersAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorStateView(
                message: 'Could not load customers: $err',
                onRetry: () => ref.invalidate(customersListProvider(_query)),
              ),
              data: (customers) {
                if (customers.isEmpty) {
                  return _EmptyCustomersView(
                    hasFilters:
                        _searchQuery.trim().isNotEmpty ||
                        _statusFilter != CustomerStatusFilter.active,
                    onAdd: () => context.push('/customers/new'),
                    onClearFilters: () {
                      _searchCtrl.clear();
                      setState(() {
                        _searchQuery = '';
                        _statusFilter = CustomerStatusFilter.active;
                      });
                    },
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(customersListProvider(_query));
                    await ref.read(customersListProvider(_query).future);
                  },
                  child: isWide
                      ? MasterDetailShell(
                          master: _DesktopCustomerTable(
                            customers: customers,
                            selectedId: _selectedCustomer?.id,
                            onSelect: (c) =>
                                setState(() => _selectedCustomer = c),
                          ),
                          detail: _selectedCustomer == null
                              ? null
                              : _CustomerSidePanel(
                                  customer: _selectedCustomer!,
                                  onClose: () =>
                                      setState(() => _selectedCustomer = null),
                                ),
                        )
                      : _MobileCustomerList(customers: customers),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, bool isWide) {
    final searchField = TextField(
      controller: _searchCtrl,
      onChanged: (v) => setState(() => _searchQuery = v),
      decoration: InputDecoration(
        hintText: 'Search name, contact, mobile, or GSTIN...',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _searchQuery = '');
                },
              )
            : null,
      ),
    );

    final statusDropdown = DropdownButtonFormField<CustomerStatusFilter>(
      isExpanded: true,
      initialValue: _statusFilter,
      decoration: const InputDecoration(labelText: 'Status'),
      items: [
        for (final filter in CustomerStatusFilter.values)
          DropdownMenuItem(value: filter, child: Text(filter.label)),
      ],
      onChanged: (value) {
        if (value != null) setState(() => _statusFilter = value);
      },
    );

    final sortDropdown = DropdownButtonFormField<CustomerSortOption>(
      isExpanded: true,
      initialValue: _sortOption,
      decoration: const InputDecoration(labelText: 'Sort By'),
      items: [
        for (final option in CustomerSortOption.values)
          DropdownMenuItem(value: option, child: Text(option.label)),
      ],
      onChanged: (value) {
        if (value != null) setState(() => _sortOption = value);
      },
    );

    final addButton = FilledButton.icon(
      onPressed: () => context.push('/customers/new'),
      icon: const Icon(Icons.person_add_outlined, size: 18),
      label: const Text('Add Customer'),
    );

    if (isWide) {
      return Row(
        children: [
          Expanded(flex: 3, child: searchField),
          const SizedBox(width: 12),
          SizedBox(width: 150, child: statusDropdown),
          const SizedBox(width: 12),
          SizedBox(width: 190, child: sortDropdown),
          const SizedBox(width: 12),
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => ref.invalidate(customersListProvider(_query)),
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 8),
          addButton,
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        searchField,
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: statusDropdown),
            const SizedBox(width: 8),
            Expanded(child: sortDropdown),
          ],
        ),
        const SizedBox(height: 8),
        addButton,
      ],
    );
  }
}

class _DesktopCustomerTable extends StatelessWidget {
  const _DesktopCustomerTable({
    required this.customers,
    required this.selectedId,
    required this.onSelect,
  });

  final List<Customer> customers;
  final String? selectedId;
  final ValueChanged<Customer> onSelect;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            showCheckboxColumn: false,
            columns: const [
              DataColumn(label: Text('Customer / Business')),
              DataColumn(label: Text('Contact Person')),
              DataColumn(label: Text('Mobile')),
              DataColumn(label: Text('City')),
              DataColumn(label: Text('GSTIN')),
              DataColumn(label: Text('Balance'), numeric: true),
              DataColumn(label: Text('Status')),
            ],
            rows: [
              for (final c in customers)
                DataRow(
                  selected: c.id == selectedId,
                  onSelectChanged: (_) => onSelect(c),
                  cells: [
                    DataCell(
                      Text(
                        c.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    DataCell(Text(c.contactPerson ?? '—')),
                    DataCell(Text(c.phone)),
                    DataCell(Text(c.city ?? '—')),
                    DataCell(Text(c.gstin ?? '—')),
                    DataCell(_BalanceText(balancePaise: c.outstandingPaise)),
                    DataCell(_StatusChip(isActive: c.isActive)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CustomerSidePanel extends StatelessWidget {
  const _CustomerSidePanel({required this.customer, required this.onClose});

  final Customer customer;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final bal = MoneyPaise(customer.outstandingPaise.abs()).formatInr();
    final suffix = customer.outstandingPaise > 0
        ? ' Dr (Receivable)'
        : customer.outstandingPaise < 0
        ? ' Cr (Advance)'
        : ' (Settled)';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidePanelHeader(
          title: customer.name,
          subtitle: customer.phone,
          badge: customer.isActive ? 'Active' : 'Inactive',
          onClose: onClose,
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              SidePanelField('Contact', customer.contactPerson ?? '-'),
              SidePanelField(
                'City / State',
                '${customer.city ?? '-'} / ${customer.state ?? '-'}',
              ),
              SidePanelField('GSTIN', customer.gstin ?? '-'),
              SidePanelField(
                'Payment Terms',
                '${customer.paymentTermsDays ?? 0} day(s)',
              ),
              SidePanelField(
                'Credit Limit',
                customer.creditLimitPaise == null
                    ? 'No limit'
                    : MoneyPaise(customer.creditLimitPaise!).formatInr(),
              ),
              const Divider(height: 16),
              SidePanelField('INR Ledger Due', '$bal$suffix', bold: true),
              if (customer.notes != null &&
                  customer.notes!.trim().isNotEmpty) ...[
                const Divider(height: 16),
                SidePanelField('Notes', customer.notes!),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => context.push('/customers/${customer.id}'),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Full Details'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => context.push('/customers/${customer.id}/edit'),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MobileCustomerList extends StatelessWidget {
  const _MobileCustomerList({required this.customers});

  final List<Customer> customers;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      itemCount: customers.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final c = customers[index];
        return Card(
          child: ListTile(
            onTap: () => context.push('/customers/${c.id}'),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                _StatusChip(isActive: c.isActive),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      if (c.contactPerson != null) c.contactPerson!,
                      c.phone,
                      if (c.city != null) c.city!,
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (c.gstin != null)
                        Expanded(
                          child: Text(
                            'GSTIN: ${c.gstin}',
                            style: const TextStyle(fontSize: 12),
                            overflow: TextOverflow.ellipsis,
                          ),
                        )
                      else
                        const Spacer(),
                      _BalanceText(balancePaise: c.outstandingPaise),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BalanceText extends StatelessWidget {
  const _BalanceText({required this.balancePaise});

  final int balancePaise;

  @override
  Widget build(BuildContext context) {
    final money = MoneyPaise(balancePaise.abs());
    final label = balancePaise > 0
        ? '${money.formatInr()} Dr'
        : balancePaise < 0
        ? '${money.formatInr()} Cr'
        : '₹0.00';
    final color = balancePaise > 0
        ? const Color(0xFFB45309)
        : balancePaise < 0
        ? const Color(0xFF0F766E)
        : const Color(0xFF475569);

    return Text(
      label,
      style: TextStyle(fontWeight: FontWeight.w600, color: color, fontSize: 13),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.isActive});

  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isActive ? const Color(0xFFECFDF5) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isActive ? const Color(0xFFA7F3D0) : const Color(0xFFCBD5E1),
        ),
      ),
      child: Text(
        isActive ? 'Active' : 'Inactive',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isActive ? const Color(0xFF065F46) : const Color(0xFF475569),
        ),
      ),
    );
  }
}

class _EmptyCustomersView extends StatelessWidget {
  const _EmptyCustomersView({
    required this.hasFilters,
    required this.onAdd,
    required this.onClearFilters,
  });

  final bool hasFilters;
  final VoidCallback onAdd;
  final VoidCallback onClearFilters;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.groups_outlined,
                size: 44,
                color: Color(0xFF64748B),
              ),
              const SizedBox(height: 12),
              Text(
                hasFilters ? 'No matching customers' : 'No customers yet',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                hasFilters
                    ? 'Try clearing search or changing the status filter.'
                    : 'Add wholesale buyers to manage accounts and opening balances.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF475569)),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                children: [
                  if (hasFilters)
                    OutlinedButton(
                      onPressed: onClearFilters,
                      child: const Text('Clear Filters'),
                    ),
                  FilledButton.icon(
                    onPressed: onAdd,
                    icon: const Icon(Icons.person_add_outlined, size: 18),
                    label: const Text('Add Customer'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
