import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/silver_rate_providers.dart';
import '../domain/rate_calculator.dart';
import '../domain/silver_rate_models.dart';

/// Opens a focused, reusable dialog to update today's silver market rate
/// from anywhere (Top Bar, Dashboard Quick Action, or Silver Rates screen).
///
/// Reuses `SilverRateRepository.addRate(...)` and `RateCalculator` directly —
/// never duplicates business logic and preserves immutable rate history.
Future<bool> showQuickUpdateRateDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final active = await ref.read(activeBusinessProvider.future);
  if (active == null || !context.mounted) return false;
  final currentSummary = await ref.read(silverRateDashboardProvider.future);
  if (!context.mounted) return false;

  final rateCtrl = TextEditingController();
  final sourceCtrl = TextEditingController(text: 'Manual Entry');
  final benchmarkCtrl = TextEditingController(
    text: currentSummary.currentRate?.purityBenchmark ?? '999',
  );
  var unit = RateInputUnit.kg;
  var saving = false;
  String? error;
  final formKey = GlobalKey<FormState>();

  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        String preview =
            'Enter a positive rate to see per-gram, per-kg, selling, and fine values.';
        if (rateCtrl.text.trim().isNotEmpty) {
          try {
            final raw = unit == RateInputUnit.kg
                ? RatePerKgPaise.parse(rateCtrl.text).paisePerKg
                : RateMicroInrPerG.parse(rateCtrl.text).microInrPerG;
            final breakdown = RateCalculator.computeBreakdown(
              rateValue: raw,
              inputUnit: unit,
              markup: PercentageX10000(
                active.settings.defaultSilverMarkupPctX10000,
              ),
              fineDeduction: PercentageX10000(
                active.settings.defaultFineDeductionPctX10000,
              ),
              fineDeductionBasis: active.settings.defaultFineDeductionBasis,
              rounding: active.settings.roundingMode,
            );
            preview =
                'Base: ${breakdown.basePerKg.formatInrPerKg()} (${breakdown.basePerGram.formatInrPerGram()})\n'
                'Selling (+${PercentageX10000(active.settings.defaultSilverMarkupPctX10000).format()} markup): ${breakdown.sellingPerKg.formatInrPerKg()}\n'
                'Fine Valuation: ${breakdown.finePerKg.formatInrPerKg()} (separate from markup)';
          } catch (_) {
            preview = 'Enter a valid positive number.';
          }
        }

        Future<void> submit() async {
          if (!formKey.currentState!.validate()) return;
          setDialogState(() {
            saving = true;
            error = null;
          });
          try {
            final raw = unit == RateInputUnit.kg
                ? RatePerKgPaise.parse(rateCtrl.text).paisePerKg
                : RateMicroInrPerG.parse(rateCtrl.text).microInrPerG;
            final deviceId = await ref
                .read(appSettingsRepositoryProvider)
                .getValue(AppSettingsRepository.keyDeviceId);
            await ref
                .read(silverRateRepositoryProvider)
                .addRate(
                  businessId: active.business.id,
                  input: CreateSilverRateInput(
                    rateValue: raw,
                    inputUnit: unit,
                    source: sourceCtrl.text.trim().isEmpty
                        ? 'Manual Entry'
                        : sourceCtrl.text.trim(),
                    purityBenchmark: benchmarkCtrl.text.trim().isEmpty
                        ? '999'
                        : benchmarkCtrl.text.trim(),
                    effectiveAt: DateTime.now().toUtc(),
                    markupPctX10000:
                        active.settings.defaultSilverMarkupPctX10000,
                    fineDeductionPctX10000:
                        active.settings.defaultFineDeductionPctX10000,
                    fineDeductionBasis:
                        active.settings.defaultFineDeductionBasis,
                    roundingMode: active.settings.roundingMode,
                  ),
                  actorProfileId: active.profile.id,
                  deviceId: deviceId,
                );
            ref.invalidate(silverRateDashboardProvider);
            ref.invalidate(silverRateHistoryProvider);
            ref.invalidate(pendingOutboxCountProvider);
            ref.invalidate(businessAuditLogsProvider);
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop(true);
            }
          } catch (e) {
            setDialogState(() {
              error = e
                  .toString()
                  .replaceFirst('Invalid argument(s): ', '')
                  .replaceFirst('FormatException: ', '');
              saving = false;
            });
          }
        }

        return AlertDialog(
          title: const Text("Update Today's Silver Rate"),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (currentSummary.currentRate != null) ...[
                      Text(
                        'Previous rate: ${currentSummary.currentRate!.basePerKg.formatInrPerKg()} '
                        '(${currentSummary.currentRate!.basePerGram.formatInrPerGram()}) — kept in history.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (error != null) ...[
                      Text(
                        error!,
                        style: const TextStyle(
                          color: AppTheme.dangerColor,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    SegmentedButton<RateInputUnit>(
                      segments: const [
                        ButtonSegment(
                          value: RateInputUnit.kg,
                          label: Text('Per kg (₹/kg)'),
                        ),
                        ButtonSegment(
                          value: RateInputUnit.g,
                          label: Text('Per gram (₹/g)'),
                        ),
                      ],
                      selected: {unit},
                      onSelectionChanged: (s) {
                        setDialogState(() => unit = s.first);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: rateCtrl,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => setDialogState(() {}),
                      onFieldSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        labelText: unit == RateInputUnit.kg
                            ? 'Market Rate (₹/kg) *'
                            : 'Market Rate (₹/g) *',
                        hintText: unit == RateInputUnit.kg
                            ? 'e.g. 150000'
                            : 'e.g. 150',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) {
                          return 'Enter today\'s market silver rate';
                        }
                        try {
                          final raw = unit == RateInputUnit.kg
                              ? RatePerKgPaise.parse(v).paisePerKg
                              : RateMicroInrPerG.parse(v).microInrPerG;
                          if (raw <= 0) return 'Rate must be positive';
                        } catch (_) {
                          return 'Enter a valid positive number';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: sourceCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Source',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 120,
                          child: TextFormField(
                            controller: benchmarkCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Purity Benchmark',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.ivoryBackground,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.cardBorder),
                      ),
                      child: Text(
                        preview,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.navy,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving
                  ? null
                  : () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving ? null : submit,
              child: Text(saving ? 'Saving...' : 'Save Rate'),
            ),
          ],
        );
      },
    ),
  );

  rateCtrl.dispose();
  sourceCtrl.dispose();
  benchmarkCtrl.dispose();
  return saved == true;
}
