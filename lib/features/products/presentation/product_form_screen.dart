import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/core_providers.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/product_providers.dart';
import '../domain/product_models.dart';

class ProductFormScreen extends ConsumerStatefulWidget {
  const ProductFormScreen({super.key, this.productId});

  final String? productId;

  bool get isEditing => productId != null;

  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _skuCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _touchCtrl = TextEditingController();
  final _weightGramsCtrl = TextEditingController();
  final _makingChargeCtrl = TextEditingController();
  final _wastagePctCtrl = TextEditingController();
  final _hsnCtrl = TextEditingController();
  final _gstPctCtrl = TextEditingController();

  String? _categoryId;
  ProductWeightBasis _weightBasis = ProductWeightBasis.gross;
  ProductUnit _defaultUnit = ProductUnit.gram;
  ProductRateBasis _rateBasis = ProductRateBasis.perGram;
  MakingChargeMethod _makingMethod = MakingChargeMethod.perGram;
  bool _trackQuantity = true;
  bool _isActive = true;
  bool _loading = false;
  bool _saving = false;
  bool _dirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isEditing) {
      _loadProduct();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _skuCtrl.dispose();
    _descCtrl.dispose();
    _touchCtrl.dispose();
    _weightGramsCtrl.dispose();
    _makingChargeCtrl.dispose();
    _wastagePctCtrl.dispose();
    _hsnCtrl.dispose();
    _gstPctCtrl.dispose();
    super.dispose();
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _loadProduct() async {
    setState(() => _loading = true);
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final p = await ref
          .read(productRepositoryProvider)
          .getProductById(
            businessId: active.business.id,
            productId: widget.productId!,
          );
      if (p == null) {
        setState(() => _error = 'Product not found.');
        return;
      }
      _nameCtrl.text = p.name;
      _skuCtrl.text = p.sku;
      _descCtrl.text = p.description ?? '';
      _categoryId = p.categoryId;
      _touchCtrl.text = p.defaultTouchX100 == null
          ? ''
          : TouchX100(p.defaultTouchX100!).format();
      _weightGramsCtrl.text = p.defaultPieceWeightMg == null
          ? ''
          : WeightMg(
              p.defaultPieceWeightMg!,
            ).formatGrams(trimTrailingZeros: true).replaceAll(' g', '');
      _weightBasis = p.weightBasis;
      _defaultUnit = p.defaultUnit;
      _rateBasis = p.rateBasis;
      _makingMethod = MakingChargeMethod.fromDbValue(
        p.defaultMakingChargeBasis,
      );
      _makingChargeCtrl.text = p.defaultMakingChargePaise == 0
          ? ''
          : MoneyPaise(
              p.defaultMakingChargePaise,
            ).formatInr(includeSymbol: false).replaceAll(',', '');
      _wastagePctCtrl.text = p.defaultWastagePctX10000 == 0
          ? ''
          : PercentageX10000(
              p.defaultWastagePctX10000,
            ).format().replaceAll('%', '');
      _hsnCtrl.text = p.hsnCode ?? '';
      _gstPctCtrl.text = p.gstRatePctX10000 == null
          ? ''
          : PercentageX10000(p.gstRatePctX10000!).format().replaceAll('%', '');
      _trackQuantity = p.trackQuantity;
      _isActive = p.isActive;
      _dirty = false;
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty || _saving) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard unsaved changes?'),
        content: const Text(
          'You have unsaved product changes. Leaving now will discard them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep Editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return discard ?? false;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_categoryId == null || _categoryId!.isEmpty) {
      setState(() => _error = 'Please select or create a category first.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) throw StateError('No active business selected.');

      final touchX100 = _touchCtrl.text.trim().isEmpty
          ? null
          : TouchX100.parse(_touchCtrl.text).value;
      final weightMg = _weightGramsCtrl.text.trim().isEmpty
          ? null
          : WeightMg.parseGrams(_weightGramsCtrl.text).milligrams;
      final makingPaise = _makingChargeCtrl.text.trim().isEmpty
          ? 0
          : MoneyPaise.parse(_makingChargeCtrl.text).paise;
      final wastagePct = _wastagePctCtrl.text.trim().isEmpty
          ? 0
          : PercentageX10000.parse(_wastagePctCtrl.text).value;
      final gstPct = _gstPctCtrl.text.trim().isEmpty
          ? null
          : PercentageX10000.parse(_gstPctCtrl.text).value;

      final input = ProductInput(
        categoryId: _categoryId!,
        sku: _skuCtrl.text,
        name: _nameCtrl.text,
        description: _descCtrl.text,
        defaultTouchX100: touchX100,
        weightBasis: _weightBasis,
        defaultUnit: _defaultUnit,
        defaultPieceWeightMg: weightMg,
        trackQuantity: _trackQuantity,
        rateBasis: _rateBasis,
        defaultMakingChargePaise: makingPaise,
        defaultMakingChargeBasis: _makingMethod.dbValue,
        defaultWastagePctX10000: wastagePct,
        hsnCode: _hsnCtrl.text,
        gstRatePctX10000: gstPct,
        isActive: _isActive,
      );

      final deviceId = await ref
          .read(appSettingsRepositoryProvider)
          .getValue(AppSettingsRepository.keyDeviceId);
      final repo = ref.read(productRepositoryProvider);

      if (widget.isEditing) {
        await repo.updateProduct(
          businessId: active.business.id,
          productId: widget.productId!,
          input: input,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );
      } else {
        await repo.createProduct(
          businessId: active.business.id,
          input: input,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );
      }

      ref.invalidate(productsListProvider);
      ref.invalidate(productCategoriesProvider);
      ref.invalidate(pendingOutboxCountProvider);
      ref.invalidate(businessAuditLogsProvider);

      _dirty = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.isEditing ? 'Product updated.' : 'Product added.',
            ),
          ),
        );
        context.go('/products');
      }
    } catch (e) {
      setState(() {
        _error = e
            .toString()
            .replaceFirst('Invalid argument(s): ', '')
            .replaceFirst('FormatException: ', '');
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(productCategoriesProvider(true));
    final categories = categoriesAsync.value ?? const <ProductCategory>[];

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          context.pop();
        }
      },
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Form(
                        key: _formKey,
                        onChanged: _markDirty,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'Back',
                                  onPressed: () async {
                                    if (await _confirmDiscard() &&
                                        context.mounted) {
                                      context.pop();
                                    }
                                  },
                                  icon: const Icon(Icons.arrow_back),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    widget.isEditing
                                        ? 'Edit Silver Product'
                                        : 'Add Silver Product',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 24),
                            if (categories.isEmpty &&
                                !categoriesAsync.isLoading) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFF7ED),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFFED7AA),
                                  ),
                                ),
                                child: const Text(
                                  'No product categories exist yet. Go back to Products → Categories and create one before adding products.',
                                  style: TextStyle(color: Color(0xFF9A3412)),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                            if (_error != null) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFFECACA),
                                  ),
                                ),
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    color: Color(0xFF991B1B),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                            TextFormField(
                              controller: _nameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Product Name *',
                                hintText: 'e.g. Sterling Silver Ring',
                              ),
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? 'Product name is required.'
                                  : null,
                            ),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue:
                                  categories.any((c) => c.id == _categoryId)
                                  ? _categoryId
                                  : null,
                              decoration: const InputDecoration(
                                labelText: 'Category *',
                              ),
                              items: [
                                for (final c in categories)
                                  DropdownMenuItem(
                                    value: c.id,
                                    child: Text(
                                      c.isActive
                                          ? c.name
                                          : '${c.name} (Inactive)',
                                    ),
                                  ),
                              ],
                              onChanged: (v) => setState(() {
                                _categoryId = v;
                                _dirty = true;
                              }),
                              validator: (v) => (v == null || v.isEmpty)
                                  ? 'Select a category.'
                                  : null,
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _skuCtrl,
                              decoration: const InputDecoration(
                                labelText: 'SKU / Product Code *',
                                hintText: 'e.g. SR-925-001',
                              ),
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? 'SKU is required.'
                                  : null,
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _descCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Description (optional)',
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Divider(),
                            const SizedBox(height: 12),
                            Text(
                              'Silver Purity, Weight & Pricing Basis',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                SizedBox(
                                  width: 210,
                                  child: DropdownButtonFormField<ProductUnit>(
                                    isExpanded: true,
                                    initialValue: _defaultUnit,
                                    decoration: const InputDecoration(
                                      labelText: 'Default Unit *',
                                    ),
                                    items: [
                                      for (final u in ProductUnit.values)
                                        DropdownMenuItem(
                                          value: u,
                                          child: Text(u.label),
                                        ),
                                    ],
                                    onChanged: (v) {
                                      if (v != null) {
                                        setState(() {
                                          _defaultUnit = v;
                                          _dirty = true;
                                        });
                                      }
                                    },
                                  ),
                                ),
                                SizedBox(
                                  width: 210,
                                  child:
                                      DropdownButtonFormField<
                                        ProductWeightBasis
                                      >(
                                        isExpanded: true,
                                        initialValue: _weightBasis,
                                        decoration: const InputDecoration(
                                          labelText: 'Weight Basis *',
                                        ),
                                        items: [
                                          for (final b
                                              in ProductWeightBasis.values)
                                            DropdownMenuItem(
                                              value: b,
                                              child: Text(b.label),
                                            ),
                                        ],
                                        onChanged: (v) {
                                          if (v != null) {
                                            setState(() {
                                              _weightBasis = v;
                                              _dirty = true;
                                            });
                                          }
                                        },
                                      ),
                                ),
                                SizedBox(
                                  width: 210,
                                  child:
                                      DropdownButtonFormField<ProductRateBasis>(
                                        isExpanded: true,
                                        initialValue: _rateBasis,
                                        decoration: const InputDecoration(
                                          labelText: 'Default Pricing Basis *',
                                        ),
                                        items: [
                                          for (final r
                                              in ProductRateBasis.values)
                                            DropdownMenuItem(
                                              value: r,
                                              child: Text(r.label),
                                            ),
                                        ],
                                        onChanged: (v) {
                                          if (v != null) {
                                            setState(() {
                                              _rateBasis = v;
                                              _dirty = true;
                                            });
                                          }
                                        },
                                      ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                SizedBox(
                                  width: 210,
                                  child: TextFormField(
                                    controller: _touchCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Default Touch (per 1000)',
                                      hintText: 'e.g. 925, 999',
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return null;
                                      }
                                      try {
                                        TouchX100.parse(v);
                                        return null;
                                      } catch (e) {
                                        return 'Enter 0 to 1000.';
                                      }
                                    },
                                  ),
                                ),
                                SizedBox(
                                  width: 210,
                                  child: TextFormField(
                                    controller: _weightGramsCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Default Weight (g)',
                                      hintText: 'Up to 3 decimals',
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return null;
                                      }
                                      try {
                                        final w = WeightMg.parseGrams(v);
                                        if (w.milligrams < 0) {
                                          return 'Cannot be negative.';
                                        }
                                        return null;
                                      } on FormatException catch (e) {
                                        return e.message;
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                SizedBox(
                                  width: 210,
                                  child:
                                      DropdownButtonFormField<
                                        MakingChargeMethod
                                      >(
                                        isExpanded: true,
                                        initialValue: _makingMethod,
                                        decoration: const InputDecoration(
                                          labelText: 'Making Charge Basis',
                                        ),
                                        items: [
                                          for (final m
                                              in MakingChargeMethod.values)
                                            DropdownMenuItem(
                                              value: m,
                                              child: Text(m.label),
                                            ),
                                        ],
                                        onChanged: (v) {
                                          if (v != null) {
                                            setState(() {
                                              _makingMethod = v;
                                              _dirty = true;
                                            });
                                          }
                                        },
                                      ),
                                ),
                                SizedBox(
                                  width: 210,
                                  child: TextFormField(
                                    controller: _makingChargeCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Making Charge (INR)',
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return null;
                                      }
                                      try {
                                        final m = MoneyPaise.parse(v);
                                        if (m.paise < 0) {
                                          return 'Cannot be negative.';
                                        }
                                        return null;
                                      } on FormatException catch (e) {
                                        return e.message;
                                      }
                                    },
                                  ),
                                ),
                                SizedBox(
                                  width: 180,
                                  child: TextFormField(
                                    controller: _wastagePctCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Wastage %',
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return null;
                                      }
                                      try {
                                        final p = PercentageX10000.parse(v);
                                        if (p.value < 0 ||
                                            p.value >
                                                PercentageX10000.hundredPct) {
                                          return '0% to 100%.';
                                        }
                                        return null;
                                      } on FormatException catch (e) {
                                        return e.message;
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                SizedBox(
                                  width: 210,
                                  child: TextFormField(
                                    controller: _hsnCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'HSN Code (optional)',
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 180,
                                  child: TextFormField(
                                    controller: _gstPctCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'GST Rate % (optional)',
                                      helperText: 'Confirm rate with CA',
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return null;
                                      }
                                      try {
                                        final p = PercentageX10000.parse(v);
                                        if (p.value < 0 ||
                                            p.value >
                                                PercentageX10000.hundredPct) {
                                          return '0% to 100%.';
                                        }
                                        return null;
                                      } on FormatException catch (e) {
                                        return e.message;
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Track Quantity (pieces)'),
                              value: _trackQuantity,
                              onChanged: (v) => setState(() {
                                _trackQuantity = v;
                                _dirty = true;
                              }),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Active Product'),
                              value: _isActive,
                              onChanged: (v) => setState(() {
                                _isActive = v;
                                _dirty = true;
                              }),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                OutlinedButton(
                                  onPressed: _saving
                                      ? null
                                      : () async {
                                          if (await _confirmDiscard() &&
                                              context.mounted) {
                                            context.pop();
                                          }
                                        },
                                  child: const Text('Cancel'),
                                ),
                                const SizedBox(width: 12),
                                FilledButton.icon(
                                  onPressed: _saving ? null : _save,
                                  icon: _saving
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.save_outlined),
                                  label: Text(
                                    widget.isEditing
                                        ? 'Save Changes'
                                        : 'Create Product',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
