import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../customers/application/customer_providers.dart';
import '../../customers/domain/customer_models.dart';
import '../../products/application/product_providers.dart';
import '../../products/domain/product_models.dart';
import '../../silver_rates/application/silver_rate_providers.dart';
import '../../silver_rates/domain/silver_rate_models.dart';
import '../application/order_providers.dart';
import '../domain/order_calculator.dart';
import '../domain/order_models.dart';

class _DraftLine {
  _DraftLine({
    required this.product,
    required this.quantity,
    required this.grossWeightMg,
    required this.touchX100,
    required this.pricingBasis,
    this.unitPricePaise,
    this.notes,
  });

  Product product;
  int quantity;
  int grossWeightMg;
  int? touchX100;
  ProductRateBasis pricingBasis;
  int? unitPricePaise;
  String? notes;

  OrderLineInput toInput() => OrderLineInput(
    productId: product.id,
    quantity: quantity,
    grossWeightMg: grossWeightMg,
    touchX100: touchX100,
    pricingBasis: pricingBasis,
    unitPricePaise: unitPricePaise,
    notes: notes,
  );
}

class OrderFormScreen extends ConsumerStatefulWidget {
  const OrderFormScreen({super.key, this.orderId});

  final String? orderId;
  bool get isEditing => orderId != null;

  @override
  ConsumerState<OrderFormScreen> createState() => _OrderFormScreenState();
}

class _OrderFormScreenState extends ConsumerState<OrderFormScreen> {
  final _overrideRateCtrl = TextEditingController();
  final _overrideReasonCtrl = TextEditingController();
  final _customerNotesCtrl = TextEditingController();
  final _internalNotesCtrl = TextEditingController();

  String? _customerId;
  OrderRatePolicy _ratePolicy = OrderRatePolicy.atOrderConfirmation;
  bool _manualOverride = false;
  DateTime _orderDate = DateTime.now();
  DateTime? _expectedDate;
  final List<_DraftLine> _lines = [];

  bool _loadingExisting = false;
  bool _saving = false;
  bool _dirty = false;
  String? _error;
  WholesaleOrder? _loadedDraft;

  @override
  void initState() {
    super.initState();
    if (widget.isEditing) {
      _loadExistingDraft();
    }
  }

