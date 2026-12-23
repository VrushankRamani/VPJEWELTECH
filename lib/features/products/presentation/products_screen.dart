import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/product_providers.dart';
import '../domain/product_models.dart';

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});

  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  String? _selectedCategoryId;
  ProductStatusFilter _statusFilter = ProductStatusFilter.active;
  ProductSortOption _sortOption = ProductSortOption.nameAsc;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  ProductListQuery get _query => (
    searchQuery: _searchQuery,
    categoryId: _selectedCategoryId,
    statusFilter: _statusFilter,
    sortOption: _sortOption,
  );

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const Material(
            color: Colors.white,
            child: TabBar(
              tabs: [
                Tab(text: 'Products'),
                Tab(text: 'Categories'),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: TabBarView(
              children: [
                _ProductsTab(
                  searchCtrl: _searchCtrl,
                  query: _query,
                  onSearchChanged: (v) => setState(() => _searchQuery = v),
                  onCategoryChanged: (v) =>
                      setState(() => _selectedCategoryId = v),
                  onStatusChanged: (v) => setState(() => _statusFilter = v),
                  onSortChanged: (v) => setState(() => _sortOption = v),
                  onClearFilters: () {
                    _searchCtrl.clear();
                    setState(() {
                      _searchQuery = '';
                      _selectedCategoryId = null;
                      _statusFilter = ProductStatusFilter.active;
                    });
                  },
                ),
                const _CategoriesTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductsTab extends ConsumerWidget {
  const _ProductsTab({
    required this.searchCtrl,
    required this.query,
    required this.onSearchChanged,
    required this.onCategoryChanged,
    required this.onStatusChanged,
    required this.onSortChanged,
    required this.onClearFilters,
  });

  final TextEditingController searchCtrl;
  final ProductListQuery query;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String?> onCategoryChanged;
  final ValueChanged<ProductStatusFilter> onStatusChanged;
  final ValueChanged<ProductSortOption> onSortChanged;
  final VoidCallback onClearFilters;

  Future<void> _toggleProductActive(
    BuildContext context,
    WidgetRef ref,
    Product product,
  ) async {
    final willActivate = !product.isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(willActivate ? 'Activate Product?' : 'Deactivate Product?'),
        content: Text(
          willActivate
              ? '${product.name} will be active for future orders and billing.'
              : '${product.name} will be hidden from active product lists without deleting any history.',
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
        .read(productRepositoryProvider)
        .setProductActive(
          businessId: active.business.id,
          productId: product.id,
          isActive: willActivate,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );
    ref.invalidate(productsListProvider);
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final productsAsync = ref.watch(productsListProvider(query));
    final categoriesAsync = ref.watch(productCategoriesProvider(true));
    final categories = categoriesAsync.value ?? const <ProductCategory>[];
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    final searchField = TextField(
      controller: searchCtrl,
      onChanged: onSearchChanged,
      decoration: InputDecoration(
        hintText: 'Search product name, SKU, or category...',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: query.searchQuery.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  searchCtrl.clear();
                  onSearchChanged('');
                },
              )
            : null,
      ),
    );

    final categoryDropdown = DropdownButtonFormField<String?>(
      isExpanded: true,
      initialValue: categories.any((c) => c.id == query.categoryId)
          ? query.categoryId
          : null,
      decoration: const InputDecoration(labelText: 'Category'),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('All Categories'),
        ),
        for (final c in categories)
          DropdownMenuItem<String?>(
            value: c.id,
            child: Text(c.name, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onCategoryChanged,
    );

    final statusDropdown = DropdownButtonFormField<ProductStatusFilter>(
      isExpanded: true,
      initialValue: query.statusFilter,
      decoration: const InputDecoration(labelText: 'Status'),
      items: [
        for (final f in ProductStatusFilter.values)
          DropdownMenuItem(value: f, child: Text(f.label)),
      ],
      onChanged: (v) {
        if (v != null) onStatusChanged(v);
      },
    );

    final sortDropdown = DropdownButtonFormField<ProductSortOption>(
      isExpanded: true,
      initialValue: query.sortOption,
      decoration: const InputDecoration(labelText: 'Sort By'),
      items: [
        for (final s in ProductSortOption.values)
          DropdownMenuItem(value: s, child: Text(s.label)),
      ],
      onChanged: (v) {
        if (v != null) onSortChanged(v);
      },
    );

    final addButton = FilledButton.icon(
      onPressed: () => context.push('/products/new'),
      icon: const Icon(Icons.add, size: 18),
      label: const Text('Add Product'),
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
                const SizedBox(width: 10),
                SizedBox(width: 180, child: categoryDropdown),
                const SizedBox(width: 10),
                SizedBox(width: 130, child: statusDropdown),
                const SizedBox(width: 10),
                SizedBox(width: 170, child: sortDropdown),
                const SizedBox(width: 10),
                addButton,
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                searchField,
                const SizedBox(height: 8),
                categoryDropdown,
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
            child: productsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorStateView(
                message: 'Could not load products: $err',
                onRetry: () => ref.invalidate(productsListProvider(query)),
              ),
              data: (products) {
                if (products.isEmpty) {
                  final hasFilters =
                      query.searchQuery.trim().isNotEmpty ||
                      query.categoryId != null ||
                      query.statusFilter != ProductStatusFilter.active;
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.category_outlined,
                              size: 44,
                              color: Color(0xFF64748B),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              hasFilters
                                  ? 'No matching products'
                                  : 'No products yet',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              hasFilters
                                  ? 'Adjust your filters or add a new silver product.'
                                  : 'Create a category first, then add silver products with SKU, touch, and unit.',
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
                                  onPressed: () =>
                                      context.push('/products/new'),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Add Product'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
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
                          columns: const [
                            DataColumn(label: Text('Product Name')),
                            DataColumn(label: Text('SKU')),
                            DataColumn(label: Text('Category')),
                            DataColumn(label: Text('Default Touch')),
                            DataColumn(label: Text('Default Unit')),
                            DataColumn(label: Text('Status')),
                            DataColumn(label: Text('Actions')),
                          ],
                          rows: [
                            for (final p in products)
                              DataRow(
                                cells: [
                                  DataCell(
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(p.sku)),
                                  DataCell(Text(p.categoryName)),
                                  DataCell(
                                    Text(
                                      p.defaultTouchX100 == null
                                          ? '—'
                                          : '${TouchX100(p.defaultTouchX100!).format()} / 1000',
                                    ),
                                  ),
                                  DataCell(Text(p.defaultUnit.label)),
                                  DataCell(_ActiveBadge(isActive: p.isActive)),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Edit product',
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 18,
                                          ),
                                          onPressed: () => context.push(
                                            '/products/${p.id}/edit',
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: p.isActive
                                              ? 'Deactivate product'
                                              : 'Activate product',
                                          icon: Icon(
                                            p.isActive
                                                ? Icons.pause_circle_outline
                                                : Icons.play_circle_outline,
                                            size: 18,
                                          ),
                                          onPressed: () => _toggleProductActive(
                                            context,
                                            ref,
                                            p,
                                          ),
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
                  itemCount: products.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final p = products[index];
                    return Card(
                      child: ListTile(
                        onTap: () => context.push('/products/${p.id}/edit'),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            _ActiveBadge(isActive: p.isActive),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'SKU: ${p.sku} • ${p.categoryName}'
                            '${p.defaultTouchX100 != null ? ' • Touch ${TouchX100(p.defaultTouchX100!).format()}' : ''}'
                            ' • ${p.defaultUnit.dbValue}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: p.isActive ? 'Deactivate' : 'Activate',
                          icon: Icon(
                            p.isActive
                                ? Icons.pause_circle_outline
                                : Icons.play_circle_outline,
                          ),
                          onPressed: () =>
                              _toggleProductActive(context, ref, p),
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

class _CategoriesTab extends ConsumerWidget {
  const _CategoriesTab();

  Future<void> _showCategoryDialog(
    BuildContext context,
    WidgetRef ref, {
    ProductCategory? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Category' : 'Edit Category'),
          content: SizedBox(
            width: 380,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (error != null) ...[
                    Text(
                      error!,
                      style: const TextStyle(color: Color(0xFF991B1B)),
                    ),
                    const SizedBox(height: 8),
                  ],
                  TextFormField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Category Name *',
                      hintText: 'e.g. Silver Rings, Chains, Anklets',
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Enter category name.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                  ),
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
                if (!formKey.currentState!.validate()) return;
                try {
                  final active = await ref.read(activeBusinessProvider.future);
                  if (active == null) return;
                  final deviceId = await ref
                      .read(appSettingsRepositoryProvider)
                      .getValue(AppSettingsRepository.keyDeviceId);
                  final input = ProductCategoryInput(
                    name: nameCtrl.text,
                    description: descCtrl.text,
                    isActive: existing?.isActive ?? true,
                  );
                  if (existing == null) {
                    await ref
                        .read(productRepositoryProvider)
                        .createCategory(
                          businessId: active.business.id,
                          input: input,
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                  } else {
                    await ref
                        .read(productRepositoryProvider)
                        .updateCategory(
                          businessId: active.business.id,
                          categoryId: existing.id,
                          input: input,
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                  }
                  ref.invalidate(productCategoriesProvider);
                  ref.invalidate(productsListProvider);
                  ref.invalidate(pendingOutboxCountProvider);
                  ref.invalidate(businessAuditLogsProvider);
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                } catch (e) {
                  setDialogState(() {
                    error = e.toString().replaceFirst(
                      'Invalid argument(s): ',
                      '',
                    );
                  });
                }
              },
              child: Text(existing == null ? 'Create' : 'Save'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
  }

  Future<void> _toggleCategoryActive(
    BuildContext context,
    WidgetRef ref,
    ProductCategory category,
  ) async {
    final willActivate = !category.isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          willActivate ? 'Activate Category?' : 'Deactivate Category?',
        ),
        content: Text(
          willActivate
              ? '${category.name} will be selectable when adding new products.'
              : '${category.name} will be deactivated without removing linked products.',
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
        .read(productRepositoryProvider)
        .setCategoryActive(
          businessId: active.business.id,
          categoryId: category.id,
          isActive: willActivate,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );
    ref.invalidate(productCategoriesProvider);
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoriesAsync = ref.watch(productCategoriesProvider(true));

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Organize silver items with custom business categories.',
                  style: TextStyle(color: Color(0xFF475569)),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => _showCategoryDialog(context, ref),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Category'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: categoriesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorStateView(
                message: 'Could not load categories: $err',
                onRetry: () => ref.invalidate(productCategoriesProvider(true)),
              ),
              data: (categories) {
                if (categories.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'No categories yet. Add categories such as Rings, Chains, Anklets, or Coins.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: () =>
                                  _showCategoryDialog(context, ref),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Add Category'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: categories.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final cat = categories[index];
                    return Card(
                      child: ListTile(
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                cat.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            _ActiveBadge(isActive: cat.isActive),
                          ],
                        ),
                        subtitle: Text(
                          [
                            '${cat.productCount} product(s)',
                            if (cat.description != null) cat.description!,
                          ].join(' • '),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Edit category',
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () => _showCategoryDialog(
                                context,
                                ref,
                                existing: cat,
                              ),
                            ),
                            IconButton(
                              tooltip: cat.isActive ? 'Deactivate' : 'Activate',
                              icon: Icon(
                                cat.isActive
                                    ? Icons.pause_circle_outline
                                    : Icons.play_circle_outline,
                                size: 18,
                              ),
                              onPressed: () =>
                                  _toggleCategoryActive(context, ref, cat),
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

class _ActiveBadge extends StatelessWidget {
  const _ActiveBadge({required this.isActive});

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
