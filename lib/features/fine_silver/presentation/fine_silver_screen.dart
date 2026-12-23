import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/services/statement_pdf_service.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../customers/application/customer_providers.dart';
import '../../customers/domain/customer_models.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../silver_rates/application/silver_rate_providers.dart';
import '../application/fine_silver_providers.dart';
import '../domain/fine_silver_models.dart';

class FineSilverScreen extends ConsumerStatefulWidget {
  const FineSilverScreen({super.key});

  @override
  ConsumerState<FineSilverScreen> createState() => _FineSilverScreenState();
}

class _FineSilverScreenState extends ConsumerState<FineSilverScreen> {
  FineSilverOwnershipMode? _ownershipFilter;

  Future<void> _openDepositDialog(BuildContext context) async {
    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    final customers = await ref
        .read(customerRepositoryProvider)
        .listCustomers(
          businessId: active.business.id,
          statusFilter: CustomerStatusFilter.active,
        );
    final rateSummary = await ref.read(silverRateDashboardProvider.future);
    if (!context.mounted) return;
    if (customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add a customer before recording fine silver.'),
        ),
      );
      return;
    }

    var selectedCustomerId = customers.first.id;
    FineSilverOwnershipMode? ownershipMode;
    var deductionBasis = active.settings.defaultFineDeductionBasis;
    var addToStock = true;
    final grossCtrl = TextEditingController();
    final declaredTouchCtrl = TextEditingController(text: '925');
    final testedTouchCtrl = TextEditingController();
    final rateCtrl = TextEditingController(
      text: rateSummary.currentRate == null
          ? '150'
          : (rateSummary.currentRate!.baseRateMicroInrPerG ~/ 1000000)
                .toString(),
    );
    final dedPctCtrl = TextEditingController(
      text: PercentageX10000(
        active.settings.defaultFineDeductionPctX10000,
      ).format().replaceAll('%', ''),
    );
    final notesCtrl = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New Fine Silver Deposit Lot'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) ...[
                    Text(
                      error!,
                      style: const TextStyle(color: AppTheme.dangerColor),
                    ),
                    const SizedBox(height: 8),
                  ],
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: selectedCustomerId,
                    decoration: const InputDecoration(labelText: 'Customer *'),
                    items: [
                      for (final c in customers)
                        DropdownMenuItem(
                          value: c.id,
                          child: Text(c.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setDialogState(() => selectedCustomerId = v);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<FineSilverOwnershipMode?>(
                    isExpanded: true,
                    initialValue: ownershipMode,
                    decoration: const InputDecoration(
                      labelText: 'Ownership Mode (Choose Explicitly) *',
                    ),
                    items: [
                      for (final m in FineSilverOwnershipMode.values)
                        DropdownMenuItem(value: m, child: Text(m.label)),
                    ],
                    onChanged: (v) => setDialogState(() => ownershipMode = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: grossCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Gross Weight (g) *',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: declaredTouchCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Declared Touch *',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: testedTouchCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Tested Touch (opt)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: rateCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Fine Rate (₹/g) *',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: dedPctCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Deduction %',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<FineDeductionBasis>(
                    isExpanded: true,
                    initialValue: deductionBasis,
                    decoration: const InputDecoration(
                      labelText: 'Deduction Basis',
                    ),
                    items: [
                      for (final b in FineDeductionBasis.values)
                        DropdownMenuItem(value: b, child: Text(b.label)),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => deductionBasis = v);
                    },
                  ),
                  if (ownershipMode == FineSilverOwnershipMode.outrightPurchase)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: addToStock,
                      onChanged: (v) =>
                          setDialogState(() => addToStock = v ?? true),
                      title: const Text(
                        'Add purchased silver to business Raw Silver stock',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Notes'),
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
                if (ownershipMode == null) {
                  setDialogState(
                    () => error = 'Select an explicit Ownership Mode.',
                  );
                  return;
                }
                try {
                  final deviceId = await ref
                      .read(appSettingsRepositoryProvider)
                      .getValue(AppSettingsRepository.keyDeviceId);
                  await ref
                      .read(fineSilverRepositoryProvider)
                      .createDeposit(
                        businessId: active.business.id,
                        deviceCode: active.device?.deviceCode ?? 'W1',
                        includeFiscalYear:
                            active.settings.invoiceNumberIncludeFy,
                        input: CreateFineSilverDepositInput(
                          customerId: selectedCustomerId,
                          depositDate: DateTime.now().toUtc(),
                          ownershipMode: ownershipMode!,
                          grossWeightMg: WeightMg.parseGrams(
                            grossCtrl.text,
                          ).milligrams,
                          declaredTouchX100: TouchX100.parse(
                            declaredTouchCtrl.text,
                          ).value,
                          testedTouchX100: testedTouchCtrl.text.trim().isEmpty
                              ? null
                              : TouchX100.parse(testedTouchCtrl.text).value,
                          appliedRateMicroInrPerG: RateMicroInrPerG.parse(
                            rateCtrl.text,
                          ).microInrPerG,
                          rateSource:
                              rateSummary.currentRate?.source ?? 'Manual',
                          rateEffectiveAt: DateTime.now().toUtc(),
                          valuationMode: FineValuationMode.formula,
                          deductionBasis: deductionBasis,
                          deductionPctX10000: dedPctCtrl.text.trim().isEmpty
                              ? 0
                              : PercentageX10000.parse(dedPctCtrl.text).value,
                          addPurchasedToBusinessStock: addToStock,
                          notes: notesCtrl.text,
                        ),
                        actorProfileId: active.profile.id,
                        deviceId: deviceId,
                      );
                  ref.invalidate(fineSilverDepositsProvider);
                  ref.invalidate(
                    customerFineSilverDepositsProvider(selectedCustomerId),
                  );
                  ref.invalidate(
                    customerMetalBalanceProvider(selectedCustomerId),
                  );
                  ref.invalidate(customerDetailProvider(selectedCustomerId));
                  ref.invalidate(
                    customerLedgerEntriesProvider(selectedCustomerId),
                  );
                  ref.invalidate(inventoryBalancesProvider);
                  ref.invalidate(businessAuditLogsProvider);
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                } catch (e) {
                  setDialogState(() => error = '$e');
                }
              },
              child: const Text('Save Deposit Lot'),
            ),
          ],
        ),
      ),
    );
    grossCtrl.dispose();
    declaredTouchCtrl.dispose();
    testedTouchCtrl.dispose();
    rateCtrl.dispose();
    dedPctCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _openUsageDialog(
    BuildContext context,
    FineSilverDepositLot lot,
  ) async {
    var movType = FineSilverMovementType.partialUsage;
    final wtCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Use / Release ${lot.depositNumber}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Remaining fine silver: ${lot.remainingFineWeight.formatGrams(trimTrailingZeros: true)}',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 10),
                if (error != null)
                  Text(
                    error!,
                    style: const TextStyle(color: AppTheme.dangerColor),
                  ),
                DropdownButtonFormField<FineSilverMovementType>(
                  isExpanded: true,
                  initialValue: movType,
                  decoration: const InputDecoration(labelText: 'Action'),
                  items: const [
                    DropdownMenuItem(
                      value: FineSilverMovementType.partialUsage,
                      child: Text('Partial Usage'),
                    ),
                    DropdownMenuItem(
                      value: FineSilverMovementType.manufacturingConsumption,
                      child: Text('Manufacturing Consumption'),
                    ),
                    DropdownMenuItem(
                      value: FineSilverMovementType.returnedToCustomer,
                      child: Text('Returned / Released to Customer'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => movType = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: wtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Fine Weight (g) *',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Reason *'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  final active = await ref.read(activeBusinessProvider.future);
                  if (active == null) return;
                  await ref
                      .read(fineSilverRepositoryProvider)
                      .recordLotUsage(
                        businessId: active.business.id,
                        depositId: lot.id,
                        movementType: movType,
                        fineWeightMg: WeightMg.parseGrams(
                          wtCtrl.text,
                        ).milligrams,
                        reason: reasonCtrl.text,
                        actorProfileId: active.profile.id,
                      );
                  ref.invalidate(fineSilverDepositsProvider);
                  ref.invalidate(
                    customerFineSilverDepositsProvider(lot.customerId),
                  );
                  ref.invalidate(customerMetalBalanceProvider(lot.customerId));
                  ref.invalidate(businessAuditLogsProvider);
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                } catch (e) {
                  setDialogState(() => error = '$e');
                }
              },
              child: const Text('Record'),
            ),
          ],
        ),
      ),
    );
    wtCtrl.dispose();
    reasonCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final depositsAsync = ref.watch(
      fineSilverDepositsProvider(_ownershipFilter),
    );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: DropdownButtonFormField<FineSilverOwnershipMode?>(
                  isExpanded: true,
                  initialValue: _ownershipFilter,
                  decoration: const InputDecoration(labelText: 'Ownership'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All Ownership Modes'),
                    ),
                    for (final m in FineSilverOwnershipMode.values)
                      DropdownMenuItem(value: m, child: Text(m.label)),
                  ],
                  onChanged: (v) => setState(() => _ownershipFilter = v),
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openDepositDialog(context),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Deposit Lot'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: depositsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  ErrorStateView(message: 'Failed to load deposits: $e'),
              data: (lots) {
                if (lots.isEmpty) {
                  return Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.diamond_outlined,
                              size: 44,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'No fine silver deposit lots yet',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Customer-owned metal stays strictly separate from cash dues and business inventory.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: lots.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final l = lots[i];
                    return Card(
                      child: ListTile(
                        title: Text(
                          '${l.depositNumber} • ${l.customerName}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${l.ownershipMode.label} • Gross: ${l.grossWeight.formatGrams(trimTrailingZeros: true)} • '
                          'Touch: ${TouchX100(l.appliedTouchX100).format()} (${l.appliedTouchBasis.label})\n'
                          'Fine: ${l.fineWeight.formatGrams(trimTrailingZeros: true)} • '
                          'Remaining: ${l.remainingFineWeight.formatGrams(trimTrailingZeros: true)} • '
                          'Accepted Value: ${l.acceptedValue.formatInr()}',
                        ),
                        isThreeLine: true,
                        trailing: Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Print / share fine silver receipt PDF',
                              icon: const Icon(
                                Icons.picture_as_pdf_outlined,
                                size: 20,
                                color: AppTheme.navy,
                              ),
                              onPressed: () async {
                                final active = await ref.read(
                                  activeBusinessProvider.future,
                                );
                                if (active == null) return;
                                await StatementPdfService.printFineSilverReceipt(
                                  businessName: active.business.name,
                                  businessGstin: active.business.gstin,
                                  businessAddress: active.business.address,
                                  lot: l,
                                );
                              },
                            ),
                            if (l.ownershipMode ==
                                    FineSilverOwnershipMode.customerOwned &&
                                l.remainingFineMg > 0)
                              OutlinedButton(
                                onPressed: () => _openUsageDialog(context, l),
                                child: const Text('Use / Return'),
                              )
                            else
                              Text(
                                l.status.label,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textSecondary,
                                ),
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
