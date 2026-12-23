import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/services/pdf_service.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/fine_silver.dart';
import '../../business_setup/application/business_providers.dart';
import '../../customers/application/customer_providers.dart';
import '../../ledger/application/ledger_providers.dart';
import '../../orders/application/order_providers.dart';
import '../../payments/application/payment_providers.dart';
import '../../silver_rates/application/silver_rate_providers.dart';
import '../application/fine_silver_providers.dart';
import '../data/sqlite_fine_silver_repository.dart';

class FineSilverScreen extends ConsumerStatefulWidget {
  const FineSilverScreen({super.key});

  @override
  ConsumerState<FineSilverScreen> createState() => _FineSilverScreenState();
}

class _FineSilverScreenState extends ConsumerState<FineSilverScreen> {
  Future<void> _showDepositDialog() async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    final customers = await ref
        .read(customerRepositoryProvider)
        .listCustomers(businessId: businessId, isActive: true);
    final locks = await ref
        .read(silverRateRepositoryProvider)
        .listRateLocks(businessId: businessId, availableOnly: true);
    final settings = ref.read(activeBusinessSettingsProvider).value;
    if (!mounted) return;
    if (customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add an active customer first.')),
      );
      return;
    }

    final formKey = GlobalKey<FormState>();
    String customerId = customers.first.id;
    String? rateLockId;
    var holdingType = FineSilverHoldingType.customerOwned;
    final grossWtCtrl = TextEditingController();
    final touchCtrl = TextEditingController(text: '925');
    final ratePerKgCtrl = TextEditingController();
    final deductionCtrl = TextEditingController(
      text: PercentageBps.fromBps(
        settings?.defaultDeductionBps ?? 0,
      ).toPercentDecimal().toString(),
    );
    final directOverrideCtrl = TextEditingController();
    final overrideReasonCtrl = TextEditingController();
    final assayCtrl = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          String breakdown = 'Enter gross weight and touch to preview.';
          try {
            if (grossWtCtrl.text.trim().isNotEmpty &&
                touchCtrl.text.trim().isNotEmpty) {
              final gross = Weight.fromGramsString(grossWtCtrl.text);
              final touch = Touch.fromPerThousandString(touchCtrl.text);
              final fine = SilverCalculator.calculateFineWeight(
                grossWeight: gross,
                touch: touch,
              );
              breakdown =
                  'Fine weight: ${AppFormatters.weightGrams(fine)} '
                  '(${gross.toGramsDecimal()} g × ${touch.toPerThousandDecimal()} / 1000)';

              final selectedLock = rateLockId == null
                  ? null
                  : locks.where((l) => l.id == rateLockId).firstOrNull;
              RatePerGram? ratePerG;
              if (selectedLock != null) {
                ratePerG = RatePerGram.fromE4(selectedLock.lockedRateE4PerG);
              } else if (ratePerKgCtrl.text.trim().isNotEmpty) {
                ratePerG = RatePerKg.fromRupeesString(
                  ratePerKgCtrl.text,
                ).toRatePerGram();
              }

              if (ratePerG != null) {
                final grossVal = SilverCalculator.calculateFineValue(
                  fineWeight: fine,
                  ratePerGram: ratePerG,
                );
                final dedBps = deductionCtrl.text.trim().isEmpty
                    ? 0
                    : PercentageBps.fromPercentString(deductionCtrl.text).bps;
                final accepted = SilverCalculator.applyDeduction(
                  grossValue: grossVal,
                  deduction: PercentageBps.fromBps(dedBps),
                );
                breakdown +=
                    '\nGross fine value: ${AppFormatters.money(grossVal)}'
                    '\nAccepted after ${AppFormatters.percentFromBps(dedBps)} deduction (separate from selling markup): ${AppFormatters.money(accepted)}';
              }
            }
          } catch (_) {}

          final customerLocks = locks
              .where((l) => l.customerId == customerId)
              .toList();

          return AlertDialog(
            title: const Text('Record Fine Silver Deposit Lot'),
            content: SizedBox(
              width: 600,
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: customerId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Customer *',
                        ),
                        items: [
                          for (final c in customers)
                            DropdownMenuItem(
                              value: c.id,
                              child: Text(c.businessName),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setDialogState(() {
                              customerId = v;
                              rateLockId = null;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<FineSilverHoldingType>(
                        initialValue: holdingType,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Holding Type',
                        ),
                        items: [
                          for (final t in FineSilverHoldingType.values)
                            DropdownMenuItem(value: t, child: Text(t.label)),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setDialogState(() => holdingType = v);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: 185,
                            child: TextFormField(
                              controller: grossWtCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Gross Weight (g) *',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) {
                                final req = AppValidators.requiredText(
                                  v,
                                  fieldName: 'Gross weight',
                                );
                                if (req != null) return req;
                                return AppValidators.optionalNonNegativeAmount(
                                  v,
                                  fieldName: 'Gross weight',
                                );
                              },
                            ),
                          ),
                          SizedBox(
                            width: 175,
                            child: TextFormField(
                              controller: touchCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Touch (0.01–1000) *',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: (v) {
                                final req = AppValidators.requiredText(
                                  v,
                                  fieldName: 'Touch',
                                );
                                if (req != null) return req;
                                return AppValidators.optionalTouchPerThousand(
                                  v,
                                );
                              },
                            ),
                          ),
                          SizedBox(
                            width: 180,
                            child: TextFormField(
                              controller: deductionCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Fine-Silver Deduction %',
                                helperText: 'Separate from markup',
                              ),
                              onChanged: (_) => setDialogState(() {}),
                              validator: AppValidators.nonNegativePercent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (customerLocks.isNotEmpty) ...[
                        DropdownButtonFormField<String?>(
                          initialValue: rateLockId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Attach Customer Rate Lock (optional)',
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('Manual agreed rate'),
                            ),
                            for (final l in customerLocks)
                              DropdownMenuItem(
                                value: l.id,
                                child: Text(
                                  '${l.lockNumber} — ${AppFormatters.money(Money.fromPaise(l.lockedRatePaisePerKg))}/kg',
                                ),
                              ),
                          ],
                          onChanged: (v) =>
                              setDialogState(() => rateLockId = v),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (rateLockId == null)
                        TextFormField(
                          controller: ratePerKgCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Agreed Rate (₹ / kg, optional)',
                          ),
                          onChanged: (_) => setDialogState(() {}),
                          validator: (v) =>
                              AppValidators.optionalNonNegativeAmount(
                                v,
                                fieldName: 'Rate',
                              ),
                        ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(dialogCtx)
                              .colorScheme
                              .primaryContainer
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          breakdown,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: assayCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Assay / Testing Note (optional)',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: 240,
                            child: TextFormField(
                              controller: directOverrideCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Direct Agreed Value (₹ override)',
                              ),
                              validator: (v) =>
                                  AppValidators.optionalNonNegativeAmount(
                                    v,
                                    fieldName: 'Override value',
                                  ),
                            ),
                          ),
                          SizedBox(
                            width: 290,
                            child: TextFormField(
                              controller: overrideReasonCtrl,
                              decoration: const InputDecoration(
                                labelText:
                                    'Override Reason (required if overridden)',
                              ),
                            ),
                          ),
                        ],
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
                  try {
                    final owner = await ref
                        .read(businessRepositoryProvider)
                        .getLocalOwnerProfile();
                    final agreedE4 =
                        rateLockId != null || ratePerKgCtrl.text.trim().isEmpty
                        ? null
                        : RatePerKg.fromRupeesString(
                            ratePerKgCtrl.text,
                          ).toRatePerGram().e4PerGram;
                    final directPaise = directOverrideCtrl.text.trim().isEmpty
                        ? null
                        : Money.fromRupeesString(directOverrideCtrl.text).paise;

                    await ref
                        .read(fineSilverRepositoryProvider)
                        .recordDeposit(
                          RecordFineSilverDepositInput(
                            businessId: businessId,
                            customerId: customerId,
                            holdingType: holdingType,
                            grossWeightMg: Weight.fromGramsString(
                              grossWtCtrl.text,
                            ).milligrams,
                            touchScaled: Touch.fromPerThousandString(
                              touchCtrl.text,
                            ).scaled,
                            assayNote: assayCtrl.text,
                            rateLockId: rateLockId,
                            agreedRateE4PerG: agreedE4,
                            deductionBps: deductionCtrl.text.trim().isEmpty
                                ? 0
                                : PercentageBps.fromPercentString(
                                    deductionCtrl.text,
                                  ).bps,
                            directAcceptedValuePaise: directPaise,
                            manualOverrideReason: overrideReasonCtrl.text,
                          ),
                          actorProfileId: owner?.id,
                        );
                    ref.invalidate(fineSilverDepositsProvider);
                    ref.invalidate(fineSilverSummaryProvider);
                    ref.invalidate(customerFineSilverDepositsProvider);
                    ref.invalidate(rateLocksProvider);
                    ref.invalidate(syncHealthProvider);
                    ref.invalidate(auditLogCountProvider);
                    if (!dialogCtx.mounted) return;
                    Navigator.of(dialogCtx).pop();
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Save Deposit Lot'),
              ),
            ],
          );
        },
      ),
    );

    for (final c in [
      grossWtCtrl,
      touchCtrl,
      ratePerKgCtrl,
      deductionCtrl,
      directOverrideCtrl,
      overrideReasonCtrl,
      assayCtrl,
    ]) {
      c.dispose();
    }
  }

  Future<void> _showAllocateDialog(FineSilverDeposit deposit) async {
    final orders = await ref
        .read(orderRepositoryProvider)
        .listOrders(
          businessId: deposit.businessId,
          customerId: deposit.customerId,
        );
    if (!mounted) return;

    final formKey = GlobalKey<FormState>();
    String? orderId = orders.isEmpty ? null : orders.first.id;
    final wtCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Text('Allocate Lot ${deposit.receiptNumber}'),
          content: SizedBox(
            width: 460,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Remaining in lot: ${AppFormatters.weightGrams(Weight.fromMilligrams(deposit.remainingFineWeightMg))}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  if (orders.isNotEmpty)
                    DropdownButtonFormField<String?>(
                      initialValue: orderId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Target Order (optional)',
                      ),
                      items: [
                        for (final o in orders)
                          DropdownMenuItem(
                            value: o.id,
                            child: Text(o.orderNumber),
                          ),
                      ],
                      onChanged: (v) => setDialogState(() => orderId = v),
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: wtCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Fine Weight to Use (g) *',
                    ),
                    validator: (v) {
                      final req = AppValidators.requiredText(
                        v,
                        fieldName: 'Fine weight',
                      );
                      if (req != null) return req;
                      return AppValidators.optionalNonNegativeAmount(
                        v,
                        fieldName: 'Fine weight',
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'This allocates metal only. Use "Settle to Cash" on the lot to explicitly credit the customer cash ledger.',
                    style: TextStyle(fontSize: 12),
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
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                try {
                  final owner = await ref
                      .read(businessRepositoryProvider)
                      .getLocalOwnerProfile();
                  await ref
                      .read(fineSilverRepositoryProvider)
                      .allocateToOrder(
                        AllocateFineSilverInput(
                          businessId: deposit.businessId,
                          depositId: deposit.id,
                          orderId: orderId,
                          consumedFineWeightMg: Weight.fromGramsString(
                            wtCtrl.text,
                          ).milligrams,
                          notes: notesCtrl.text,
                        ),
                        actorProfileId: owner?.id,
                      );
                  ref.invalidate(fineSilverDepositsProvider);
                  ref.invalidate(fineSilverSummaryProvider);
                  ref.invalidate(customerFineSilverDepositsProvider);
                  ref.invalidate(syncHealthProvider);
                  if (!dialogCtx.mounted) return;
                  Navigator.of(dialogCtx).pop();
                } catch (e) {
                  setDialogState(() => error = '$e');
                }
              },
              child: const Text('Allocate Metal'),
            ),
          ],
        ),
      ),
    );
    wtCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summary = ref.watch(fineSilverSummaryProvider).value;
    final depositsAsync = ref.watch(fineSilverDepositsProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Customer Fine Silver Account (Separate Metal Liability)',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Remaining Fine Weight: ${AppFormatters.weightGrams(Weight.fromMilligrams(summary?.totalFineWeightMg ?? 0))}  •  '
                          'Remaining Value: ${AppFormatters.money(Money.fromPaise(summary?.totalValuePaise ?? 0))}  •  '
                          'Lots: ${summary?.lotCount ?? 0}',
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Never mixed with cash ledger or shop-owned raw silver. Tap Receipt PDF on any lot below.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.warning,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _showDepositDialog,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Record Deposit'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: depositsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (deposits) {
                if (deposits.isEmpty) {
                  return const Center(
                    child: Text('No fine-silver deposit lots recorded yet.'),
                  );
                }
                return ListView.separated(
                  itemCount: deposits.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final d = deposits[idx];
                    final touch = Touch.fromScaled(
                      d.verifiedTouchScaled ?? d.touchScaled,
                    ).toPerThousandDecimal();
                    return Card(
                      child: ListTile(
                        title: Text(
                          '${d.receiptNumber} • ${d.customerName ?? 'Customer'} • ${d.status.label}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${d.holdingType.label} • Gross: ${AppFormatters.weightGrams(Weight.fromMilligrams(d.grossWeightMg))} @ $touch touch • '
                          'Remaining Fine: ${AppFormatters.weightGrams(Weight.fromMilligrams(d.remainingFineWeightMg))} • '
                          'Accepted: ${AppFormatters.money(Money.fromPaise(d.acceptedValuePaise))}'
                          '${d.rateLockNumber == null ? '' : ' • Lock: ${d.rateLockNumber}'}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Receipt PDF',
                              icon: const Icon(Icons.picture_as_pdf_outlined),
                              onPressed: () async {
                                final biz = ref.read(activeBusinessProvider);
                                const pdf = PdfService();
                                final bytes = await pdf
                                    .buildFineSilverReceiptPdf(
                                      deposit: d,
                                      businessName: biz?.name ?? 'Business',
                                      businessAddress: biz?.address,
                                    );
                                await pdf.printPdf(
                                  bytes,
                                  name: '${d.receiptNumber}.pdf',
                                );
                              },
                            ),
                            if (d.remainingFineWeightMg > 0 &&
                                d.status != FineSilverLotStatus.cancelled) ...[
                              OutlinedButton(
                                onPressed: () => _showAllocateDialog(d),
                                child: const Text('Allocate'),
                              ),
                              const SizedBox(width: 6),
                              TextButton(
                                onPressed: () => showDialog<void>(
                                  context: context,
                                  barrierDismissible: false,
                                  builder: (_) => _SettleCashDialog(deposit: d),
                                ),
                                child: const Text('Settle to Cash'),
                              ),
                            ],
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

class _SettleCashDialog extends ConsumerStatefulWidget {
  const _SettleCashDialog({required this.deposit});
  final FineSilverDeposit deposit;

  @override
  ConsumerState<_SettleCashDialog> createState() => _SettleCashDialogState();
}

class _SettleCashDialogState extends ConsumerState<_SettleCashDialog> {
  late final TextEditingController _wtCtrl;
  late final TextEditingController _amtCtrl;
  final _notesCtrl = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _wtCtrl = TextEditingController(
      text: Weight.fromMilligrams(
        widget.deposit.remainingFineWeightMg,
      ).toGramsDecimal().toString(),
    );
    _amtCtrl = TextEditingController(
      text: Money.fromPaise(
        widget.deposit.remainingValuePaise,
      ).toRupeesDecimal().toString(),
    );
  }

  @override
  void dispose() {
    _wtCtrl.dispose();
    _amtCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Settle ${widget.deposit.receiptNumber} to Cash Account'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Explicitly converts metal lot into a metal_settlement payment credit in the customer cash ledger.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _wtCtrl,
              decoration: const InputDecoration(
                labelText: 'Fine Weight to Settle (g) *',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amtCtrl,
              decoration: const InputDecoration(
                labelText: 'Settlement Amount (₹) *',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notesCtrl,
              decoration: const InputDecoration(labelText: 'Notes'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            try {
              final owner = await ref
                  .read(businessRepositoryProvider)
                  .getLocalOwnerProfile();
              await ref
                  .read(fineSilverRepositoryProvider)
                  .settleToCashAccount(
                    businessId: widget.deposit.businessId,
                    depositId: widget.deposit.id,
                    consumedFineWeightMg: Weight.fromGramsString(
                      _wtCtrl.text,
                    ).milligrams,
                    settlementAmountPaise: Money.fromRupeesString(
                      _amtCtrl.text,
                    ).paise,
                    notes: _notesCtrl.text,
                    actorProfileId: owner?.id,
                  );
              ref.invalidate(fineSilverDepositsProvider);
              ref.invalidate(fineSilverSummaryProvider);
              ref.invalidate(customerFineSilverDepositsProvider);
              ref.invalidate(paymentsListProvider);
              ref.invalidate(customerPaymentsProvider);
              ref.invalidate(customerLedgerProvider);
              ref.invalidate(customerDuesListProvider);
              if (!context.mounted) return;
              Navigator.of(context).pop();
            } catch (e) {
              setState(() => _error = '$e');
            }
          },
          child: const Text('Confirm Settlement'),
        ),
      ],
    );
  }
}
