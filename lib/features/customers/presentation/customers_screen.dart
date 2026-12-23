import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../shared/models/customer.dart';
import '../../business_setup/application/business_providers.dart';
import '../application/customer_providers.dart';
import 'customer_form_dialog.dart';

class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleActive(Customer customer) async {
    final nextActive = !customer.isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          nextActive ? 'Reactivate Customer?' : 'Deactivate Customer?',
        ),
        content: Text(
          nextActive
              ? 'Mark "${customer.businessName}" as active again?'
              : '"${customer.businessName}" will be deactivated instead of deleted to preserve historical records.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(nextActive ? 'Reactivate' : 'Deactivate'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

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
    ref.invalidate(customersListProvider);
    ref.invalidate(customerDetailProvider(customer.id));
    ref.invalidate(syncHealthProvider);
    ref.invalidate(auditLogCountProvider);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final filter = ref.watch(customerFilterProvider);
    final customersAsync = ref.watch(customersListProvider);
    final isWide = MediaQuery.sizeOf(context).width >= 840;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isWide ? 340 : double.infinity,
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search name, contact, phone, city, GSTIN...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              ref
                                  .read(customerFilterProvider.notifier)
                                  .setSearch('');
                              setState(() {});
                            },
                          )
                        : null,
                  ),
                  onChanged: (value) {
                    ref.read(customerFilterProvider.notifier).setSearch(value);
                    setState(() {});
                  },
                ),
              ),
              ChoiceChip(
                label: const Text('Active'),
                selected: filter.isActive == true,
                onSelected: (_) => ref
                    .read(customerFilterProvider.notifier)
                    .setActiveFilter(true),
              ),
              ChoiceChip(
                label: const Text('Inactive'),
                selected: filter.isActive == false,
                onSelected: (_) => ref
                    .read(customerFilterProvider.notifier)
                    .setActiveFilter(false),
              ),
              ChoiceChip(
                label: const Text('All'),
                selected: filter.isActive == null,
                onSelected: (_) => ref
                    .read(customerFilterProvider.notifier)
                    .setActiveFilter(null),
              ),
              FilledButton.icon(
                onPressed: () => showCustomerFormDialog(context),
                icon: const Icon(Icons.person_add_outlined, size: 18),
                label: const Text('Add Customer'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: customersAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Text(
                  'Failed to load customers: $err',
                  style: TextStyle(color: scheme.error),
                ),
              ),
              data: (customers) {
                if (customers.isEmpty) {
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.people_outline,
                                size: 42,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                filter.searchQuery.trim().isNotEmpty
                                    ? 'No customers match "${filter.searchQuery.trim()}"'
                                    : 'No customers yet',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Add wholesale jewellery shops or buyers scoped to the active business.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }

                if (isWide) {
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SingleChildScrollView(
                        child: DataTable(
                          showCheckboxColumn: false,
                          columns: const [
                            DataColumn(label: Text('Customer / Business')),
                            DataColumn(label: Text('Contact')),
                            DataColumn(label: Text('City')),
                            DataColumn(label: Text('GSTIN')),
                            DataColumn(label: Text('Opening Balance')),
                            DataColumn(label: Text('Status')),
                            DataColumn(label: Text('Actions')),
                          ],
                          rows: [
                            for (final customer in customers)
                              DataRow(
                                onSelectChanged: (_) =>
                                    context.push('/customers/${customer.id}'),
                                cells: [
                                  DataCell(
                                    Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          customer.businessName,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (customer.customerCode != null)
                                          Text(
                                            customer.customerCode!,
                                            style: theme.textTheme.bodySmall,
                                          ),
                                      ],
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      customer.phone ??
                                          customer.contactPerson ??
                                          '—',
                                    ),
                                  ),
                                  DataCell(Text(customer.city ?? '—')),
                                  DataCell(Text(customer.gstin ?? '—')),
                                  DataCell(
                                    Text(
                                      AppFormatters.money(
                                        Money.fromPaise(
                                          customer.openingBalancePaise,
                                        ),
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    _StatusPill(isActive: customer.isActive),
                                  ),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Edit',
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 18,
                                          ),
                                          onPressed: () =>
                                              showCustomerFormDialog(
                                                context,
                                                existing: customer,
                                              ),
                                        ),
                                        IconButton(
                                          tooltip: customer.isActive
                                              ? 'Deactivate'
                                              : 'Reactivate',
                                          icon: Icon(
                                            customer.isActive
                                                ? Icons.person_off_outlined
                                                : Icons.restore_outlined,
                                            size: 18,
                                          ),
                                          onPressed: () =>
                                              _toggleActive(customer),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: customers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final customer = customers[index];
                    return Card(
                      child: ListTile(
                        onTap: () => context.push('/customers/${customer.id}'),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                customer.businessName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            _StatusPill(isActive: customer.isActive),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            [
                              if (customer.phone != null) customer.phone!,
                              if (customer.city != null) customer.city!,
                              'Opening: ${AppFormatters.money(Money.fromPaise(customer.openingBalancePaise))}',
                            ].join(' • '),
                          ),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.chevron_right),
                          onPressed: () =>
                              context.push('/customers/${customer.id}'),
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

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.isActive});

  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final color = isActive
        ? AppTheme.success
        : Theme.of(context).colorScheme.outline;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        isActive ? 'Active' : 'Inactive',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
