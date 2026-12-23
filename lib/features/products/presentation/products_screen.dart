import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/product.dart';
import '../../../shared/repositories/product_repository.dart';
import '../../business_setup/application/business_providers.dart';
import '../application/product_providers.dart';

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});

  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _showCategoryDialog({ProductCategory? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Category' : 'Edit Category'),
          content: SizedBox(
            width: 420,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Category Name *',
                    ),
                    validator: (v) => AppValidators.requiredText(
                      v,
                      fieldName: 'Category name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                    maxLines: 2,
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(dialogCtx).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final businessId = ref.read(activeBusinessIdProvider).value;
                if (businessId == null) return;
                try {
                  final owner = await ref
                      .read(businessRepositoryProvider)
                      .getLocalOwnerProfile();
                  final repo = ref.read(productRepositoryProvider);
                  if (existing == null) {
                    await repo.createCategory(
                      ProductCategoryInput(
                        businessId: businessId,
                        name: nameCtrl.text,
                        description: descCtrl.text,
                      ),
                      actorProfileId: owner?.id,
                    );
                  } else {
                    await repo.updateCategory(
                      existing.copyWith(
                        name: nameCtrl.text.trim(),
                        description: descCtrl.text.trim().isEmpty
                            ? null
                            : descCtrl.text.trim(),
                      ),
                      actorProfileId: owner?.id,
                    );
                  }
                  ref.invalidate(productCategoriesProvider);
                  ref.invalidate(syncHealthProvider);
                  ref.invalidate(auditLogCountProvider);
                  if (!dialogCtx.mounted) return;
                  Navigator.of(dialogCtx).pop();
                } catch (e) {
                  setDialogState(
                    () =>
                        error = 'Could not save category (must be unique): $e',
                  );
                }
              },
              child: Text(existing == null ? 'Save' : 'Update'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
  }

  Future<void> _showProductDialog({Product? existing}) async {
    final categories = ref.read(productCategoriesProvider).value ?? const [];
    final formKey = GlobalKey<FormState>();

    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final skuCtrl = TextEditingController(text: existing?.sku ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final imageCtrl = TextEditingController(text: existing?.imagePath ?? '');
    final touchCtrl = TextEditingController(
      text: existing?.defaultTouchScaled == null
          ? ''
          : Touch.fromScaled(
              existing!.defaultTouchScaled!,
            ).toPerThousandDecimal().toString(),
    );
    final pieceWtCtrl = TextEditingController(
      text: existing?.defaultPieceWeightMg == null
          ? ''
          : Weight.fromMilligrams(
              existing!.defaultPieceWeightMg!,
            ).toGramsDecimal().toString(),
    );
    final makingCtrl = TextEditingController(
      text: existing == null
          ? '0'
          : existing.defaultMakingChargeMode == MakingChargeMode.percent
          ? PercentageBps.fromBps(
              existing.defaultMakingChargeBps,
            ).toPercentDecimal().toString()
          : Money.fromPaise(
              existing.defaultMakingChargePaise,
            ).toRupeesDecimal().toString(),
    );

    String? categoryId = existing?.categoryId;
    var weightBasis = existing?.weightBasis ?? WeightBasis.gross;
    var unit = existing?.defaultUnit ?? ProductUnit.gram;
    var rateBasis = existing?.defaultRateBasis ?? RateBasis.perGram;
    var makingMode =
        existing?.defaultMakingChargeMode ?? MakingChargeMode.perGram;
    var trackQty = existing?.trackQuantity ?? true;
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Product' : 'Edit Product'),
          content: SizedBox(
            width: 680,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: 220,
                          child: TextFormField(
                            controller: skuCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'SKU / Code (optional)',
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 420,
                          child: TextFormField(
                            controller: nameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Product Name *',
                            ),
                            validator: (v) => AppValidators.requiredText(
                              v,
                              fieldName: 'Product name',
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 220,
                          child: DropdownButtonFormField<String?>(
                            initialValue:
                                categories.any((c) => c.id == categoryId)
                                ? categoryId
                                : null,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Category',
                            ),
                            items: [
                              const DropdownMenuItem<String?>(
                                value: null,
                                child: Text('Uncategorized'),
                              ),
                              for (final cat in categories)
                                DropdownMenuItem<String?>(
                                  value: cat.id,
                                  child: Text(
                                    cat.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) =>
                                setDialogState(() => categoryId = v),
                          ),
                        ),
                        SizedBox(
                          width: 205,
                          child: TextFormField(
                            controller: touchCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Default Touch (0.01–1000)',
                              hintText: 'e.g. 925 or 999',
                            ),
                            validator: AppValidators.optionalTouchPerThousand,
                          ),
                        ),
                        SizedBox(
                          width: 205,
                          child: TextFormField(
                            controller: pieceWtCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Piece Weight (g, optional)',
                            ),
                            validator: (v) =>
                                AppValidators.optionalNonNegativeAmount(
                                  v,
                                  fieldName: 'Piece weight',
                                ),
                          ),
                        ),
                        SizedBox(
                          width: 210,
                          child: DropdownButtonFormField<WeightBasis>(
                            initialValue: weightBasis,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Weight Basis',
                            ),
                            items: [
                              for (final b in WeightBasis.values)
                                DropdownMenuItem(
                                  value: b,
                                  child: Text(
                                    b.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setDialogState(() => weightBasis = v);
                              }
                            },
                          ),
                        ),
                        SizedBox(
                          width: 210,
                          child: DropdownButtonFormField<ProductUnit>(
                            initialValue: unit,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Default Unit',
                            ),
                            items: [
                              for (final u in ProductUnit.values)
                                DropdownMenuItem(
                                  value: u,
                                  child: Text(
                                    u.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) setDialogState(() => unit = v);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 210,
                          child: DropdownButtonFormField<RateBasis>(
                            initialValue: rateBasis,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Rate Basis',
                            ),
                            items: [
                              for (final r in RateBasis.values)
                                DropdownMenuItem(
                                  value: r,
                                  child: Text(
                                    r.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setDialogState(() => rateBasis = v);
                              }
                            },
                          ),
                        ),
                        SizedBox(
                          width: 315,
                          child: DropdownButtonFormField<MakingChargeMode>(
                            initialValue: makingMode,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Making Charge Mode',
                            ),
                            items: [
                              for (final m in MakingChargeMode.values)
                                DropdownMenuItem(
                                  value: m,
                                  child: Text(
                                    m.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setDialogState(() => makingMode = v);
                              }
                            },
                          ),
                        ),
                        SizedBox(
                          width: 315,
                          child: TextFormField(
                            controller: makingCtrl,
                            decoration: InputDecoration(
                              labelText: makingMode == MakingChargeMode.percent
                                  ? 'Default Making Charge (%)'
                                  : 'Default Making Charge (₹)',
                            ),
                            validator: makingMode == MakingChargeMode.percent
                                ? AppValidators.nonNegativePercent
                                : (v) =>
                                      AppValidators.optionalNonNegativeAmount(
                                        v,
                                        fieldName: 'Making charge',
                                      ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: imageCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Product Image Path (optional)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: descCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Description (optional)',
                      ),
                      maxLines: 2,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Track quantity (pieces)'),
                      value: trackQty,
                      onChanged: (v) => setDialogState(() => trackQty = v),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(dialogCtx).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final businessId = ref.read(activeBusinessIdProvider).value;
                if (businessId == null) return;
                try {
                  final bRepo = ref.read(businessRepositoryProvider);
                  final owner = await bRepo.getLocalOwnerProfile();
                  final settings = await bRepo.getSettings(businessId);
                  final rounding =
                      settings?.roundingPolicy ?? RoundingPolicy.halfUp;

                  final touchScaled = touchCtrl.text.trim().isEmpty
                      ? null
                      : Touch.fromPerThousandString(touchCtrl.text).scaled;
                  final pieceWeightMg = pieceWtCtrl.text.trim().isEmpty
                      ? null
                      : Weight.fromGramsString(
                          pieceWtCtrl.text,
                          policy: rounding,
                        ).milligrams;

                  final makingPaise =
                      makingMode == MakingChargeMode.percent ||
                          makingCtrl.text.trim().isEmpty
                      ? 0
                      : Money.fromRupeesString(
                          makingCtrl.text,
                          policy: rounding,
                        ).paise;
                  final makingBps =
                      makingMode != MakingChargeMode.percent ||
                          makingCtrl.text.trim().isEmpty
                      ? 0
                      : PercentageBps.fromPercentString(makingCtrl.text).bps;

                  final pRepo = ref.read(productRepositoryProvider);
                  if (existing == null) {
                    await pRepo.createProduct(
                      ProductInput(
                        businessId: businessId,
                        categoryId: categoryId,
                        sku: skuCtrl.text,
                        name: nameCtrl.text,
                        description: descCtrl.text,
                        imagePath: imageCtrl.text,
                        defaultTouchScaled: touchScaled,
                        weightBasis: weightBasis,
                        defaultUnit: unit,
                        trackQuantity: trackQty,
                        defaultPieceWeightMg: pieceWeightMg,
                        defaultRateBasis: rateBasis,
                        defaultMakingChargeMode: makingMode,
                        defaultMakingChargePaise: makingPaise,
                        defaultMakingChargeBps: makingBps,
                      ),
                      actorProfileId: owner?.id,
                    );
                  } else {
                    await pRepo.updateProduct(
                      existing.copyWith(
                        categoryId: categoryId,
                        clearCategory: categoryId == null,
                        sku: skuCtrl.text,
                        clearSku: skuCtrl.text.trim().isEmpty,
                        name: nameCtrl.text.trim(),
                        description: descCtrl.text.trim().isEmpty
                            ? null
                            : descCtrl.text.trim(),
                        imagePath: imageCtrl.text.trim().isEmpty
                            ? null
                            : imageCtrl.text.trim(),
                        defaultTouchScaled: touchScaled,
                        clearTouch: touchScaled == null,
                        weightBasis: weightBasis,
                        defaultUnit: unit,
                        trackQuantity: trackQty,
                        defaultPieceWeightMg: pieceWeightMg,
                        clearPieceWeight: pieceWeightMg == null,
                        defaultRateBasis: rateBasis,
                        defaultMakingChargeMode: makingMode,
                        defaultMakingChargePaise: makingPaise,
                        defaultMakingChargeBps: makingBps,
                      ),
                      actorProfileId: owner?.id,
                    );
                  }

                  ref.invalidate(productsListProvider);
                  ref.invalidate(syncHealthProvider);
                  ref.invalidate(auditLogCountProvider);
                  if (!dialogCtx.mounted) return;
                  Navigator.of(dialogCtx).pop();
                } catch (e) {
                  setDialogState(
                    () => error =
                        'Could not save product (SKU must be unique): $e',
                  );
                }
              },
              child: Text(existing == null ? 'Save Product' : 'Update'),
            ),
          ],
        ),
      ),
    );

    for (final c in [
      nameCtrl,
      skuCtrl,
      descCtrl,
      imageCtrl,
      touchCtrl,
      pieceWtCtrl,
      makingCtrl,
    ]) {
      c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(productFilterProvider);
    final categoriesAsync = ref.watch(productCategoriesProvider);
    final productsAsync = ref.watch(productsListProvider);
    final categories = categoriesAsync.value ?? const [];
    final categoryNames = {for (final c in categories) c.id: c.name};

    return Column(
      children: [
        TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Products'),
            Tab(text: 'Categories'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              // Products tab
              Padding(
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
                          width: 280,
                          child: TextField(
                            controller: _searchCtrl,
                            decoration: const InputDecoration(
                              hintText: 'Search product or SKU...',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (v) => ref
                                .read(productFilterProvider.notifier)
                                .setSearch(v),
                          ),
                        ),
                        SizedBox(
                          width: 210,
                          child: DropdownButtonFormField<String?>(
                            initialValue: filter.categoryId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Category',
                            ),
                            items: [
                              const DropdownMenuItem<String?>(
                                value: null,
                                child: Text('All categories'),
                              ),
                              for (final cat in categories)
                                DropdownMenuItem<String?>(
                                  value: cat.id,
                                  child: Text(
                                    cat.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) => ref
                                .read(productFilterProvider.notifier)
                                .setCategory(v),
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('Active'),
                          selected: filter.isActive == true,
                          onSelected: (_) => ref
                              .read(productFilterProvider.notifier)
                              .setActiveFilter(true),
                        ),
                        ChoiceChip(
                          label: const Text('Inactive'),
                          selected: filter.isActive == false,
                          onSelected: (_) => ref
                              .read(productFilterProvider.notifier)
                              .setActiveFilter(false),
                        ),
                        ChoiceChip(
                          label: const Text('All'),
                          selected: filter.isActive == null,
                          onSelected: (_) => ref
                              .read(productFilterProvider.notifier)
                              .setActiveFilter(null),
                        ),
                        FilledButton.icon(
                          onPressed: () => _showProductDialog(),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add Product'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: productsAsync.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) =>
                            Center(child: Text('Error loading products: $e')),
                        data: (products) {
                          if (products.isEmpty) {
                            return const Center(
                              child: Text('No products found.'),
                            );
                          }
                          return ListView.separated(
                            itemCount: products.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, idx) {
                              final p = products[idx];
                              final touchText = p.defaultTouchScaled == null
                                  ? '—'
                                  : Touch.fromScaled(
                                      p.defaultTouchScaled!,
                                    ).toPerThousandDecimal().toString();
                              final makingText =
                                  p.defaultMakingChargeMode ==
                                      MakingChargeMode.percent
                                  ? AppFormatters.percentFromBps(
                                      p.defaultMakingChargeBps,
                                    )
                                  : AppFormatters.money(
                                      Money.fromPaise(
                                        p.defaultMakingChargePaise,
                                      ),
                                    );
                              return Card(
                                child: ListTile(
                                  title: Text(
                                    p.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    [
                                      if (p.sku != null) 'SKU: ${p.sku}',
                                      categoryNames[p.categoryId] ??
                                          'Uncategorized',
                                      'Touch: $touchText',
                                      'Unit: ${p.defaultUnit.dbValue}',
                                      'Making: $makingText',
                                      if (!p.isActive) 'Inactive',
                                    ].join(' • '),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Edit',
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                        ),
                                        onPressed: () =>
                                            _showProductDialog(existing: p),
                                      ),
                                      IconButton(
                                        tooltip: p.isActive
                                            ? 'Deactivate'
                                            : 'Reactivate',
                                        icon: Icon(
                                          p.isActive
                                              ? Icons.visibility_off_outlined
                                              : Icons.restore_outlined,
                                          size: 18,
                                          color: p.isActive
                                              ? null
                                              : AppTheme.success,
                                        ),
                                        onPressed: () async {
                                          final owner = await ref
                                              .read(businessRepositoryProvider)
                                              .getLocalOwnerProfile();
                                          await ref
                                              .read(productRepositoryProvider)
                                              .setProductActive(
                                                businessId: p.businessId,
                                                productId: p.id,
                                                isActive: !p.isActive,
                                                actorProfileId: owner?.id,
                                              );
                                          ref.invalidate(productsListProvider);
                                          ref.invalidate(syncHealthProvider);
                                        },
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
              ),

              // Categories tab
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: () => _showCategoryDialog(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add Category'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: categoriesAsync.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) =>
                            Center(child: Text('Error loading categories: $e')),
                        data: (cats) {
                          if (cats.isEmpty) {
                            return const Center(
                              child: Text('No categories yet.'),
                            );
                          }
                          return ListView.separated(
                            itemCount: cats.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, idx) {
                              final c = cats[idx];
                              return Card(
                                child: ListTile(
                                  title: Text(
                                    c.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    [
                                      if (c.description != null) c.description!,
                                      c.isActive ? 'Active' : 'Inactive',
                                    ].join(' • '),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Edit',
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                        ),
                                        onPressed: () =>
                                            _showCategoryDialog(existing: c),
                                      ),
                                      IconButton(
                                        tooltip: c.isActive
                                            ? 'Deactivate'
                                            : 'Reactivate',
                                        icon: Icon(
                                          c.isActive
                                              ? Icons.visibility_off_outlined
                                              : Icons.restore_outlined,
                                          size: 18,
                                        ),
                                        onPressed: () async {
                                          final owner = await ref
                                              .read(businessRepositoryProvider)
                                              .getLocalOwnerProfile();
                                          await ref
                                              .read(productRepositoryProvider)
                                              .setCategoryActive(
                                                businessId: c.businessId,
                                                categoryId: c.id,
                                                isActive: !c.isActive,
                                                actorProfileId: owner?.id,
                                              );
                                          ref.invalidate(
                                            productCategoriesProvider,
                                          );
                                          ref.invalidate(syncHealthProvider);
                                        },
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
              ),
            ],
          ),
        ),
      ],
    );
  }
}
