import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../orders/application/order_providers.dart';
import '../../orders/domain/order_models.dart';
import '../application/billing_providers.dart';
import '../domain/billing_models.dart';
import '../domain/invoice_calculator.dart';

class _EditableLine {
  _EditableLine({
    required this.eligibility,
    required this.qtyCtrl,
    required this.weightCtrl,
    required this.makingRateCtrl,
    required this.wastagePctCtrl,
    required this.discountCtrl,
    required this.gstPctCtrl,
    required this.makingBasis,
  });

  final OrderItemEligibility eligibility;
  bool selected = true;
  final TextEditingController qtyCtrl;
  final TextEditingController weightCtrl;
  final TextEditingController makingRateCtrl;
  final TextEditingController wastagePctCtrl;
  final TextEditingController discountCtrl;
  final TextEditingController gstPctCtrl;
  String makingBasis;

  void dispose() {
    qtyCtrl.dispose();
    weightCtrl.dispose();
    makingRateCtrl.dispose();
    wastagePctCtrl.dispose();
    discountCtrl.dispose();
    gstPctCtrl.dispose();
  }
}

class InvoiceFormScreen extends ConsumerStatefulWidget {
  const InvoiceFormScreen({super.key});

  @override
  ConsumerState<InvoiceFormScreen> createState() => _InvoiceFormScreenState();
}

