import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/services/pdf_service.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/models/order.dart';
import '../../../shared/models/product.dart';
import '../../business_setup/application/business_providers.dart';
import '../../customers/application/customer_providers.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../orders/application/order_providers.dart';
import '../../payments/application/payment_providers.dart';
import '../../products/application/product_providers.dart';
import '../../silver_rates/application/silver_rate_providers.dart';
import '../application/billing_providers.dart';
import '../application/invoice_calculator.dart';
import '../data/sqlite_invoice_repository.dart';

class BillingScreen extends ConsumerWidget {
  const BillingScreen({super.key});

  Future<void> _openInvoiceEditor(
    BuildContext context,
    WidgetRef ref, {
    Invoice? draftToEdit,
  }) async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    final customers = await ref
        .read(customerRepositoryProvider)
        .listCustomers(businessId: businessId, isActive: true);
    final products = await ref
        .read(productRepositoryProvider)
        .listProducts(businessId: businessId, isActive: true);
    final orders = await ref
        .read(orderRepositoryProvider)
        .listOrders(businessId: businessId);
    if (!context.mounted) return;
    if (customers.isEmpty || products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least one active customer and product first.'),
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CreateInvoiceDialog(
        businessId: businessId,
        customers: customers,
        products: products,
        orders: orders,
        draftToEdit: draftToEdit,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invoicesAsync = ref.watch(invoicesListProvider);
    const pdfService = PdfService();

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Billing & Invoices',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Issued invoices are immutable snapshots. Confirm GST format & tax rules with your accountant before production filing.',
                      style: TextStyle(fontSize: 12, color: AppTheme.warning),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openInvoiceEditor(context, ref),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Invoice'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: invoicesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  Center(child: Text('Error loading invoices: $e')),
              data: (invoices) {
                if (invoices.isEmpty) {
                  return const Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(16),
                      child: Text('No invoices created yet.'),
                    ),
                  );
                }
                return ListView.separated(
                  itemCount: invoices.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final inv = invoices[idx];
                    return Card(
                      child: ListTile(
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (_) => _InvoiceSnapshotDialog(
                            invoice: inv,
                            pdfService: pdfService,
                            onEditDraft: inv.status == InvoiceStatus.draft
                                ? () {
                                    Navigator.of(context).pop();
                                    _openInvoiceEditor(
                                      context,
                                      ref,
                                      draftToEdit: inv,
                                    );
                                  }
                                : null,
                          ),
                        ),
                        title: Text(
                          '${inv.invoiceNumber}  •  ${inv.customerDisplayName}  •  ${inv.status.label}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${inv.invoiceDate} • ${inv.items.length} item(s) • '
                          '${inv.isGstInvoice ? inv.gstMode.label : 'Non-GST'} • '
                          'Total: ${AppFormatters.money(Money.fromPaise(inv.totalPaise))}'
                          '${inv.status == InvoiceStatus.cancelled ? ' • Cancelled: ${inv.cancellationReason}' : ''}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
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

/// Editable controller bundle representing one line row in the multi-row
/// invoice builder. Disposed cleanly when removed or when the dialog closes.
class _InvoiceRowDraft {
  _InvoiceRowDraft({
    required this.productId,
    this.orderItemId,
    required String hsn,
    required String qty,
    required String grossWt,
    required String touch,
    required this.weightBasis,
    required this.rateBasis,
    required String ratePerG,
    required String making,
    required String wastage,
    required String other,
    required String discount,
    required String gstPct,
  }) : hsnCtrl = TextEditingController(text: hsn),
       qtyCtrl = TextEditingController(text: qty),
       grossWtCtrl = TextEditingController(text: grossWt),
       touchCtrl = TextEditingController(text: touch),
       rateCtrl = TextEditingController(text: ratePerG),
       makingCtrl = TextEditingController(text: making),
       wastageCtrl = TextEditingController(text: wastage),
       otherCtrl = TextEditingController(text: other),
       discountCtrl = TextEditingController(text: discount),
       gstPctCtrl = TextEditingController(text: gstPct);

  String productId;
  String? orderItemId;
  WeightBasis weightBasis;
  RateBasis rateBasis;

  final TextEditingController hsnCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController grossWtCtrl;
  final TextEditingController touchCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController makingCtrl;
  final TextEditingController wastageCtrl;
  final TextEditingController otherCtrl;
  final TextEditingController discountCtrl;
  final TextEditingController gstPctCtrl;

  void dispose() {
    for (final c in [
      hsnCtrl,
      qtyCtrl,
      grossWtCtrl,
      touchCtrl,
      rateCtrl,
      makingCtrl,
      wastageCtrl,
      otherCtrl,
      discountCtrl,
      gstPctCtrl,
    ]) {
      c.dispose();
    }
  }

  static int parsePaise(TextEditingController c) {
    try {
      final raw = c.text.trim();
      return raw.isEmpty ? 0 : Money.fromRupeesString(raw).paise;
    } catch (_) {
      return 0;
    }
  }

  static int parseE4(TextEditingController c) {
    try {
      final raw = c.text.trim();
      return raw.isEmpty ? 0 : Money.fromRupeesString(raw).paise * 100;
    } catch (_) {
      return 0;
    }
  }

  int parseGstBps(bool isGst) {
    if (!isGst) return 0;
    try {
      final raw = gstPctCtrl.text.trim();
      return raw.isEmpty ? 0 : PercentageBps.fromPercentString(raw).bps;
    } catch (_) {
      return 0;
    }
  }

  CalculatedInvoiceLine tryCalculate({required bool isGst}) {
    final grossMg = Weight.fromGramsString(grossWtCtrl.text).milligrams;
    final touchScaled = touchCtrl.text.trim().isEmpty
        ? null
        : Touch.fromPerThousandString(touchCtrl.text).scaled;
    return InvoiceCalculator.calculateLine(
      quantity: int.tryParse(qtyCtrl.text.trim()) ?? 0,
      grossWeightMg: grossMg,
      touchScaled: touchScaled,
      weightBasis: weightBasis,
      rateBasis: rateBasis,
      appliedRateE4PerG: parseE4(rateCtrl),
      makingChargePaise: parsePaise(makingCtrl),
      wastageChargePaise: parsePaise(wastageCtrl),
      otherChargePaise: parsePaise(otherCtrl),
      discountPaise: parsePaise(discountCtrl),
      isGstInvoice: isGst,
      gstBps: parseGstBps(isGst),
    );
  }

  InvoiceItemInput toInput({required bool isGst}) {
    final appliedE4 = parseE4(rateCtrl);
    final touchScaled = touchCtrl.text.trim().isEmpty
        ? null
        : Touch.fromPerThousandString(touchCtrl.text).scaled;
    return InvoiceItemInput(
      orderItemId: orderItemId,
      productId: productId,
      hsnCode: hsnCtrl.text,
      quantity: int.tryParse(qtyCtrl.text.trim()) ?? 0,
      grossWeightMg: Weight.fromGramsString(grossWtCtrl.text).milligrams,
      touchScaled: touchScaled,
      weightBasis: weightBasis,
      rateBasis: rateBasis,
      baseRateE4PerG: appliedE4,
      appliedRateE4PerG: appliedE4,
      makingChargePaise: parsePaise(makingCtrl),
      wastageChargePaise: parsePaise(wastageCtrl),
      otherChargePaise: parsePaise(otherCtrl),
      discountPaise: parsePaise(discountCtrl),
      gstBps: parseGstBps(isGst),
    );
  }
}

class _CreateInvoiceDialog extends ConsumerStatefulWidget {
  const _CreateInvoiceDialog({
    required this.businessId,
    required this.customers,
    required this.products,
    required this.orders,
    this.draftToEdit,
  });

  final String businessId;
  final List<Customer> customers;
  final List<Product> products;
  final List<CustomerOrder> orders;
  final Invoice? draftToEdit;

  @override
  ConsumerState<_CreateInvoiceDialog> createState() =>
      _CreateInvoiceDialogState();
}

class _CreateInvoiceDialogState extends ConsumerState<_CreateInvoiceDialog> {
  final _formKey = GlobalKey<FormState>();
  late String _customerId;
  String? _orderId;
  var _isGst = true;
  var _gstMode = InvoiceGstMode.intraState;
  var _issueNow = true;
  late String _defaultRateText;
  late String _defaultGstPctText;

  final List<_InvoiceRowDraft> _rows = [];
  final _roundOffCtrl = TextEditingController(text: '0');
  final _overrideReasonCtrl = TextEditingController();
  final _negStockOverrideCtrl = TextEditingController();
  String? _error;

  bool get _isEditingDraft => widget.draftToEdit != null;

  @override
  void initState() {
    super.initState();
    final latestRate = ref.read(latestSilverRateProvider).value;
    _defaultRateText = latestRate != null
        ? RatePerGram.fromE4(
            latestRate.effectiveSellingE4PerG,
          ).toRupeesPerGramDecimal().toString()
        : '150';

    final settings = ref.read(activeBusinessSettingsProvider).value;
    _isGst = settings?.enableGst ?? true;
    _gstMode = switch (settings?.gstMode) {
      GstMode.interState => InvoiceGstMode.interState,
      _ => InvoiceGstMode.intraState,
    };
    _defaultGstPctText = settings != null
        ? PercentageBps.fromBps(
            settings.defaultGstBps,
          ).toPercentDecimal().toString()
        : '3';

    final draft = widget.draftToEdit;
    if (draft != null) {
      _customerId = draft.customerId;
      _orderId = draft.orderId;
      _isGst = draft.isGstInvoice;
      _gstMode = draft.gstMode == InvoiceGstMode.none
          ? InvoiceGstMode.intraState
          : draft.gstMode;
      _issueNow = false;
      _roundOffCtrl.text = Money.fromPaise(
        draft.roundOffPaise,
      ).toRupeesDecimal().toString();
      for (final item in draft.items) {
        final ruleSnap = () {
          try {
            return jsonDecode(item.rateRuleSnapshotJson)
                as Map<String, Object?>;
          } catch (_) {
            return const <String, Object?>{};
          }
        }();
        _rows.add(
          _InvoiceRowDraft(
            productId: item.productId,
            orderItemId: item.orderItemId,
            hsn: item.hsnCode ?? '',
            qty: '${item.quantity}',
            grossWt: Weight.fromMilligrams(
              item.grossWeightMg,
            ).toGramsDecimal().toString(),
            touch: item.touchScaled == null
                ? ''
                : Touch.fromScaled(
                    item.touchScaled!,
                  ).toPerThousandDecimal().toString(),
            weightBasis: WeightBasis.fromDb(
              ruleSnap['weight_basis'] as String?,
            ),
            rateBasis: item.rateBasis,
            ratePerG: RatePerGram.fromE4(
              item.appliedRateE4PerG,
            ).toRupeesPerGramDecimal().toString(),
            making: Money.fromPaise(
              item.makingChargePaise,
            ).toRupeesDecimal().toString(),
            wastage: Money.fromPaise(
              item.wastageChargePaise,
            ).toRupeesDecimal().toString(),
            other: Money.fromPaise(
              item.otherChargePaise,
            ).toRupeesDecimal().toString(),
            discount: Money.fromPaise(
              item.discountPaise,
            ).toRupeesDecimal().toString(),
            gstPct: PercentageBps.fromBps(
              item.gstBps,
            ).toPercentDecimal().toString(),
          ),
        );
      }
    } else {
      _customerId = widget.customers.first.id;
      _addRow();
    }
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    _roundOffCtrl.dispose();
    _overrideReasonCtrl.dispose();
    _negStockOverrideCtrl.dispose();
    super.dispose();
  }

  _InvoiceRowDraft _makeRowFromProduct(
    Product prod, {
    String? orderItemId,
    int? qty,
    int? grossWtMg,
    int? touchScaled,
    String? rateText,
  }) {
    final effTouch = touchScaled ?? prod.defaultTouchScaled;
    return _InvoiceRowDraft(
      productId: prod.id,
      orderItemId: orderItemId,
      hsn: '',
      qty: '${qty ?? 1}',
      grossWt: Weight.fromMilligrams(
        grossWtMg ?? (prod.defaultPieceWeightMg ?? 100000),
      ).toGramsDecimal().toString(),
      touch: effTouch == null
          ? ''
          : Touch.fromScaled(effTouch).toPerThousandDecimal().toString(),
      weightBasis: prod.weightBasis,
      rateBasis: prod.defaultRateBasis,
      ratePerG: rateText ?? _defaultRateText,
      making: Money.fromPaise(
        prod.defaultMakingChargePaise,
      ).toRupeesDecimal().toString(),
      wastage: '0',
      other: '0',
      discount: '0',
      gstPct: _isGst ? _defaultGstPctText : '0',
    );
  }

  void _addRow() {
    final prod = widget.products.first;
    _rows.add(_makeRowFromProduct(prod));
  }

  void _removeRow(int index) {
    if (_rows.length <= 1) return;
    setState(() {
      final removed = _rows.removeAt(index);
      removed.dispose();
    });
  }

  void _loadFromOrder(CustomerOrder order) {
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    final rateText = order.agreedSellingRateE4PerG != null
        ? RatePerGram.fromE4(
            order.agreedSellingRateE4PerG!,
          ).toRupeesPerGramDecimal().toString()
        : _defaultRateText;
    for (final item in order.items) {
      final remainingWt = item.targetGrossWeightMg - item.billedWeightMg;
      if (remainingWt <= 0 && item.quantity <= item.billedQuantity) continue;
      final prod = widget.products.firstWhere(
        (p) => p.id == item.productId,
        orElse: () => widget.products.first,
      );
      _rows.add(
        _makeRowFromProduct(
          prod,
          orderItemId: item.id,
          qty: (item.quantity - item.billedQuantity).clamp(0, item.quantity),
          grossWtMg: remainingWt > 0 ? remainingWt : item.targetGrossWeightMg,
          touchScaled: item.touchScaled,
          rateText: rateText,
        ),
      );
    }
    if (_rows.isEmpty) _addRow();
  }

  Widget _buildSummaryBox(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    try {
      final calcLines = <CalculatedInvoiceLine>[];
      var totalDiscount = 0;
      for (final row in _rows) {
        final calc = row.tryCalculate(isGst: _isGst);
        calcLines.add(calc);
        totalDiscount += calc.discountPaise;
      }
      final totals = InvoiceCalculator.calculateTotals(
        lines: calcLines,
        totalDiscountPaise: totalDiscount,
        gstMode: _isGst ? _gstMode : InvoiceGstMode.none,
        roundOffPaise: _InvoiceRowDraft.parsePaise(_roundOffCtrl),
      );

      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Invoice Summary (${_rows.length} row${_rows.length == 1 ? '' : 's'})',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: scheme.primary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 6),
            _summaryPair(
              'Metal Total',
              AppFormatters.money(Money.fromPaise(totals.metalTotalPaise)),
            ),
            _summaryPair(
              'Making Total',
              AppFormatters.money(Money.fromPaise(totals.makingTotalPaise)),
            ),
            _summaryPair(
              'Wastage / Other',
              AppFormatters.money(
                Money.fromPaise(totals.wastageOtherTotalPaise),
              ),
            ),
            if (totals.discountPaise > 0)
              _summaryPair(
                'Total Discount',
                '- ${AppFormatters.money(Money.fromPaise(totals.discountPaise))}',
              ),
            _summaryPair(
              'Taxable Value',
              AppFormatters.money(Money.fromPaise(totals.taxableValuePaise)),
              bold: true,
            ),
            if (_isGst && _gstMode == InvoiceGstMode.intraState) ...[
              _summaryPair(
                'CGST',
                AppFormatters.money(Money.fromPaise(totals.cgstPaise)),
              ),
              _summaryPair(
                'SGST',
                AppFormatters.money(Money.fromPaise(totals.sgstPaise)),
              ),
            ] else if (_isGst && _gstMode == InvoiceGstMode.interState)
              _summaryPair(
                'IGST',
                AppFormatters.money(Money.fromPaise(totals.igstPaise)),
              ),
            if (totals.roundOffPaise != 0)
              _summaryPair(
                'Round Off',
                AppFormatters.money(Money.fromPaise(totals.roundOffPaise)),
              ),
            const Divider(height: 12),
            _summaryPair(
              'Grand Total',
              AppFormatters.money(Money.fromPaise(totals.totalPaise)),
              bold: true,
              large: true,
            ),
          ],
        ),
      );
    } catch (e) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.danger.withValues(alpha: 0.3)),
        ),
        child: Text(
          '$e',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.danger,
          ),
        ),
      );
    }
  }

  Widget _summaryPair(
    String label,
    String value, {
    bool bold = false,
    bool large = false,
  }) {
    final style = TextStyle(
      fontSize: large ? 15 : 12.5,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label, style: style, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(value, style: style),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final customerOrders = widget.orders
        .where((o) => o.customerId == _customerId)
        .toList();
    final screenW = MediaQuery.sizeOf(context).width;
    final isCompact = screenW < 520;

    return Dialog(
      insetPadding: EdgeInsets.all(isCompact ? 10 : 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 760),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _isEditingDraft
                          ? 'Edit Draft Invoice (${widget.draftToEdit!.invoiceNumber})'
                          : 'Create Multi-Row Invoice',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(),
            // Scrollable form body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: _customerId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Customer *',
                        ),
                        items: [
                          for (final c in widget.customers)
                            DropdownMenuItem(
                              value: c.id,
                              child: Text(
                                c.businessName,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _customerId = v;
                              _orderId = null;
                            });
                          }
                        },
                      ),
                      if (customerOrders.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String?>(
                          initialValue: _orderId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Load All Items from Order (optional)',
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('Direct invoice (no order link)'),
                            ),
                            for (final o in customerOrders)
                              DropdownMenuItem(
                                value: o.id,
                                child: Text(
                                  '${o.orderNumber} (${o.items.length} item(s), ${o.status.label})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            setState(() {
                              _orderId = v;
                              if (v != null) {
                                final order = customerOrders.firstWhere(
                                  (o) => o.id == v,
                                );
                                _loadFromOrder(order);
                              }
                            });
                          },
                        ),
                      ],
                      const SizedBox(height: 10),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('GST Invoice'),
                        subtitle: const Text(
                          'Turn off for Non-GST / Bill of Supply (0% GST)',
                        ),
                        value: _isGst,
                        onChanged: (v) => setState(() => _isGst = v),
                      ),
                      if (_isGst)
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          children: [
                            SizedBox(
                              width: isCompact ? double.infinity : 260,
                              child: DropdownButtonFormField<InvoiceGstMode>(
                                initialValue: _gstMode,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'GST Mode',
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: InvoiceGstMode.intraState,
                                    child: Text('Intra-state (CGST + SGST)'),
                                  ),
                                  DropdownMenuItem(
                                    value: InvoiceGstMode.interState,
                                    child: Text('Inter-state (IGST)'),
                                  ),
                                ],
                                onChanged: (v) {
                                  if (v != null) setState(() => _gstMode = v);
                                },
                              ),
                            ),
                            SizedBox(
                              width: isCompact ? 150 : 160,
                              child: TextFormField(
                                controller: _roundOffCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Round Off (Rs.)',
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 14),
                      // Multi-row header + Add Row button
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Item Rows (${_rows.length})',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () => setState(_addRow),
                            icon: const Icon(Icons.add, size: 17),
                            label: const Text('Add Row'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      for (var i = 0; i < _rows.length; i++) ...[
                        _InvoiceRowCard(
                          index: i,
                          row: _rows[i],
                          products: widget.products,
                          isGst: _isGst,
                          canRemove: _rows.length > 1,
                          onChanged: () => setState(() {}),
                          onRemove: () => _removeRow(i),
                          onProductChanged: (prod) {
                            setState(() {
                              _rows[i].productId = prod.id;
                              _rows[i].weightBasis = prod.weightBasis;
                              _rows[i].rateBasis = prod.defaultRateBasis;
                              if (prod.defaultTouchScaled != null) {
                                _rows[i].touchCtrl.text = Touch.fromScaled(
                                  prod.defaultTouchScaled!,
                                ).toPerThousandDecimal().toString();
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                      const SizedBox(height: 6),
                      _buildSummaryBox(context),
                      const SizedBox(height: 10),
                      if (!_isEditingDraft)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text(
                            'Issue immediately (assign number & freeze snapshot)',
                          ),
                          value: _issueNow,
                          onChanged: (v) => setState(() => _issueNow = v),
                        ),
                      TextFormField(
                        controller: _overrideReasonCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Manual Rate Override Reason (optional)',
                        ),
                      ),
                      if (_issueNow) ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _negStockOverrideCtrl,
                          decoration: const InputDecoration(
                            labelText:
                                'Negative Stock Override Reason (only if enabled)',
                          ),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () async {
                        if (!_formKey.currentState!.validate()) return;
                        try {
                          final owner = await ref
                              .read(businessRepositoryProvider)
                              .getLocalOwnerProfile();
                          final today = DateTime.now()
                              .toUtc()
                              .toIso8601String()
                              .substring(0, 10);
                          final input = CreateInvoiceInput(
                            businessId: widget.businessId,
                            customerId: _customerId,
                            orderId: _orderId,
                            invoiceDate:
                                widget.draftToEdit?.invoiceDate ?? today,
                            isGstInvoice: _isGst,
                            gstMode: _isGst ? _gstMode : InvoiceGstMode.none,
                            roundOffPaise: _InvoiceRowDraft.parsePaise(
                              _roundOffCtrl,
                            ),
                            manualRateOverrideReason: _overrideReasonCtrl.text,
                            negativeStockOverrideReason:
                                _negStockOverrideCtrl.text,
                            issueImmediately: _isEditingDraft
                                ? false
                                : _issueNow,
                            items: [
                              for (final r in _rows) r.toInput(isGst: _isGst),
                            ],
                          );
                          final repo = ref.read(invoiceRepositoryProvider);
                          if (_isEditingDraft) {
                            await repo.updateDraftInvoice(
                              invoiceId: widget.draftToEdit!.id,
                              input: input,
                              actorProfileId: owner?.id,
                            );
                          } else {
                            await repo.createInvoice(
                              input,
                              actorProfileId: owner?.id,
                            );
                          }
                          ref.invalidate(invoicesListProvider);
                          ref.invalidate(customerInvoicesProvider);
                          ref.invalidate(salesSummaryProvider);
                          ref.invalidate(stockSummaryProvider);
                          ref.invalidate(stockMovementsProvider);
                          ref.invalidate(ordersListProvider);
                          ref.invalidate(syncHealthProvider);
                          ref.invalidate(auditLogCountProvider);
                          if (!context.mounted) return;
                          Navigator.of(context).pop();
                        } catch (e) {
                          setState(() => _error = '$e');
                        }
                      },
                      child: Text(
                        _isEditingDraft
                            ? 'Update Draft'
                            : _issueNow
                            ? 'Issue Invoice'
                            : 'Save Draft',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InvoiceRowCard extends StatelessWidget {
  const _InvoiceRowCard({
    required this.index,
    required this.row,
    required this.products,
    required this.isGst,
    required this.canRemove,
    required this.onChanged,
    required this.onRemove,
    required this.onProductChanged,
  });

  final int index;
  final _InvoiceRowDraft row;
  final List<Product> products;
  final bool isGst;
  final bool canRemove;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  final ValueChanged<Product> onProductChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String breakdownText;
    bool hasError = false;
    try {
      final calc = row.tryCalculate(isGst: isGst);
      final fineText = AppFormatters.weightGrams(
        Weight.fromMilligrams(calc.fineWeightMg),
      );
      breakdownText =
          'Fine: $fineText  •  Metal: ${AppFormatters.money(Money.fromPaise(calc.metalValuePaise))}  •  '
          'Taxable: ${AppFormatters.money(Money.fromPaise(calc.taxableValuePaise))}'
          '${isGst ? '  •  GST: ${AppFormatters.money(Money.fromPaise(calc.gstPaise))}' : ''}  •  '
          'Row Total: ${AppFormatters.money(Money.fromPaise(calc.lineTotalPaise))}';
    } catch (e) {
      hasError = true;
      breakdownText = '$e';
    }

    return Card(
      color: scheme.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Row #${index + 1}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
                    fontSize: 13,
                  ),
                ),
                const Spacer(),
                if (canRemove)
                  IconButton(
                    tooltip: 'Remove row',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 19,
                      color: AppTheme.danger,
                    ),
                    onPressed: onRemove,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              initialValue: row.productId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Product *',
                isDense: true,
              ),
              items: [
                for (final p in products)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(
                      '${p.name}${p.sku == null ? '' : ' (${p.sku})'}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) {
                if (v == null) return;
                final prod = products.firstWhere((p) => p.id == v);
                onProductChanged(prod);
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 112,
                  child: TextFormField(
                    controller: row.hsnCtrl,
                    decoration: const InputDecoration(
                      labelText: 'HSN/SAC',
                      isDense: true,
                    ),
                  ),
                ),
                SizedBox(
                  width: 82,
                  child: TextFormField(
                    controller: row.qtyCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Qty',
                      isDense: true,
                    ),
                    keyboardType: TextInputType.number,
                    onChanged: (_) => onChanged(),
                    validator: (v) =>
                        AppValidators.nonNegativeInt(v, fieldName: 'Qty'),
                  ),
                ),
                SizedBox(
                  width: 112,
                  child: TextFormField(
                    controller: row.grossWtCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Gross (g) *',
                      isDense: true,
                    ),
                    onChanged: (_) => onChanged(),
                    validator: (v) =>
                        AppValidators.requiredText(v, fieldName: 'Gross wt'),
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: TextFormField(
                    controller: row.touchCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Touch',
                      isDense: true,
                    ),
                    onChanged: (_) => onChanged(),
                    validator: AppValidators.optionalTouchPerThousand,
                  ),
                ),
                SizedBox(
                  width: 116,
                  child: DropdownButtonFormField<WeightBasis>(
                    initialValue: row.weightBasis,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Basis',
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: WeightBasis.fine,
                        child: Text('Fine'),
                      ),
                      DropdownMenuItem(
                        value: WeightBasis.gross,
                        child: Text('Gross'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        row.weightBasis = v;
                        onChanged();
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 116,
                  child: DropdownButtonFormField<RateBasis>(
                    initialValue: row.rateBasis,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Rate Mode',
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: RateBasis.perGram,
                        child: Text('Per g'),
                      ),
                      DropdownMenuItem(
                        value: RateBasis.perPiece,
                        child: Text('Per pc'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        row.rateBasis = v;
                        onChanged();
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 116,
                  child: TextFormField(
                    controller: row.rateCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Rate (Rs.) *',
                      isDense: true,
                    ),
                    onChanged: (_) => onChanged(),
                    validator: (v) =>
                        AppValidators.requiredText(v, fieldName: 'Rate'),
                  ),
                ),
                SizedBox(
                  width: 112,
                  child: TextFormField(
                    controller: row.makingCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Making',
                      isDense: true,
                    ),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                SizedBox(
                  width: 112,
                  child: TextFormField(
                    controller: row.wastageCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Wastage',
                      isDense: true,
                    ),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                SizedBox(
                  width: 102,
                  child: TextFormField(
                    controller: row.otherCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Other',
                      isDense: true,
                    ),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                SizedBox(
                  width: 108,
                  child: TextFormField(
                    controller: row.discountCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Discount',
                      isDense: true,
                    ),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                if (isGst)
                  SizedBox(
                    width: 96,
                    child: TextFormField(
                      controller: row.gstPctCtrl,
                      decoration: const InputDecoration(
                        labelText: 'GST %',
                        isDense: true,
                      ),
                      onChanged: (_) => onChanged(),
                      validator: AppValidators.nonNegativePercent,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: hasError
                    ? AppTheme.danger.withValues(alpha: 0.08)
                    : scheme.primary.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                breakdownText,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: hasError ? AppTheme.danger : scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InvoiceSnapshotDialog extends ConsumerWidget {
  const _InvoiceSnapshotDialog({
    required this.invoice,
    required this.pdfService,
    this.onEditDraft,
  });

  final Invoice invoice;
  final PdfService pdfService;
  final VoidCallback? onEditDraft;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final biz = invoice.businessSnapshot;
    final cust = invoice.customerSnapshot;
    final paySummary = ref
        .watch(invoicePaymentSummaryProvider(invoice.id))
        .value;

    return AlertDialog(
      title: Text('${invoice.invoiceNumber} (${invoice.status.label})'),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Snapshot — ${(biz['name'] as String?) ?? 'Business'}  →  ${(cust['business_name'] as String?) ?? 'Customer'}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                'Date: ${invoice.invoiceDate} • ${invoice.items.length} row(s)',
              ),
              const Divider(height: 18),
              for (final item in invoice.items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '• ${item.productNameSnapshot}'
                    '${item.hsnCode == null ? '' : ' (HSN ${item.hsnCode})'}: '
                    '${item.quantity} pcs, '
                    '${AppFormatters.weightGrams(Weight.fromMilligrams(item.grossWeightMg))} '
                    '• Tax: ${AppFormatters.money(Money.fromPaise(item.taxableValuePaise))}'
                    '${invoice.isGstInvoice ? ' + GST ${AppFormatters.percentFromBps(item.gstBps)} (${AppFormatters.money(Money.fromPaise(item.gstPaise))})' : ''}'
                    ' = ${AppFormatters.money(Money.fromPaise(item.lineTotalPaise))}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              const Divider(height: 18),
              if (invoice.isGstInvoice && invoice.items.isNotEmpty) ...[
                const Text(
                  'GST / HSN Summary',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                for (final g in InvoiceCalculator.summarizeGstByHsnAndRate(
                  items: invoice.items,
                  gstMode: invoice.gstMode,
                ))
                  Text(
                    '• HSN ${g.hsnCode} @ ${AppFormatters.percentFromBps(g.gstBps)}: '
                    'Taxable ${AppFormatters.money(Money.fromPaise(g.taxableValuePaise))}  •  '
                    '${invoice.gstMode == InvoiceGstMode.intraState ? 'CGST ${AppFormatters.money(Money.fromPaise(g.cgstPaise))} + SGST ${AppFormatters.money(Money.fromPaise(g.sgstPaise))}' : 'IGST ${AppFormatters.money(Money.fromPaise(g.igstPaise))}'}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                const Divider(height: 16),
              ],
              if (invoice.cgstPaise > 0)
                Text(
                  'CGST: ${AppFormatters.money(Money.fromPaise(invoice.cgstPaise))}  •  SGST: ${AppFormatters.money(Money.fromPaise(invoice.sgstPaise))}',
                  style: const TextStyle(fontSize: 12.5),
                )
              else if (invoice.igstPaise > 0)
                Text(
                  'IGST: ${AppFormatters.money(Money.fromPaise(invoice.igstPaise))}',
                  style: const TextStyle(fontSize: 12.5),
                ),
              Text(
                'Total: ${AppFormatters.money(Money.fromPaise(invoice.totalPaise))}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (invoice.status == InvoiceStatus.issued && paySummary != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Paid: ${AppFormatters.money(Money.fromPaise(paySummary.amountPaidPaise))}  •  '
                    'Credit Notes: ${AppFormatters.money(Money.fromPaise(paySummary.creditNotesAppliedPaise))}  •  '
                    'Balance Due: ${AppFormatters.money(Money.fromPaise(paySummary.balanceDuePaise))}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              const SizedBox(height: 8),
              const Text(
                'Issued invoices are immutable snapshots. Share opens your device\'s share sheet (WhatsApp is not sent automatically).',
                style: TextStyle(fontSize: 12, color: AppTheme.warning),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (onEditDraft != null)
          OutlinedButton.icon(
            onPressed: onEditDraft,
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: const Text('Edit Draft'),
          ),
        if (invoice.status == InvoiceStatus.draft)
          FilledButton(
            onPressed: () async {
              final owner = await ref
                  .read(businessRepositoryProvider)
                  .getLocalOwnerProfile();
              await ref
                  .read(invoiceRepositoryProvider)
                  .issueDraftInvoice(
                    businessId: invoice.businessId,
                    invoiceId: invoice.id,
                    actorProfileId: owner?.id,
                  );
              ref.invalidate(invoicesListProvider);
              ref.invalidate(salesSummaryProvider);
              ref.invalidate(stockSummaryProvider);
              if (!context.mounted) return;
              Navigator.of(context).pop();
            },
            child: const Text('Issue Now'),
          ),
        if (invoice.status == InvoiceStatus.issued)
          TextButton(
            onPressed: () async {
              final reason = await showDialog<String>(
                context: context,
                builder: (_) => const _CancelReasonDialog(),
              );
              if (reason == null || reason.trim().isEmpty) return;
              final owner = await ref
                  .read(businessRepositoryProvider)
                  .getLocalOwnerProfile();
              await ref
                  .read(invoiceRepositoryProvider)
                  .cancelIssuedInvoice(
                    businessId: invoice.businessId,
                    invoiceId: invoice.id,
                    reason: reason,
                    actorProfileId: owner?.id,
                  );
              ref.invalidate(invoicesListProvider);
              ref.invalidate(customerInvoicesProvider);
              ref.invalidate(salesSummaryProvider);
              ref.invalidate(stockSummaryProvider);
              ref.invalidate(stockMovementsProvider);
              ref.invalidate(ordersListProvider);
              if (!context.mounted) return;
              Navigator.of(context).pop();
            },
            child: const Text('Cancel Invoice'),
          ),
        OutlinedButton.icon(
          onPressed: () async {
            final bytes = await pdfService.buildInvoicePdf(invoice);
            await pdfService.printPdf(
              bytes,
              name: '${invoice.invoiceNumber}.pdf',
            );
          },
          icon: const Icon(Icons.print_outlined, size: 16),
          label: const Text('Print / Preview'),
        ),
        OutlinedButton.icon(
          onPressed: () async {
            final bytes = await pdfService.buildInvoicePdf(invoice);
            final saved = await pdfService.savePdfToDocuments(
              bytes,
              fileName: '${invoice.invoiceNumber}.pdf',
            );
            if (!context.mounted) return;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('PDF saved: $saved')));
          },
          icon: const Icon(Icons.save_alt, size: 16),
          label: const Text('Save PDF'),
        ),
        FilledButton.icon(
          onPressed: () async {
            final bytes = await pdfService.buildInvoicePdf(invoice);
            await pdfService.sharePdf(
              bytes,
              fileName: '${invoice.invoiceNumber}.pdf',
              subject: 'Invoice ${invoice.invoiceNumber}',
            );
          },
          icon: const Icon(Icons.share_outlined, size: 16),
          label: const Text('Share PDF'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _CancelReasonDialog extends StatefulWidget {
  const _CancelReasonDialog();

  @override
  State<_CancelReasonDialog> createState() => _CancelReasonDialogState();
}

class _CancelReasonDialogState extends State<_CancelReasonDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cancel Issued Invoice'),
      content: TextField(
        controller: _ctrl,
        decoration: const InputDecoration(labelText: 'Cancellation Reason *'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Back'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Confirm Cancel'),
        ),
      ],
    );
  }
}
