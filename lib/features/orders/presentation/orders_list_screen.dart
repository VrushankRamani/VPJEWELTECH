import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/master_detail_shell.dart';
import '../../../core/widgets/status_widgets.dart';
import '../application/order_providers.dart';
import '../domain/order_models.dart';

class OrdersListScreen extends ConsumerStatefulWidget {
  const OrdersListScreen({super.key});

  @override
  ConsumerState<OrdersListScreen> createState() => _OrdersListScreenState();
}

class _OrdersListScreenState extends ConsumerState<OrdersListScreen> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  OrderStatusFilter _statusFilter = OrderStatusFilter.all;
  OrderSortOption _sortOption = OrderSortOption.dateDesc;
  WholesaleOrder? _selectedOrder;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  OrderListQuery get _query => (
    searchQuery: _searchQuery,
    statusFilter: _statusFilter,
    sortOption: _sortOption,
    fromDate: null,
    toDate: null,
  );

  @override
  Widget build(BuildContext context) {
    final ordersAsync = ref.watch(ordersListProvider(_query));
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    final searchField = TextField(
      controller: _searchCtrl,
      onChanged: (v) => setState(() => _searchQuery = v),
      decoration: InputDecoration(
        hintText: 'Search order number or customer...',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _searchQuery = '');
                },
              )
            : null,
      ),
    );

    final statusDropdown = DropdownButtonFormField<OrderStatusFilter>(
      isExpanded: true,
      initialValue: _statusFilter,
      decoration: const InputDecoration(labelText: 'Status'),
      items: [
        for (final f in OrderStatusFilter.values)
          DropdownMenuItem(value: f, child: Text(f.label)),
      ],
      onChanged: (v) {
        if (v != null) setState(() => _statusFilter = v);
      },
    );

    final sortDropdown = DropdownButtonFormField<OrderSortOption>(
      isExpanded: true,
      initialValue: _sortOption,
      decoration: const InputDecoration(labelText: 'Sort By'),
      items: [
        for (final s in OrderSortOption.values)
          DropdownMenuItem(value: s, child: Text(s.label)),
      ],
      onChanged: (v) {
        if (v != null) setState(() => _sortOption = v);
      },
    );

    final addButton = FilledButton.icon(
      onPressed: () => context.push('/orders/new'),
      icon: const Icon(Icons.add, size: 18),
      label: const Text('New Order'),
    );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isWide)
            Row(
              children: [
                Expanded(flex: 3, child: searchField),
                const SizedBox(width: 12),
                SizedBox(width: 150, child: statusDropdown),
                const SizedBox(width: 12),
                SizedBox(width: 180, child: sortDropdown),
                const SizedBox(width: 12),
                addButton,
              ],
            )
          else
            Column(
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
            ),
          const SizedBox(height: 12),
          Expanded(
            child: ordersAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorStateView(
                message: 'Could not load orders: $err',
                onRetry: () => ref.invalidate(ordersListProvider(_query)),
              ),
              data: (orders) {
                if (orders.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.assignment_outlined,
                              size: 44,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No wholesale orders yet',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Create a draft order using saved customers, silver products, and market rate.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () => context.push('/orders/new'),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Create Order'),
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
                            DataColumn(label: Text('Order #')),
                            DataColumn(label: Text('Date')),
                            DataColumn(label: Text('Customer')),
                            DataColumn(label: Text('Qty'), numeric: true),
                            DataColumn(label: Text('Weight'), numeric: true),
                            DataColumn(
                              label: Text('Order Value'),
                              numeric: true,
                            ),
                            DataColumn(label: Text('Rate')),
                            DataColumn(label: Text('Status')),
                          ],
                          rows: [
                            for (final o in orders)
                              DataRow(
                                selected: o.id == _selectedOrder?.id,
                                onSelectChanged: (_) =>
                                    setState(() => _selectedOrder = o),
                                cells: [
                                  DataCell(
                                    Text(
                                      o.orderNumber,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(o.orderDate.split('T').first)),
                                  DataCell(Text(o.customerName)),
                                  DataCell(Text('${o.totalQuantity}')),
                                  DataCell(
                                    Text(
                                      o.totalWeight.formatGrams(
                                        trimTrailingZeros: true,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      o.orderTotal.formatInr(),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      o.isRateLocked ? 'Locked' : 'Draft Rate',
                                    ),
                                  ),
                                  DataCell(_OrderStatusChip(status: o.status)),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                  return MasterDetailShell(
                    master: table,
                    detail: _selectedOrder == null
                        ? null
                        : _OrderSidePanel(
                            order: _selectedOrder!,
                            onClose: () =>
                                setState(() => _selectedOrder = null),
                          ),
                  );
                }

                return ListView.separated(
                  itemCount: orders.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final o = orders[index];
                    return Card(
                      child: ListTile(
                        onTap: () => context.push('/orders/${o.id}'),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                o.orderNumber,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            _OrderStatusChip(status: o.status),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${o.customerName} • '
                            '${o.totalWeight.formatGrams(trimTrailingZeros: true)} • '
                            '${o.orderTotal.formatInr()} • '
                            '${o.isRateLocked ? 'Rate Locked' : 'Draft'}',
                          ),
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

class _OrderSidePanel extends StatelessWidget {
  const _OrderSidePanel({required this.order, required this.onClose});

  final WholesaleOrder order;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidePanelHeader(
          title: order.orderNumber,
          subtitle: order.customerName,
          badge: order.status.label,
          onClose: onClose,
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              SidePanelField('Order Date', order.orderDate.split('T').first),
              SidePanelField('Quantity', '${order.totalQuantity} pcs'),
              SidePanelField(
                'Gross Weight',
                order.totalWeight.formatGrams(trimTrailingZeros: true),
              ),
              SidePanelField(
                'Rate Status',
                order.isRateLocked ? 'Locked Snapshot' : 'Draft Rate',
              ),
              const Divider(height: 16),
              SidePanelField(
                'Order Total',
                order.orderTotal.formatInr(),
                bold: true,
              ),
              if (order.items.isNotEmpty) ...[
                const Divider(height: 16),
                const Text(
                  'Line Items',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.navy,
                  ),
                ),
                const SizedBox(height: 6),
                for (final item in order.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '${item.productNameSnapshot} • ${item.quantity} pcs • ${item.grossWeight.formatGrams(trimTrailingZeros: true)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            onPressed: () => context.push('/orders/${order.id}'),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open Full Order'),
          ),
        ),
      ],
    );
  }
}

class _OrderStatusChip extends StatelessWidget {
  const _OrderStatusChip({required this.status});

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (status) {
      OrderStatus.draft => (
        AppTheme.champagneGoldSoft,
        const Color(0xFF7C5A1E),
        const Color(0xFFE0C892),
      ),
      OrderStatus.confirmed => (
        const Color(0xFFECFDF5),
        const Color(0xFF065F46),
        const Color(0xFFA7F3D0),
      ),
      OrderStatus.cancelled => (
        const Color(0xFFFEF2F2),
        const Color(0xFF991B1B),
        const Color(0xFFFECACA),
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(
        status.label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}