  @override
  void dispose() {
    _overrideRateCtrl.dispose();
    _overrideReasonCtrl.dispose();
    _customerNotesCtrl.dispose();
    _internalNotesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExistingDraft() async {
    setState(() => _loadingExisting = true);
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final order = await ref
          .read(orderRepositoryProvider)
          .getOrderById(
            businessId: active.business.id,
            orderId: widget.orderId!,
          );
      if (order == null || order.status != OrderStatus.draft) {
        setState(() => _error = 'Only existing draft orders can be edited.');
        return;
      }

      final products = await ref
          .read(productRepositoryProvider)
          .listProducts(
            businessId: active.business.id,
            statusFilter: ProductStatusFilter.all,
          );
      final productMap = {for (final p in products) p.id: p};

      _loadedDraft = order;
      _customerId = order.customerId;
      _ratePolicy = order.ratePolicy;
      _manualOverride = order.isManualRateOverride;
      if (_manualOverride && order.appliedSellingRatePaisePerKg != null) {
        _overrideRateCtrl.text = MoneyPaise(
          order.appliedSellingRatePaisePerKg!,
        ).formatInr(includeSymbol: false).replaceAll(',', '');
      }
      _overrideReasonCtrl.text = order.rateOverrideReason ?? '';
      _customerNotesCtrl.text = order.customerInstructions ?? '';
      _internalNotesCtrl.text = order.internalNotes ?? '';
      _orderDate = DateTime.tryParse(order.orderDate) ?? DateTime.now();
      _expectedDate = order.expectedCompletionDate == null
          ? null
          : DateTime.tryParse(order.expectedCompletionDate!);

      _lines.clear();
      for (final item in order.items) {
        final product = productMap[item.productId];
        if (product != null) {
          _lines.add(
            _DraftLine(
              product: product,
              quantity: item.quantity,
              grossWeightMg: item.grossWeightMg,
              touchX100: item.touchX100,
              pricingBasis: item.pricingBasis,
              unitPricePaise: item.unitPricePaise,
              notes: item.notes,
            ),
          );
        }
      }
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loadingExisting = false);
    }
  }

  Future<void> _addOrEditLine(List<Product> products, {int? editIndex}) async {
    if (products.isEmpty) {
      setState(
        () => _error =
            'No active products available. Add a product in Products first.',
      );
      return;
    }

    final existing = editIndex == null ? null : _lines[editIndex];
    var selectedProduct = existing?.product ?? products.first;
    final qtyCtrl = TextEditingController(
      text: existing == null ? '1' : existing.quantity.toString(),
    );
    final weightCtrl = TextEditingController(
      text: existing == null
          ? ''
          : WeightMg(
              existing.grossWeightMg,
            ).formatGrams(trimTrailingZeros: true).replaceAll(' g', ''),
    );
    final touchCtrl = TextEditingController(
      text: existing?.touchX100 != null
          ? TouchX100(existing!.touchX100!).format()
          : (selectedProduct.defaultTouchX100 != null
                ? TouchX100(selectedProduct.defaultTouchX100!).format()
                : ''),
    );
    final piecePriceCtrl = TextEditingController(
      text: existing?.unitPricePaise == null
          ? ''
          : MoneyPaise(
              existing!.unitPricePaise!,
            ).formatInr(includeSymbol: false).replaceAll(',', ''),
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    var pricingBasis = existing?.pricingBasis ?? selectedProduct.rateBasis;
    final formKey = GlobalKey<FormState>();

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Product Line' : 'Edit Line'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: selectedProduct.id,
                      decoration: const InputDecoration(labelText: 'Product *'),
                      items: [
                        for (final p in products)
                          DropdownMenuItem(
                            value: p.id,
                            child: Text(
                              '${p.name} (${p.sku})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) {
                        if (id == null) return;
                        final picked = products.firstWhere((p) => p.id == id);
                        setDialogState(() {
                          selectedProduct = picked;
                          pricingBasis = picked.rateBasis;
                          touchCtrl.text = picked.defaultTouchX100 == null
                              ? ''
                              : TouchX100(picked.defaultTouchX100!).format();
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<ProductRateBasis>(
                      isExpanded: true,
                      initialValue: pricingBasis,
                      decoration: const InputDecoration(
                        labelText: 'Pricing Basis *',
                      ),
                      items: [
                        for (final b in ProductRateBasis.values)
                          DropdownMenuItem(value: b, child: Text(b.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) setDialogState(() => pricingBasis = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Quantity'),
                      validator: (v) {
                        final parsed = int.tryParse((v ?? '0').trim());
                        if (parsed == null || parsed < 0) {
                          return 'Enter 0 or positive whole number.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: weightCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Gross Weight (grams)',
                        hintText: 'e.g. 5000 for 5 kg',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return null;
                        try {
                          if (WeightMg.parseGrams(v).milligrams < 0) {
                            return 'Cannot be negative.';
                          }
                          return null;
                        } on FormatException catch (e) {
                          return e.message;
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: touchCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Touch (per 1000, optional)',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return null;
                        try {
                          TouchX100.parse(v);
                          return null;
                        } catch (_) {
                          return 'Enter 0 to 1000.';
                        }
                      },
                    ),
                    if (pricingBasis == ProductRateBasis.perPiece) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: piecePriceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Price per Piece (INR, optional)',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Line Notes / Size / Design',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                final wtMg = weightCtrl.text.trim().isEmpty
                    ? 0
                    : WeightMg.parseGrams(weightCtrl.text).milligrams;
                if (qty <= 0 && wtMg <= 0) return;

                final line = _DraftLine(
                  product: selectedProduct,
                  quantity: qty,
                  grossWeightMg: wtMg,
                  touchX100: touchCtrl.text.trim().isEmpty
                      ? null
                      : TouchX100.parse(touchCtrl.text).value,
                  pricingBasis: pricingBasis,
                  unitPricePaise: piecePriceCtrl.text.trim().isEmpty
                      ? null
                      : MoneyPaise.parse(piecePriceCtrl.text).paise,
                  notes: notesCtrl.text,
                );
                setState(() {
                  if (editIndex == null) {
                    _lines.add(line);
                  } else {
                    _lines[editIndex] = line;
                  }
                  _dirty = true;
                });
                Navigator.of(dialogContext).pop();
              },
              child: Text(existing == null ? 'Add Line' : 'Update'),
            ),
          ],
        ),
      ),
    );

    qtyCtrl.dispose();
    weightCtrl.dispose();
    touchCtrl.dispose();
    piecePriceCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _saveOrder({
    required ActiveBusinessSummary active,
    required SilverRateRecord? currentRate,
    required bool confirmImmediately,
  }) async {
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      if (_customerId == null || _customerId!.isEmpty) {
        throw ArgumentError('Please select a customer.');
      }
      if (_lines.isEmpty) {
        throw ArgumentError('Add at least one product line.');
      }
      if (currentRate == null && !_manualOverride) {
        throw ArgumentError(
          'No silver market rate is saved. Enter a rate in Silver Rates or use a manual override with reason.',
        );
      }

      final baseRate =
          currentRate?.baseRatePaisePerKg ??
          (_manualOverride
              ? RatePerKgPaise.parse(_overrideRateCtrl.text).paisePerKg
              : 0);
      final markup =
          currentRate?.markupPctX10000 ??
          active.settings.defaultSilverMarkupPctX10000;
      final overridePaise = _manualOverride
          ? RatePerKgPaise.parse(_overrideRateCtrl.text).paisePerKg
          : null;

      final input = OrderInput(
        customerId: _customerId!,
        orderDate: _orderDate,
        expectedCompletionDate: _expectedDate,
        ratePolicy: _manualOverride ? OrderRatePolicy.manualLock : _ratePolicy,
        silverRateId: currentRate?.id,
        baseRatePaisePerKg: baseRate,
        markupPctX10000: markup,
        fineRateMicroInrPerG: currentRate?.fineRateMicroInrPerG,
        rateSource: _manualOverride
            ? 'Manual Override'
            : (currentRate?.source ?? 'manual'),
        rateEffectiveAt: currentRate == null
            ? DateTime.now().toUtc()
            : (DateTime.tryParse(currentRate.effectiveAt) ??
                  DateTime.now().toUtc()),
        roundingMode: active.settings.roundingMode,
        isManualRateOverride: _manualOverride,
        overrideSellingRatePaisePerKg: overridePaise,
        rateOverrideReason: _manualOverride ? _overrideReasonCtrl.text : null,
        customerInstructions: _customerNotesCtrl.text,
        internalNotes: _internalNotesCtrl.text,
        items: _lines.map((l) => l.toInput()).toList(),
      );

      final deviceId = await ref
          .read(appSettingsRepositoryProvider)
          .getValue(AppSettingsRepository.keyDeviceId);
      final deviceCode = active.device?.deviceCode ?? 'W1';
      final repo = ref.read(orderRepositoryProvider);

      WholesaleOrder saved;
      if (widget.isEditing && _loadedDraft != null) {
        saved = await repo.updateDraftOrder(
          businessId: active.business.id,
          orderId: _loadedDraft!.id,
          input: input,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );
        if (confirmImmediately) {
          saved = await repo.confirmOrder(
            businessId: active.business.id,
            orderId: saved.id,
            deviceCode: deviceCode,
            includeFiscalYear: active.settings.invoiceNumberIncludeFy,
            actorProfileId: active.profile.id,
            deviceId: deviceId,
          );
        }
      } else {
        saved = await repo.createOrder(
          businessId: active.business.id,
          deviceCode: deviceCode,
          includeFiscalYear: active.settings.invoiceNumberIncludeFy,
          input: input,
          confirmImmediately: confirmImmediately,
          actorProfileId: active.profile.id,
          deviceId: deviceId,
        );
      }

      ref.invalidate(ordersListProvider);
      ref.invalidate(orderDetailProvider(saved.id));
      ref.invalidate(pendingOutboxCountProvider);
      ref.invalidate(businessAuditLogsProvider);

      _dirty = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              confirmImmediately
                  ? 'Order ${saved.orderNumber} confirmed & rate locked.'
                  : 'Draft order ${saved.orderNumber} saved.',
            ),
          ),
        );
        context.go('/orders/${saved.id}');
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
    final active = ref.watch(activeBusinessProvider).value;
    final rateSummary = ref.watch(silverRateDashboardProvider).value;
    final customers =
        ref
            .watch(
              customersListProvider((
                searchQuery: '',
                statusFilter: CustomerStatusFilter.active,
                sortOption: CustomerSortOption.nameAsc,
              )),
            )
            .value ??
        const <Customer>[];
    final products =
        ref
            .watch(
              productsListProvider((
                searchQuery: '',
                categoryId: null,
                statusFilter: ProductStatusFilter.active,
                sortOption: ProductSortOption.nameAsc,
              )),
            )
            .value ??
        const <Product>[];

    if (_loadingExisting || active == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final currentRate = rateSummary?.currentRate;
    RatePerKgPaise? previewSellingKg;
    CalculatedOrderTotals? previewTotals;
    try {
      if (currentRate != null || _manualOverride) {
        final basePaise =
            currentRate?.baseRatePaisePerKg ??
            (_manualOverride && _overrideRateCtrl.text.trim().isNotEmpty
                ? RatePerKgPaise.parse(_overrideRateCtrl.text).paisePerKg
                : 0);
        if (basePaise > 0) {
          previewSellingKg = OrderCalculator.resolveSellingRatePerKg(
            baseRatePaisePerKg: basePaise,
            markupPctX10000:
                currentRate?.markupPctX10000 ??
                active.settings.defaultSilverMarkupPctX10000,
            rounding: active.settings.roundingMode,
            isManualOverride: _manualOverride,
            overrideSellingRatePaisePerKg:
                _manualOverride && _overrideRateCtrl.text.trim().isNotEmpty
                ? RatePerKgPaise.parse(_overrideRateCtrl.text).paisePerKg
                : null,
          );
          previewTotals = OrderCalculator.calculateTotals(
            sellingRatePerKg: previewSellingKg,
            items: _lines.map((l) => l.toInput()).toList(),
            rounding: active.settings.roundingMode,
          );
        }
      }
    } catch (_) {
      previewTotals = null;
    }

    return PopScope(
      canPop: !_dirty,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => context.pop(),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        widget.isEditing
                            ? 'Edit Draft Order'
                            : 'Create Wholesale Order',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: AppTheme.dangerColor),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // Step 1: Customer Selection
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '1. Customer',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => context.push('/customers/new'),
                              icon: const Icon(
                                Icons.person_add_outlined,
                                size: 16,
                              ),
                              label: const Text('New Customer'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue:
                              customers.any((c) => c.id == _customerId)
                              ? _customerId
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Select Wholesale Customer *',
                          ),
                          items: [
                            for (final c in customers)
                              DropdownMenuItem(
                                value: c.id,
                                child: Text(
                                  '${c.name} (${c.phone})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() {
                            _customerId = v;
                            _dirty = true;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Step 2: Product Lines
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '2. Products & Weights',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () => _addOrEditLine(products),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Add Product'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_lines.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Text(
                              'No product lines added yet.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          )
                        else
                          for (var i = 0; i < _lines.length; i++)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${_lines[i].product.name} (${_lines[i].product.sku})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                'Qty: ${_lines[i].quantity} • '
                                'Wt: ${WeightMg(_lines[i].grossWeightMg).formatGrams(trimTrailingZeros: true)} • '
                                '${_lines[i].pricingBasis.label}',
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                    onPressed: () =>
                                        _addOrEditLine(products, editIndex: i),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                    onPressed: () => setState(() {
                                      _lines.removeAt(i);
                                      _dirty = true;
                                    }),
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Step 3: Rate Selection & Override
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '3. Rate Selection & Lock Policy',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        if (currentRate != null)
                          Text(
                            'Market Rate: ${currentRate.basePerKg.formatInrPerKg()} • '
                            'Markup: ${PercentageX10000(currentRate.markupPctX10000).format()} • '
                            'Selling Rate: ${currentRate.sellingPerKg.formatInrPerKg()} • '
                            'Status: ${rateSummary?.freshness.label ?? 'Manual'}',
                            style: const TextStyle(fontSize: 13),
                          )
                        else
                          const Text(
                            'No market rate saved yet. Use Silver Rates or enable manual override below.',
                            style: TextStyle(color: AppTheme.warningColor),
                          ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<OrderRatePolicy>(
                          isExpanded: true,
                          initialValue: _ratePolicy,
                          decoration: const InputDecoration(
                            labelText: 'Rate Lock Policy',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: OrderRatePolicy.atOrderConfirmation,
                              child: Text('Lock at Order Confirmation'),
                            ),
                            DropdownMenuItem(
                              value: OrderRatePolicy.manualLock,
                              child: Text('Manual Rate Override / Lock'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                _ratePolicy = v;
                                _manualOverride =
                                    v == OrderRatePolicy.manualLock;
                                _dirty = true;
                              });
                            }
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Manual Rate Override'),
                          subtitle: const Text(
                            'Requires mandatory reason and records an audit log',
                          ),
                          value: _manualOverride,
                          onChanged: (v) => setState(() {
                            _manualOverride = v;
                            _dirty = true;
                          }),
                        ),
                        if (_manualOverride) ...[
                          TextFormField(
                            controller: _overrideRateCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Override Selling Rate (₹/kg) *',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: _overrideReasonCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Override Reason *',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Step 4: Calculation Breakdown (no GST in Phase 3)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '4. Order Calculation (No GST in Phase 3)',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const Divider(height: 20),
                        Text(
                          'Total Quantity: ${previewTotals?.totalQuantity ?? 0}',
                        ),
                        Text(
                          'Total Weight: ${WeightMg(previewTotals?.totalWeightMg ?? 0).formatGrams(trimTrailingZeros: true)}',
                        ),
                        if (previewSellingKg != null)
                          Text(
                            'Applied Selling Rate: ${previewSellingKg.formatInrPerKg()} (${previewSellingKg.toPerGram().formatInrPerGram()})',
                          ),
                        const SizedBox(height: 6),
                        Text(
                          'Estimated Order Total: ${MoneyPaise(previewTotals?.orderTotalPaise ?? 0).formatInr()}',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.navy,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Step 5: Notes
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '5. Notes & Specifications',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _customerNotesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText:
                                'Customer Instructions / Design / Size Specs',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _internalNotesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Internal Notes',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _saving ? null : () => context.pop(),
                      child: const Text('Cancel'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _saving
                          ? null
                          : () => _saveOrder(
                              active: active,
                              currentRate: currentRate,
                              confirmImmediately: false,
                            ),
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: const Text('Save Draft'),
                    ),
                    FilledButton.icon(
                      onPressed: _saving
                          ? null
                          : () => _saveOrder(
                              active: active,
                              currentRate: currentRate,
                              confirmImmediately: true,
                            ),
                      icon: const Icon(Icons.lock_outline, size: 18),
                      label: const Text('Confirm & Lock Rate'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