class _InvoiceFormScreenState extends ConsumerState<InvoiceFormScreen> {
  String? _selectedOrderId;
  InvoiceType _invoiceType = InvoiceType.nonGst;
  TaxMode _taxMode = TaxMode.none;
  final _placeOfSupplyCtrl = TextEditingController();
  final _termsDaysCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();
  final List<_EditableLine> _lines = [];
  bool _saving = false;
  bool _loadingLines = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDefaults());
  }

  Future<void> _loadDefaults() async {
    final active = await ref.read(activeBusinessProvider.future);
    if (active == null || !mounted) return;
    setState(() {
      _termsDaysCtrl.text = '${active.settings.defaultPaymentTermsDays}';
      if (active.settings.gstEnabled) {
        _invoiceType = InvoiceType.gst;
        _taxMode = TaxMode.cgstSgst;
      }
    });
  }

  @override
  void dispose() {
    _placeOfSupplyCtrl.dispose();
    _termsDaysCtrl.dispose();
    _notesCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _onSelectOrder(String orderId) async {
    setState(() {
      _selectedOrderId = orderId;
      _loadingLines = true;
      _error = null;
      for (final l in _lines) {
        l.dispose();
      }
      _lines.clear();
    });
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final elig = await ref
          .read(billingRepositoryProvider)
          .getOrderEligibility(
            businessId: active.business.id,
            orderId: orderId,
          );
      final defaultGst = active.settings.defaultGstRatePctX10000;
      for (final e in elig.where((x) => x.hasRemaining)) {
        final gstToUse = e.defaultGstRatePctX10000 > 0
            ? e.defaultGstRatePctX10000
            : defaultGst;
        _lines.add(
          _EditableLine(
            eligibility: e,
            makingBasis: e.defaultMakingChargeBasis,
            qtyCtrl: TextEditingController(text: '${e.remainingQty}'),
            weightCtrl: TextEditingController(
              text: WeightMg(
                e.remainingWeightMg,
              ).formatGrams(trimTrailingZeros: true).replaceAll(' g', ''),
            ),
            makingRateCtrl: TextEditingController(
              text: MoneyPaise(
                e.defaultMakingChargePaise,
              ).formatInr(includeSymbol: false).replaceAll(',', ''),
            ),
            wastagePctCtrl: TextEditingController(
              text: PercentageX10000(
                e.defaultWastagePctX10000,
              ).format().replaceAll('%', ''),
            ),
            discountCtrl: TextEditingController(text: '0'),
            gstPctCtrl: TextEditingController(
              text: PercentageX10000(gstToUse).format().replaceAll('%', ''),
            ),
          ),
        );
      }
      if (!mounted) return;
      setState(() => _loadingLines = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingLines = false;
        _error = '$e';
      });
    }
  }

  int _parsePaiseSafe(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0;
    try {
      return MoneyPaise.parse(t).paise;
    } catch (_) {
      return 0;
    }
  }

  int _parsePctSafe(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0;
    try {
      return PercentageX10000.parse(t).value;
    } catch (_) {
      return 0;
    }
  }

  int _parseWeightSafe(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0;
    try {
      return WeightMg.parseGrams(t).milligrams;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _submit({required bool finalizeImmediately}) async {
    if (_selectedOrderId == null) {
      setState(() => _error = 'Select a confirmed wholesale order.');
      return;
    }
    final activeLines = _lines.where((l) => l.selected).toList();
    if (activeLines.isEmpty) {
      setState(() => _error = 'Select at least one order line to invoice.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final deviceId = await ref
          .read(appSettingsRepositoryProvider)
          .getValue(AppSettingsRepository.keyDeviceId);

      final inputLines = <CreateInvoiceLineInput>[];
      for (final l in activeLines) {
        inputLines.add(
          CreateInvoiceLineInput(
            orderItemId: l.eligibility.orderItemId,
            productId: l.eligibility.productId,
            quantity: int.tryParse(l.qtyCtrl.text.trim()) ?? 0,
            grossWeightMg: _parseWeightSafe(l.weightCtrl.text),
            touchX100: l.eligibility.touchX100,
            pricingBasis: l.eligibility.pricingBasis,
            unitPricePaise: l.eligibility.unitPricePaise,
            makingChargeBasis: l.makingBasis,
            makingChargeRatePaise: _parsePaiseSafe(l.makingRateCtrl.text),
            wastagePctX10000: _parsePctSafe(l.wastagePctCtrl.text),
            discountPaise: _parsePaiseSafe(l.discountCtrl.text),
            gstRatePctX10000: _invoiceType == InvoiceType.gst
                ? _parsePctSafe(l.gstPctCtrl.text)
                : 0,
          ),
        );
      }

      var invoice = await ref
          .read(billingRepositoryProvider)
          .createDraftInvoice(
            businessId: active.business.id,
            input: CreateInvoiceInput(
              orderId: _selectedOrderId!,
              invoiceType: _invoiceType,
              taxMode: _invoiceType == InvoiceType.gst
                  ? _taxMode
                  : TaxMode.none,
              placeOfSupply: _placeOfSupplyCtrl.text,
              invoiceDate: DateTime.now().toUtc(),
              paymentTermsDays: int.tryParse(_termsDaysCtrl.text.trim()) ?? 0,
              notes: _notesCtrl.text,
              lines: inputLines,
            ),
            actorRole: active.role,
            actorProfileId: active.profile.id,
            deviceId: deviceId,
          );

      if (finalizeImmediately) {
        invoice = await ref
            .read(billingRepositoryProvider)
            .finalizeInvoice(
              businessId: active.business.id,
              invoiceId: invoice.id,
              deviceCode: active.device?.deviceCode ?? 'W1',
              invoicePrefix: active.settings.invoicePrefix,
              includeFiscalYear: active.settings.invoiceNumberIncludeFy,
              actorProfileId: active.profile.id,
              deviceId: deviceId,
            );
      }

      ref.invalidate(billingSummaryProvider);
      ref.invalidate(invoicesListProvider);
      ref.invalidate(pendingOutboxCountProvider);
      ref.invalidate(businessAuditLogsProvider);

      if (mounted) {
        context.go('/billing/${invoice.id}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ordersAsync = ref.watch(
      ordersListProvider((
        searchQuery: '',
        statusFilter: OrderStatusFilter.confirmed,
        sortOption: OrderSortOption.dateDesc,
        fromDate: null,
        toDate: null,
      )),
    );

    final previewLines =
        <({int qty, int grossMg, CalculatedInvoiceLine calc})>[];
    for (final l in _lines.where((x) => x.selected)) {
      try {
        final qty = int.tryParse(l.qtyCtrl.text.trim()) ?? 0;
        final wt = _parseWeightSafe(l.weightCtrl.text);
        final calc = InvoiceCalculator.calculateLine(
          quantity: qty,
          grossWeightMg: wt,
          touchX100: l.eligibility.touchX100,
          pricingBasis: l.eligibility.pricingBasis,
          appliedRateMicroInrPerG: l.eligibility.lockedRateMicroInrPerG,
          unitPricePaise: l.eligibility.unitPricePaise,
          makingChargeBasis: l.makingBasis,
          makingChargeRatePaise: _parsePaiseSafe(l.makingRateCtrl.text),
          wastagePctX10000: _parsePctSafe(l.wastagePctCtrl.text),
          discountPaise: _parsePaiseSafe(l.discountCtrl.text),
          invoiceType: _invoiceType,
          taxMode: _invoiceType == InvoiceType.gst ? _taxMode : TaxMode.none,
          gstRatePctX10000: _invoiceType == InvoiceType.gst
              ? _parsePctSafe(l.gstPctCtrl.text)
              : 0,
        );
        previewLines.add((qty: qty, grossMg: wt, calc: calc));
      } catch (_) {}
    }
    final totals = InvoiceCalculator.calculateTotals(
      lines: previewLines,
      invoiceTotalRounding: 'none',
    );

    final isDesktop = MediaQuery.sizeOf(context).width >= 1000;
    final totalsCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Live Price Breakdown',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.navy,
              ),
            ),
            const SizedBox(height: 8),
            _PreviewRow(
              'Silver Value',
              MoneyPaise(totals.silverSubtotalPaise).formatInr(),
            ),
            _PreviewRow(
              'Making Charges',
              MoneyPaise(totals.makingChargesTotalPaise).formatInr(),
            ),
            _PreviewRow(
              'Wastage',
              MoneyPaise(totals.wastageTotalPaise).formatInr(),
            ),
            if (totals.discountTotalPaise > 0)
              _PreviewRow(
                'Discount',
                '- ${MoneyPaise(totals.discountTotalPaise).formatInr()}',
              ),
            _PreviewRow(
              _invoiceType == InvoiceType.gst ? 'Taxable Total' : 'Subtotal',
              MoneyPaise(totals.taxableTotalPaise).formatInr(),
            ),
            if (_invoiceType == InvoiceType.gst)
              _PreviewRow(
                _taxMode == TaxMode.igst ? 'IGST' : 'CGST + SGST',
                MoneyPaise(totals.taxTotalPaise).formatInr(),
              ),
            const Divider(height: 16),
            _PreviewRow(
              'Grand Total',
              MoneyPaise(totals.grandTotalPaise).formatInr(),
              bold: true,
            ),
            if (_invoiceType == InvoiceType.gst) ...[
              const SizedBox(height: 6),
              const Text(
                'Confirm GST rate & HSN with a qualified CA before filing.',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: _saving
                      ? null
                      : () => _submit(finalizeImmediately: false),
                  child: const Text('Save Draft'),
                ),
                FilledButton.icon(
                  onPressed: _saving
                      ? null
                      : () => _submit(finalizeImmediately: true),
                  icon: const Icon(Icons.verified_outlined, size: 18),
                  label: const Text('Finalize Invoice'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back to Billing',
              onPressed: () => context.go('/billing'),
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(
              child: Text(
                'Create Invoice from Confirmed Order',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.only(left: 12, bottom: 8),
          child: Text(
            'Keyboard tip: Use Tab / Enter to move swiftly across Qty, Weight, Making, Wastage, Discount & GST fields. Totals update live.',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
          ),
        ),
        if (_error != null)
          Card(
            color: const Color(0xFFFEF2F2),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: const TextStyle(color: AppTheme.dangerColor),
              ),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ordersAsync.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => Text('Error loading orders: $e'),
                  data: (orders) {
                    if (orders.isEmpty) {
                      return const Text(
                        'No confirmed wholesale orders available to invoice.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      );
                    }
                    return DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _selectedOrderId,
                      decoration: const InputDecoration(
                        labelText: 'Confirmed Order *',
                      ),
                      items: [
                        for (final o in orders)
                          DropdownMenuItem(
                            value: o.id,
                            child: Text(
                              '${o.orderNumber} • ${o.customerName} (${o.orderTotal.formatInr()})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) _onSelectOrder(v);
                      },
                    );
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<InvoiceType>(
                        isExpanded: true,
                        initialValue: _invoiceType,
                        decoration: const InputDecoration(
                          labelText: 'Invoice Type',
                        ),
                        items: [
                          for (final t in InvoiceType.values)
                            DropdownMenuItem(value: t, child: Text(t.label)),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _invoiceType = v;
                              _taxMode = v == InvoiceType.gst
                                  ? TaxMode.cgstSgst
                                  : TaxMode.none;
                            });
                          }
                        },
                      ),
                    ),
                    if (_invoiceType == InvoiceType.gst)
                      SizedBox(
                        width: 240,
                        child: DropdownButtonFormField<TaxMode>(
                          isExpanded: true,
                          initialValue: _taxMode == TaxMode.none
                              ? TaxMode.cgstSgst
                              : _taxMode,
                          decoration: const InputDecoration(
                            labelText: 'Tax Mode',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: TaxMode.cgstSgst,
                              child: Text('CGST + SGST'),
                            ),
                            DropdownMenuItem(
                              value: TaxMode.igst,
                              child: Text('IGST'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _taxMode = v);
                          },
                        ),
                      ),
                    SizedBox(
                      width: 160,
                      child: TextField(
                        controller: _termsDaysCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Payment Terms (days)',
                        ),
                      ),
                    ),
                    if (_invoiceType == InvoiceType.gst)
                      SizedBox(
                        width: 200,
                        child: TextField(
                          controller: _placeOfSupplyCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Place of Supply',
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_loadingLines)
          const Center(child: CircularProgressIndicator())
        else if (_selectedOrderId != null && _lines.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(18),
              child: Text(
                'This order is already fully invoiced.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          for (final l in _lines)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: l.selected,
                      onChanged: (v) => setState(() => l.selected = v ?? false),
                      title: Text(
                        '${l.eligibility.productName} (${l.eligibility.sku})',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Remaining: ${l.eligibility.remainingQty} pcs • '
                        '${WeightMg(l.eligibility.remainingWeightMg).formatGrams(trimTrailingZeros: true)} • '
                        'Locked rate: ${RateMicroInrPerG(l.eligibility.lockedRateMicroInrPerG).formatInrPerGram()}',
                      ),
                    ),
                    if (l.selected)
                      FocusTraversalGroup(
                        policy: OrderedTraversalPolicy(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (l.eligibility.touchX100 != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Builder(
                                  builder: (_) {
                                    final wtMg = _parseWeightSafe(
                                      l.weightCtrl.text,
                                    );
                                    final fineMg =
                                        (BigInt.from(wtMg) *
                                                BigInt.from(
                                                  l.eligibility.touchX100!,
                                                ) +
                                            BigInt.from(50000)) ~/
                                        BigInt.from(100000);
                                    return Text(
                                      'Gross: ${WeightMg(wtMg).formatGrams(trimTrailingZeros: true)} × '
                                      'Touch ${TouchX100(l.eligibility.touchX100!).format()} / 1000 = '
                                      'Fine: ${WeightMg(fineMg.toInt()).formatGrams(trimTrailingZeros: true)}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.navy,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                SizedBox(
                                  width: 110,
                                  child: TextField(
                                    controller: l.qtyCtrl,
                                    textInputAction: TextInputAction.next,
                                    onChanged: (_) => setState(() {}),
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Qty (pcs)',
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 130,
                                  child: TextField(
                                    controller: l.weightCtrl,
                                    textInputAction: TextInputAction.next,
                                    onChanged: (_) => setState(() {}),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Gross Wt (g)',
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 140,
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: l.makingBasis,
                                    decoration: const InputDecoration(
                                      labelText: 'Making Basis',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'none',
                                        child: Text('None'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'per_gram',
                                        child: Text('Per Gram'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'per_kg',
                                        child: Text('Per Kg'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'per_piece',
                                        child: Text('Per Piece'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'flat',
                                        child: Text('Flat'),
                                      ),
                                    ],
                                    onChanged: (v) {
                                      if (v != null) {
                                        setState(() => l.makingBasis = v);
                                      }
                                    },
                                  ),
                                ),
                                SizedBox(
                                  width: 130,
                                  child: TextField(
                                    controller: l.makingRateCtrl,
                                    textInputAction: TextInputAction.next,
                                    onChanged: (_) => setState(() {}),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Making (₹)',
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 120,
                                  child: TextField(
                                    controller: l.wastagePctCtrl,
                                    textInputAction: TextInputAction.next,
                                    onChanged: (_) => setState(() {}),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Wastage %',
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 120,
                                  child: TextField(
                                    controller: l.discountCtrl,
                                    textInputAction:
                                        _invoiceType == InvoiceType.gst
                                        ? TextInputAction.next
                                        : TextInputAction.done,
                                    onChanged: (_) => setState(() {}),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Discount (₹)',
                                    ),
                                  ),
                                ),
                                if (_invoiceType == InvoiceType.gst)
                                  SizedBox(
                                    width: 110,
                                    child: TextField(
                                      controller: l.gstPctCtrl,
                                      textInputAction: TextInputAction.next,
                                      onChanged: (_) => setState(() {}),
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                      decoration: const InputDecoration(
                                        labelText: 'GST %',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 12),
        if (!isDesktop) totalsCard,
      ],
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: isDesktop
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: mainColumn),
                    const SizedBox(width: 16),
                    SizedBox(width: 340, child: totalsCard),
                  ],
                )
              : mainColumn,
        ),
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow(this.label, this.value, {this.bold = false});
  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
              fontSize: bold ? 16 : 13.5,
              color: bold ? AppTheme.navy : AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
